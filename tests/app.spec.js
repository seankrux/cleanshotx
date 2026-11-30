import { test, expect } from "@playwright/test";

// Loads a 400x300 test image: left half white, right half a 2x2-px checkerboard.
const loadSample = (page) =>
  page.evaluate(async () => {
    const c = document.createElement("canvas");
    c.width = 400; c.height = 300;
    const g = c.getContext("2d");
    g.fillStyle = "#fff"; g.fillRect(0, 0, 400, 300);
    for (let x = 200; x < 400; x += 2) for (let y = 0; y < 300; y += 2) {
      g.fillStyle = (x + y) % 4 ? "#000" : "#0f0"; g.fillRect(x, y, 2, 2);
    }
    await window.snapmark.loadBitmap(await new Promise((r) => c.toBlob(r)));
  });

// Reads the exported PNG and returns its size plus RGBA at the given points.
const exported = (page, pts = []) =>
  page.evaluate(async (pts) => {
    const bmp = await createImageBitmap(await window.snapmark.exportBlob());
    const c = new OffscreenCanvas(bmp.width, bmp.height);
    const g = c.getContext("2d");
    g.drawImage(bmp, 0, 0);
    return { w: bmp.width, h: bmp.height, px: pts.map(([x, y]) => [...g.getImageData(x, y, 1, 1).data]) };
  }, pts);

// Drags across the canvas in image coordinates.
const drag = async (page, [x1, y1], [x2, y2]) => {
  const canvas = page.locator("#canvas");
  const b = await canvas.boundingBox();
  const [w, h] = await canvas.evaluate((c) => [c.width, c.height]);
  const sx = b.width / w, sy = b.height / h;
  await page.mouse.move(b.x + x1 * sx, b.y + y1 * sy);
  await page.mouse.down();
  await page.mouse.move(b.x + ((x1 + x2) / 2) * sx, b.y + ((y1 + y2) / 2) * sy, { steps: 4 });
  await page.mouse.move(b.x + x2 * sx, b.y + y2 * sy, { steps: 4 });
  await page.mouse.up();
};

test.beforeEach(async ({ page }) => {
  const errors = [];
  page.on("pageerror", (e) => errors.push(e.message));
  page.errors = errors;
  await page.goto("/");
});
test.afterEach(async ({ page }) => expect(page.errors).toEqual([]));

test("screen capture produces an editable image", async ({ page }) => {
  await expect(page.locator("#empty")).toBeVisible();
  await page.click("#capture");
  await expect(page.locator("#canvas")).toBeVisible();
  await expect(page.locator("#toast")).toHaveText("Captured");
  const { w, h } = await exported(page);
  expect(w).toBeGreaterThan(0);
  expect(h).toBeGreaterThan(0);
});

test("rectangle draws in the chosen color, undo and redo work", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  await page.locator("#color").fill("#0000ff");
  await drag(page, [20, 20], [150, 120]);
  let { px } = await exported(page, [[20, 70]]);
  expect(px[0].slice(0, 3)).toEqual([0, 0, 255]);
  await page.click("#undo");
  ({ px } = await exported(page, [[20, 70]]));
  expect(px[0].slice(0, 3)).toEqual([255, 255, 255]);
  await page.click("#redo");
  ({ px } = await exported(page, [[20, 70]]));
  expect(px[0].slice(0, 3)).toEqual([0, 0, 255]);
});

test("arrow, ellipse, pen, highlight, line and step tools add shapes", async ({ page }) => {
  await loadSample(page);
  for (const t of ["arrow", "ellipse", "pen", "highlight", "line"]) {
    await page.click(`[data-tool="${t}"]`);
    await drag(page, [20, 20], [180, 200]);
  }
  await page.click('[data-tool="step"]');
  await drag(page, [100, 250], [100, 250]);
  await drag(page, [150, 250], [150, 250]);
  const shapes = await page.evaluate(() => window.snapmark.doc.shapes.map((s) => s.n ?? s.type));
  expect(shapes).toEqual(["arrow", "ellipse", "pen", "highlight", "line", 1, 2]);
});

