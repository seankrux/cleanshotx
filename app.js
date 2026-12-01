const $ = (s) => document.querySelector(s);
const canvas = $("#canvas");
const ctx = canvas.getContext("2d");
const overlay = $("#overlay");
const octx = overlay.getContext("2d");
const colorInput = $("#color");
const widthInput = $("#width");

// Document state: an immutable base bitmap plus vector shapes drawn over it.
let doc = null; // { base: HTMLCanvasElement, shapes: Shape[] }
const past = [];
const future = [];
const HISTORY_LIMIT = 100;
const BITMAP_BUDGET = 128 * 1024 * 1024;
let tool = "arrow";
let draft = null;
let draftPointer = null;

const toast = (msg) => {
  const t = $("#toast");
  t.textContent = msg;
  t.classList.add("show");
  clearTimeout(toast.timer);
  toast.timer = setTimeout(() => t.classList.remove("show"), 1800);
};

const trimHistory = () => {
  const seen = new Set([doc.base]);
  const bitmapBytes = (base) => base.width * base.height * 4;
  let bytes = bitmapBytes(doc.base);
  // An oversized current image can still undo annotations that share its bitmap.
  const budget = Math.max(bytes, BITMAP_BUDGET);
  let first = Math.max(0, past.length - HISTORY_LIMIT);
  for (let i = past.length - 1; i >= first; i--) {
    const { base } = past[i];
    if (seen.has(base)) continue;
    bytes += bitmapBytes(base);
    if (bytes > budget) {
      // Keep the last edit reversible even when it alone exceeds the bitmap budget.
      first = Math.min(i + 1, past.length - 1);
      break;
    }
    seen.add(base);
  }
  past.splice(0, first);
};

const commit = (next) => {
  if (doc) past.push(doc);
  future.length = 0;
  doc = next;
  // Undo/redo only move documents between stacks, so the retained set is unchanged.
  trimHistory();
  render();
};

const canvasFrom = (source, w, h) => {
  const c = document.createElement("canvas");
  c.width = w;
  c.height = h;
  c.getContext("2d").drawImage(source, 0, 0, w, h);
  return c;
};

const loadBitmap = async (blob) => {
  let bmp;
  let base;
  try {
    bmp = await createImageBitmap(blob);
    base = canvasFrom(bmp, bmp.width, bmp.height);
  } catch {
    toast("That file isn't an image Snapmark can open");
    return false;
  } finally {
    bmp?.close();
  }
  const replaced = Boolean(doc);
  clearDraft();
  commit({ base, shapes: [] });
  if (replaced) toast(past.length
    ? "Opened new image. Undo brings back the previous one"
    : "Opened new image");
  $("#board").hidden = false;
  $("#empty").hidden = true;
  return true;
};

// ---------- drawing ----------
const arrowHead = (g, x1, y1, x2, y2, w) => {
  const a = Math.atan2(y2 - y1, x2 - x1);
  const len = Math.max(12, w * 4);
  g.beginPath();
  g.moveTo(x2, y2);
  g.lineTo(x2 - len * Math.cos(a - 0.45), y2 - len * Math.sin(a - 0.45));
  g.lineTo(x2 - len * Math.cos(a + 0.45), y2 - len * Math.sin(a + 0.45));
  g.closePath();
  g.fill();
};

const norm = ({ x1, y1, x2, y2 }) => ({
  x: Math.min(x1, x2), y: Math.min(y1, y2),
  w: Math.abs(x2 - x1), h: Math.abs(y2 - y1),
});