test("text tool places typed text", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="text"]');
  await drag(page, [30, 30], [30, 30]);
  await expect(page.locator("#text-entry")).toBeFocused();
  await page.keyboard.type("Hello");
  await page.keyboard.press("Enter");
  await expect(page.locator("#text-entry")).toHaveCount(0);
  const shape = await page.evaluate(() => window.snapmark.doc.shapes[0]);
  expect(shape).toMatchObject({ type: "text", text: "Hello" });
  await drag(page, [60, 60], [60, 60]);
  await page.keyboard.type("discard me");
  await page.keyboard.press("Escape");
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(1);
});

test("pixelate removes detail from the region", async ({ page }) => {
  await loadSample(page);
  const before = await exported(page, [[250, 50], [252, 50]]);
  expect(before.px[0]).not.toEqual(before.px[1]);
  await page.click('[data-tool="pixelate"]');
  await drag(page, [210, 10], [390, 290]);
  const after = await exported(page, [[250, 50], [252, 50]]);
  expect(after.px[0]).toEqual(after.px[1]);
});

test("crop shrinks the image and is undoable", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="crop"]');
  await drag(page, [50, 50], [250, 150]);
  expect(await exported(page)).toMatchObject({ w: 200, h: 100 });
  await page.keyboard.press("Control+z");
  expect(await exported(page)).toMatchObject({ w: 400, h: 300 });
  await page.click("#redo");
  expect(await exported(page)).toMatchObject({ w: 200, h: 100 });
});

test("a zero-area crop leaves the image intact", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="crop"]');
  await drag(page, [50, 50], [250, 50]);
  expect(await exported(page)).toMatchObject({ w: 400, h: 300 });
  await expect(page.locator("#undo")).toBeDisabled();
});

test("frame export pads the image", async ({ page }) => {
  await loadSample(page);
  await page.check("#frame");
  const { w, h } = await exported(page);
  expect([w, h]).toEqual([464, 364]);
});

test("save downloads a PNG and revokes its URL after a delay", async ({ page }) => {
  await loadSample(page);
  await page.clock.install();
  await page.evaluate(() => {
    window.revokedURLs = [];
    const revoke = URL.revokeObjectURL;
    URL.revokeObjectURL = (url) => {
      window.revokedURLs.push(url);
      revoke(url);
    };
  });
  const [dl] = await Promise.all([page.waitForEvent("download"), page.click("#save")]);
  expect(dl.suggestedFilename()).toMatch(/^snapmark-.*\.png$/);
  expect(await dl.failure()).toBeNull();
  expect(await page.evaluate(() => window.revokedURLs)).toEqual([]);
  await page.clock.fastForward(30_000);
  expect(await page.evaluate(() => window.revokedURLs)).toEqual([dl.url()]);
});

test("keyboard shortcuts switch tools", async ({ page }) => {
  await page.keyboard.press("b");
  await expect(page.locator('[data-tool="pixelate"]')).toHaveAttribute("aria-pressed", "true");
});

test("installable: manifest loads and service worker activates for offline use", async ({ page, context }) => {
  const m = await (await page.request.get("/manifest.webmanifest")).json();
  expect(m).toMatchObject({ name: "Snapmark", display: "standalone" });
  await page.evaluate(() => navigator.serviceWorker.ready);
  await page.reload();
  await context.setOffline(true);
  await page.reload();
  await expect(page.locator(".brand")).toHaveText("Snapmark");
  await context.setOffline(false);
});

test("Open is reachable by keyboard and opens the file picker", async ({ page }) => {
  // Set up browser interception before tabbing because Enter dispatches the click immediately.
  const [chooser] = await Promise.all([
    page.waitForEvent("filechooser"),
    (async () => {
      await page.keyboard.press("Tab");
      await page.keyboard.press("Tab");
      await expect(page.locator("#open")).toBeFocused();
      await page.keyboard.press("Enter");
    })(),
  ]);
  expect(await chooser.element().getAttribute("id")).toBe("file");
});

test("opening a new image keeps the previous one recoverable with undo", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  await drag(page, [20, 20], [150, 120]);
  await loadSample(page);
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(0);
  await page.click("#undo");
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(1);
});

test("open and crop evict old bitmaps while keeping recent undo and redo", async ({ page }) => {
  const loadLarge = (size) => page.evaluate(async (size) => {
    const image = document.createElement("canvas");
    image.width = image.height = size;
    image.getContext("2d").fillRect(0, 0, size, size);
    return window.snapmark.loadBitmap(await new Promise((resolve) => image.toBlob(resolve)));
  }, size);
  expect(await loadLarge(4096)).toBe(true);
  await page.click('[data-tool="crop"]');
  await drag(page, [512, 512], [2560, 2560]);
  const canvas = page.locator("#canvas");
  await expect(canvas).toHaveJSProperty("width", 2048);
  await expect(page.locator("#undo")).toBeEnabled();
  // The two 64 MiB originals and 16 MiB crop together exceed the 128 MiB budget.
  expect(await loadLarge(4096)).toBe(true);
  await page.click("#undo");
  await expect(canvas).toHaveJSProperty("width", 2048);
  await expect(page.locator("#undo")).toBeDisabled();
  await page.click("#redo");
  await expect(canvas).toHaveJSProperty("width", 4096);
  await expect(page.locator("#redo")).toBeDisabled();
});

test("annotation history is bounded when edits share a bitmap", async ({ page }) => {
  await loadSample(page);
  const undone = await page.evaluate(() => {
    window.snapmark.setTool("step");
    for (let i = 0; i < 105; i++) canvas.dispatchEvent(new PointerEvent("pointerdown"));
    for (let i = 0; i < 105; i++) window.snapmark.undo();
    return window.snapmark.doc.shapes.length;
  });
  expect(undone).toBe(5);
  await expect(page.locator("#undo")).toBeDisabled();
  await page.click("#redo");
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(6);
});

test("a crop exceeding the bitmap budget still supports undo and redo", async ({ page }) => {
  expect(await page.evaluate(async () => {
    const original = new OffscreenCanvas(7168, 4096);
    original.getContext("2d").fillRect(0, 0, 7168, 4096);
    return window.snapmark.loadBitmap(await original.convertToBlob());
  })).toBe(true);
  await page.click('[data-tool="crop"]');
  await drag(page, [512, 512], [4608, 3584]);
  const canvas = page.locator("#canvas");
  const [cropWidth, cropHeight] = await canvas.evaluate((element) => [element.width, element.height]);
  expect(cropWidth).toBeLessThan(7168);
  expect((7168 * 4096 + cropWidth * cropHeight) * 4).toBeGreaterThan(128 * 1024 * 1024);
  await expect(page.locator("#undo")).toBeEnabled();
  await page.keyboard.press("Control+z");
  await expect(canvas).toHaveJSProperty("width", 7168);
  await page.keyboard.press("Control+Shift+z");
  await expect(canvas).toHaveJSProperty("width", cropWidth);
});