const drawShape = (g, s, base) => {
  g.save();
  g.strokeStyle = g.fillStyle = s.color;
  g.lineWidth = s.width;
  g.lineCap = g.lineJoin = "round";
  const r = norm(s);
  switch (s.type) {
    case "arrow":
      g.beginPath(); g.moveTo(s.x1, s.y1); g.lineTo(s.x2, s.y2); g.stroke();
      arrowHead(g, s.x1, s.y1, s.x2, s.y2, s.width);
      break;
    case "line":
      g.beginPath(); g.moveTo(s.x1, s.y1); g.lineTo(s.x2, s.y2); g.stroke();
      break;
    case "rect":
      g.strokeRect(r.x, r.y, r.w, r.h);
      break;
    case "ellipse":
      g.beginPath();
      g.ellipse(r.x + r.w / 2, r.y + r.h / 2, r.w / 2, r.h / 2, 0, 0, Math.PI * 2);
      g.stroke();
      break;
    case "pen":
    case "highlight":
      if (s.type === "highlight") { g.globalAlpha = 0.35; g.lineWidth = s.width * 4; }
      g.beginPath();
      s.points.forEach(([x, y], i) => (i ? g.lineTo(x, y) : g.moveTo(x, y)));
      g.stroke();
      break;
    case "text":
      g.font = `600 ${s.width * 5 + 10}px system-ui, sans-serif`;
      g.textBaseline = "top";
      g.fillText(s.text, s.x1, s.y1);
      break;
    case "step": {
      const rad = s.width * 2 + 12;
      g.beginPath(); g.arc(s.x1, s.y1, rad, 0, Math.PI * 2); g.fill();
      g.fillStyle = "#fff";
      g.font = `700 ${rad}px system-ui, sans-serif`;
      g.textAlign = "center"; g.textBaseline = "middle";
      g.fillText(String(s.n), s.x1, s.y1 + 1);
      break;
    }
    case "pixelate": {
      if (r.w < 2 || r.h < 2) break;
      const block = Math.max(6, s.width * 3);
      const sw = Math.max(1, Math.round(r.w / block));
      const sh = Math.max(1, Math.round(r.h / block));
      const tiny = document.createElement("canvas");
      tiny.width = sw; tiny.height = sh;
      tiny.getContext("2d").drawImage(base, r.x, r.y, r.w, r.h, 0, 0, sw, sh);
      g.imageSmoothingEnabled = false;
      g.drawImage(tiny, 0, 0, sw, sh, r.x, r.y, r.w, r.h);
      break;
    }
    case "crop":
      g.fillStyle = "rgb(0 0 0 / .45)";
      g.fillRect(0, 0, base.width, base.height);
      g.clearRect(r.x, r.y, r.w, r.h);
      if (r.w && r.h) g.drawImage(cache.canvas, r.x, r.y, r.w, r.h, r.x, r.y, r.w, r.h);
      g.setLineDash([6, 4]); g.lineWidth = 1.5; g.strokeStyle = "#fff";
      g.strokeRect(r.x, r.y, r.w, r.h);
      break;
  }
  g.restore();
};

const composite = (d) => {
  const c = canvasFrom(d.base, d.base.width, d.base.height);
  const g = c.getContext("2d");
  d.shapes.forEach((s) => drawShape(g, s, d.base));
  return c;
};

let cache = { doc: null, canvas: null };
const render = () => {
  const empty = !doc;
  $("#undo").disabled = !past.length;
  $("#redo").disabled = !future.length;
  $("#copy").disabled = $("#save").disabled = empty;
  if (empty) return;
  if (cache.doc !== doc) {
    cache = { doc, canvas: composite(doc) };
    canvas.width = overlay.width = doc.base.width;
    canvas.height = overlay.height = doc.base.height;
    ctx.drawImage(cache.canvas, 0, 0);
  }
  // The shape being drawn lives on its own layer, so a pointer move never repaints the whole image.
  octx.clearRect(0, 0, overlay.width, overlay.height);
  if (draft) drawShape(octx, draft, doc.base);
};

const framed = (src) => {
  const pad = Math.round(Math.max(src.width, src.height) * 0.08);
  const c = document.createElement("canvas");
  c.width = src.width + pad * 2;
  c.height = src.height + pad * 2;
  const g = c.getContext("2d");
  const grad = g.createLinearGradient(0, 0, c.width, c.height);
  grad.addColorStop(0, "#7f7fd5"); grad.addColorStop(0.5, "#86a8e7"); grad.addColorStop(1, "#91eae4");
  g.fillStyle = grad;
  g.fillRect(0, 0, c.width, c.height);
  g.shadowColor = "rgb(0 0 0 / .3)"; g.shadowBlur = pad / 2; g.shadowOffsetY = pad / 8;
  g.drawImage(src, pad, pad);
  return c;
};

const exportCanvas = () => {
  const c = composite(doc);
  return $("#frame").checked ? framed(c) : c;
};
const exportBlob = () => new Promise((res) => exportCanvas().toBlob(res, "image/png"));

// ---------- input ----------
const point = (e) => {
  const b = canvas.getBoundingClientRect();
  const clamp = (v, max) => Math.min(Math.max(Math.round(v), 0), max);
  return [
    clamp((e.clientX - b.left) * (canvas.width / b.width), canvas.width),
    clamp((e.clientY - b.top) * (canvas.height / b.height), canvas.height),
  ];
};

const style = () => ({ color: colorInput.value, width: Number(widthInput.value) });

const clearDraft = () => {
  if (!draft) return;
  const pointerId = draftPointer;
  draft = draftPointer = null;
  if (canvas.hasPointerCapture(pointerId)) canvas.releasePointerCapture(pointerId);
};

canvas.addEventListener("pointerdown", (e) => {
  if (!doc || draft || e.button !== 0) return;
  const [x, y] = point(e);
  if (tool === "text") {
    editText(e, x, y);
    return;
  }
  if (tool === "step") {
    const n = doc.shapes.filter((s) => s.type === "step").length + 1;
    commit({ ...doc, shapes: [...doc.shapes, { type: "step", x1: x, y1: y, n, ...style() }] });
    return;
  }
  canvas.setPointerCapture(e.pointerId);
  draftPointer = e.pointerId;
  draft = { type: tool, x1: x, y1: y, x2: x, y2: y, points: [[x, y]], ...style() };
});

canvas.addEventListener("pointermove", (e) => {
  if (e.pointerId !== draftPointer) return;
  const [x, y] = point(e);
  draft.x2 = x; draft.y2 = y;
  draft.points.push([x, y]);
  render();
});

const cancelPointer = (e) => {
  if (e.pointerId !== draftPointer) return;
  clearDraft();
  render();
};
canvas.addEventListener("pointercancel", cancelPointer);
canvas.addEventListener("lostpointercapture", cancelPointer);

canvas.addEventListener("pointerup", (e) => {
  if (e.pointerId !== draftPointer) return;
  const s = draft;
  clearDraft();
  const r = norm(s);
  const tiny = r.w < 3 && r.h < 3 && s.points.length < 3;
  if (tiny) return render();
  if (s.type === "crop") {
    if (!r.w || !r.h) return render();
    const base = document.createElement("canvas");
    base.width = r.w; base.height = r.h;
    base.getContext("2d").drawImage(cache.canvas, r.x, r.y, r.w, r.h, 0, 0, r.w, r.h);
    return commit({ base, shapes: [] });
  }
  commit({ ...doc, shapes: [...doc.shapes, s] });
});

// Inline text entry over the canvas: Enter places the text, Esc or an empty field cancels.
const editText = (e, x, y) => {
  const st = style();
  const b = canvas.getBoundingClientRect();
  const scale = b.width / canvas.width;
  const input = document.createElement("input");
  input.id = "text-entry";
  input.setAttribute("aria-label", "Annotation text");
  Object.assign(input.style, {
    left: `${e.clientX}px`, top: `${e.clientY}px`, color: st.color,
    font: `600 ${(st.width * 5 + 10) * scale}px system-ui, sans-serif`,
  });
  document.body.append(input);
  let done = false;
  const finish = (keep) => {
    if (done) return;
    done = true;
    const text = input.value.trim();
    input.remove();
    if (keep && text) commit({ ...doc, shapes: [...doc.shapes, { type: "text", x1: x, y1: y, text, ...st }] });
  };
  input.addEventListener("keydown", (k) => {
    k.stopPropagation();
    if (k.key === "Enter") finish(true);
    if (k.key === "Escape") finish(false);
  });
  input.addEventListener("blur", () => finish(true));
  requestAnimationFrame(() => input.focus());
};

const setTool = (t) => {
  tool = t;
  document.querySelectorAll("[data-tool]").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.tool === t)));
};
document.querySelectorAll("[data-tool]").forEach((b) => b.addEventListener("click", () => setTool(b.dataset.tool)));

const undo = () => { if (past.length) { clearDraft(); future.push(doc); doc = past.pop(); render(); } };
const redo = () => { if (future.length) { clearDraft(); past.push(doc); doc = future.pop(); render(); } };
$("#undo").onclick = undo;
$("#redo").onclick = redo;