test("a corrupt file shows an error instead of throwing", async ({ page }) => {
  await page.locator("#file").setInputFiles({ name: "bad.png", mimeType: "image/png", buffer: Buffer.from("nope") });
  await expect(page.locator("#toast")).toHaveText(/isn't an image/);
  await expect(page.locator("#empty")).toBeVisible();
});

test("copy and save are disabled until there is an image", async ({ page }) => {
  await expect(page.locator("#save")).toBeDisabled();
  await expect(page.locator("#copy")).toBeDisabled();
  await loadSample(page);
  await expect(page.locator("#save")).toBeEnabled();
});

test("Escape cancels a shape mid-drag and points clamp to the image", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  const b = await page.locator("#canvas").boundingBox();
  await page.mouse.move(b.x + 10, b.y + 10);
  await page.mouse.down();
  await page.mouse.move(b.x + 100, b.y + 100, { steps: 3 });
  await page.keyboard.press("Escape");
  await page.mouse.up();
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(0);
  await page.click('[data-tool="line"]');
  await page.mouse.move(b.x + b.width - 5, b.y + 20);
  await page.mouse.down();
  await page.mouse.move(b.x + b.width + 300, b.y + 20, { steps: 3 });
  await page.mouse.up();
  expect(await page.evaluate(() => window.snapmark.doc.shapes[0].x2)).toBe(400);
});

test("pointercancel clears the draft and a later stroke can commit", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  await page.evaluate(() => {
    canvas.addEventListener("pointerdown", (e) => { window.testPointerId = e.pointerId; }, { once: true });
  });
  const box = await page.locator("#canvas").boundingBox();
  await page.mouse.move(box.x + 20, box.y + 20);
  await page.mouse.down();
  await page.mouse.move(box.x + 100, box.y + 100);
  const overlayAlpha = () => page.locator("#overlay").evaluate((c) => c.getContext("2d").getImageData(20, 20, 1, 1).data[3]);
  expect(await overlayAlpha()).toBeGreaterThan(0);
  await page.evaluate(() => canvas.dispatchEvent(new PointerEvent("pointercancel", { pointerId: window.testPointerId })));
  expect(await overlayAlpha()).toBe(0);
  await page.mouse.up();
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(0);
  await drag(page, [20, 20], [150, 120]);
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(1);
});

test("drawing on a 5K image stays responsive", async ({ page }) => {
  await page.evaluate(async () => {
    const c = document.createElement("canvas");
    c.width = 5120; c.height = 2880;
    c.getContext("2d").fillRect(0, 0, 5120, 2880);
    await window.snapmark.loadBitmap(await new Promise((r) => c.toBlob(r)));
    canvas.addEventListener("pointerdown", (e) => { window.testPointerId = e.pointerId; }, { once: true });
  });
  await page.click('[data-tool="pen"]');
  const b = await page.locator("#canvas").boundingBox();
  await page.mouse.move(b.x + 50, b.y + 50);
  await page.mouse.down();
  const perMove = await page.evaluate(() => {
    const r = canvas.getBoundingClientRect();
    const t = performance.now();
    for (let i = 0; i < 10; i++) canvas.dispatchEvent(new PointerEvent("pointermove", {
      pointerId: window.testPointerId, clientX: r.left + 60 + i * 5, clientY: r.top + 60,
    }));
    return (performance.now() - t) / 10;
  });
  await page.mouse.up();
  expect(perMove).toBeLessThan(60);
  expect(await page.evaluate(() => window.snapmark.doc.shapes[0].points.length)).toBe(11);
});

test("copy puts the annotated PNG on the clipboard", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await loadSample(page);
  await page.click("#copy");
  await expect(page.locator("#toast")).toHaveText("Copied to clipboard");
  const size = await page.evaluate(async () => {
    const [item] = await navigator.clipboard.read();
    const bmp = await createImageBitmap(await item.getType("image/png"));
    return [bmp.width, bmp.height];
  });
  expect(size).toEqual([400, 300]);
});

test("Ctrl+C copies selected page text while an image is open", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await loadSample(page);
  await page.evaluate(() => getSelection().selectAllChildren(document.querySelector(".brand")));
  await page.keyboard.press("Control+c");
  expect((await page.evaluate(() => navigator.clipboard.readText())).trim()).toBe("Snapmark");
});

test("paste stays in the text input and still opens images outside it", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await loadSample(page);
  await page.click('[data-tool="text"]');
  await drag(page, [30, 30], [30, 30]);
  const input = page.locator("#text-entry");
  await expect(input).toBeFocused();
  await page.evaluate(() => navigator.clipboard.writeText("Pasted annotation"));
  await page.keyboard.press("Control+v");
  await expect(input).toHaveValue("Pasted annotation");

  const pasteImage = () => page.evaluate(async () => {
    const c = document.createElement("canvas");
    c.width = c.height = 20;
    const blob = await new Promise((resolve) => c.toBlob(resolve));
    const clipboardData = new DataTransfer();
    clipboardData.items.add(new File([blob], "pasted.png", { type: "image/png" }));
    clipboardData.setData("text/plain", "Pasted annotation");
    const event = new ClipboardEvent("paste", { clipboardData, bubbles: true, cancelable: true });
    document.activeElement.dispatchEvent(event);
    return event.defaultPrevented;
  });
  expect(await pasteImage()).toBe(false);
  await page.keyboard.press("Enter");
  expect(await page.evaluate(() => window.snapmark.doc.shapes[0])).toMatchObject({ text: "Pasted annotation" });
  expect(await pasteImage()).toBe(true);
  await expect(page.locator("#canvas")).toHaveJSProperty("width", 20);
});

test("capture tells the user what to do while the picker is open", async ({ page }) => {
  await page.evaluate(() => { navigator.mediaDevices.getDisplayMedia = () => new Promise(() => {}); });
  await page.click("#capture");
  await expect(page.locator("#toast")).toHaveText(/Choose a screen/);
});

test("image paste opens a PNG while the stroke-width slider has focus", async ({ page, context }) => {
  await context.grantPermissions(["clipboard-read", "clipboard-write"]);
  await loadSample(page);
  await page.evaluate(async () => {
    const image = new OffscreenCanvas(320, 180);
    image.getContext("2d").fillRect(0, 0, 320, 180);
    await navigator.clipboard.write([new ClipboardItem({ "image/png": image.convertToBlob() })]);
  });
  await page.locator("#width").focus();
  await page.keyboard.press("Control+v");
  await expect(page.locator("#canvas")).toHaveJSProperty("width", 320);
});

for (const [failure, message] of [
  ["playback", "Capture failed: Playback failed"],
  ["encoding", "Capture failed: Could not encode the captured image"],
  ["decoding", "That file isn't an image Snapmark can open"],
]) {
  test(`capture stops all tracks and reports a ${failure} error`, async ({ page }) => {
    await page.evaluate((failure) => {
      const sources = [document.createElement("canvas"), document.createElement("canvas")];
      for (const source of sources) source.getContext("2d").fillRect(0, 0, 10, 10);
      const tracks = sources.flatMap((source) => source.captureStream().getTracks());
      window.captureTracks = tracks;
      navigator.mediaDevices.getDisplayMedia = async () => new MediaStream(tracks);
      if (failure === "playback") {
        HTMLVideoElement.prototype.play = function () {
          window.captureVideo = this;
          return Promise.reject(new Error("Playback failed"));
        };
      }
      if (failure === "encoding") {
        HTMLCanvasElement.prototype.toBlob = (callback) => {
          window.tracksStoppedBeforeEncoding = tracks.every((track) => track.readyState === "ended");
          callback(null);
        };
      }
      if (failure === "decoding") {
        window.createImageBitmap = async () => { throw new Error("Invalid image"); };
      }
    }, failure);
    await page.click("#capture");
    await expect(page.locator("#toast")).toHaveText(message);
    await expect(page.locator("#empty")).toBeVisible();
    expect(await page.evaluate(() => window.captureTracks.map((track) => track.readyState))).toEqual(["ended", "ended"]);
    if (failure === "playback") expect(await page.evaluate(() => window.captureVideo.srcObject === null)).toBe(true);
    if (failure === "encoding") expect(await page.evaluate(() => window.tracksStoppedBeforeEncoding)).toBe(true);
  });
}