const capture = async () => {
  if (!navigator.mediaDevices?.getDisplayMedia) {
    toast("This browser can't capture the screen. Open or paste an image instead");
    return;
  }
  toast("Choose a screen, window or tab to capture");
  try {
    const stream = await navigator.mediaDevices.getDisplayMedia({ video: true, audio: false });
    let video;
    let shot;
    try {
      if (!stream.getVideoTracks().length) throw new Error("No video track was shared");
      video = document.createElement("video");
      video.srcObject = stream;
      video.muted = true;
      await video.play();
      await new Promise((r) => requestAnimationFrame(() => requestAnimationFrame(r)));
      if (!video.videoWidth || !video.videoHeight) throw new Error("No video frame was available");
      shot = canvasFrom(video, video.videoWidth, video.videoHeight);
    } finally {
      stream.getTracks().forEach((track) => track.stop());
      if (video) video.srcObject = null;
    }
    const blob = await new Promise((r) => shot.toBlob(r, "image/png"));
    if (!blob) throw new Error("Could not encode the captured image");
    if (await loadBitmap(blob)) toast("Captured");
  } catch (err) {
    toast(err.name === "NotAllowedError"
      ? "Capture was cancelled or blocked. Check the browser's screen recording permission"
      : `Capture failed: ${err.message}`);
  }
};
$("#capture").onclick = capture;

$("#open").onclick = () => $("#file").click();
$("#file").onchange = (e) => {
  if (e.target.files[0]) loadBitmap(e.target.files[0]);
  e.target.value = "";
};

const save = async () => {
  if (!doc) return;
  try {
    const blob = await exportBlob();
    if (!blob) throw new Error("Could not encode the image");
    const a = document.createElement("a");
    const url = URL.createObjectURL(blob);
    a.href = url;
    a.download = `snapmark-${new Date().toISOString().replace(/[:.]/g, "-")}.png`;
    // Give the browser time to start reading the URL for the download.
    setTimeout(() => URL.revokeObjectURL(url), 30_000);
    a.click();
    toast("Saved");
  } catch (err) {
    toast(`Save failed: ${err.message}`);
  }
};
const copy = async () => {
  if (!doc) return;
  try {
    await navigator.clipboard.write([new ClipboardItem({ "image/png": exportBlob() })]);
    toast("Copied to clipboard");
  } catch (err) {
    toast(`Copy failed: ${err.message}`);
  }
};
$("#save").onclick = save;
$("#copy").onclick = copy;

const isEditing = (target) => target instanceof HTMLElement
  && (target.matches("input, textarea") || target.isContentEditable);

const acceptsTextPaste = (target) => target instanceof HTMLElement
  && (target.isContentEditable || target.matches("textarea")
    || (target instanceof HTMLInputElement
      && ["text", "search", "url", "tel", "email", "password", "number"].includes(target.type)));

window.addEventListener("paste", (e) => {
  if (e.defaultPrevented || acceptsTextPaste(e.target)) return;
  const item = [...(e.clipboardData?.items ?? [])].find((i) => i.kind === "file" && i.type.startsWith("image/"));
  const file = item?.getAsFile();
  if (file) {
    e.preventDefault();
    loadBitmap(file);
  }
});
const stage = $("#stage");
stage.addEventListener("dragover", (e) => { e.preventDefault(); stage.classList.add("drag"); });
stage.addEventListener("dragleave", () => stage.classList.remove("drag"));
stage.addEventListener("drop", (e) => {
  e.preventDefault();
  stage.classList.remove("drag");
  const f = [...e.dataTransfer.files].find((x) => x.type.startsWith("image/"));
  if (f) loadBitmap(f);
});

const keys = { a: "arrow", r: "rect", e: "ellipse", l: "line", p: "pen", h: "highlight", t: "text", n: "step", b: "pixelate", k: "crop" };
window.addEventListener("keydown", (e) => {
  if (isEditing(e.target)) return;
  if (e.key === "Escape" && draft) { clearDraft(); render(); return; }
  const mod = e.ctrlKey || e.metaKey;
  const k = e.key.toLowerCase();
  if (mod && k === "z") { e.preventDefault(); e.shiftKey ? redo() : undo(); }
  else if (mod && k === "y") { e.preventDefault(); redo(); }
  else if (mod && k === "s") { e.preventDefault(); save(); }
  else if (mod && k === "c" && doc && !window.getSelection()?.toString()) { e.preventDefault(); copy(); }
  else if (!mod && k === "c") capture();
  else if (!mod && k === "o") $("#file").click();
  else if (!mod && keys[k]) setTool(keys[k]);
});

render();

// Test/automation hook.
window.snapmark = { loadBitmap, exportBlob, get doc() { return doc; }, undo, redo, setTool };
if ("serviceWorker" in navigator) navigator.serviceWorker.register("sw.js").catch(() => {});
