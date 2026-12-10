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
  const b = await page.locator("#canvas").boundingBox();
  const sx = b.width / 400, sy = b.height / 300;
  await page.mouse.move(b.x + x1 * sx, b.y + y1 * sy);
  await page.mouse.down();
  await page.mouse.move(b.x + ((x1 + x2) / 2) * sx, b.y + ((y1 + y2) / 2) * sy, { steps: 4 });
  await page.mouse.move(b.x + x2 * sx, b.y + y2 * sy, { steps: 4 });
  await page.mouse.up();
};

const deferFileDecodes = async (page) => {
  await page.evaluate(() => {
    const decode = window.createImageBitmap.bind(window);
    const pending = new Map();
    window.createImageBitmap = (file) => new Promise((resolve, reject) => {
      pending.set(file.name, () => decode(file).then(resolve, reject));
    });
    window.finishDecode = (name) => pending.get(name)();
  });
  return (name) => page.evaluate((name) => window.finishDecode(name), name);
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

test("capture reports a decode failure without announcing success", async ({ page }) => {
  await page.evaluate(() => {
    window.createImageBitmap = async () => { throw new Error("Invalid image"); };
  });
  await page.click("#capture");
  await expect(page.locator("#toast")).toHaveText("That file isn't an image Snapmark can open");
  await expect(page.locator("#empty")).toBeVisible();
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

for (const key of ["Enter", "Escape"]) {
  test(`text editor ignores ${key} during IME composition`, async ({ page, context, browserName }) => {
    test.skip(browserName !== "chromium", "Uses the Chromium IME protocol");
    await loadSample(page);
    await page.click('[data-tool="text"]');
    await drag(page, [30, 30], [30, 30]);
    const input = page.locator("#text-entry");
    await expect(input).toBeFocused();

    if (key === "Escape") await page.keyboard.insertText("Keep ");
    const ime = await context.newCDPSession(page);
    await ime.send("Input.imeSetComposition", { text: "にほ", selectionStart: 2, selectionEnd: 2 });
    await page.keyboard.press(key);
    await expect(input).toBeFocused();
    expect(await page.evaluate(() => window.snapmark.doc.shapes)).toEqual([]);

    if (key === "Enter") {
      await ime.send("Input.insertText", { text: "日本" });
      await expect(input).toHaveValue("日本");
      await page.keyboard.press("Enter");
      const shape = await page.evaluate(() => window.snapmark.doc.shapes[0]);
      expect(shape).toMatchObject({ type: "text", text: "日本" });
    } else {
      await ime.send("Input.imeSetComposition", { text: "", selectionStart: 0, selectionEnd: 0 });
      await expect(input).toHaveValue("Keep ");
      await page.keyboard.press("Escape");
      expect(await page.evaluate(() => window.snapmark.doc.shapes)).toEqual([]);
    }
    await expect(input).toHaveCount(0);
  });
}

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
});

test("frame export pads the image", async ({ page }) => {
  await loadSample(page);
  await page.check("#frame");
  const { w, h } = await exported(page);
  expect([w, h]).toEqual([464, 364]);
});

test("save downloads a PNG", async ({ page }) => {
  await loadSample(page);
  const [dl] = await Promise.all([page.waitForEvent("download"), page.click("#save")]);
  expect(dl.suggestedFilename()).toMatch(/^snapmark-.*\.png$/);
});

test("keyboard shortcuts switch tools", async ({ page }) => {
  await page.keyboard.press("b");
  await expect(page.locator('[data-tool="pixelate"]')).toHaveAttribute("aria-pressed", "true");
});

for (const [name, selector, nativeKey] of [
  ["Frame", "#frame", "Space"],
  ["Stroke width", "#width", "ArrowRight"],
]) {
  test(`document shortcuts work while ${name} has focus`, async ({ page }) => {
    await loadSample(page);
    await page.click('[data-tool="rect"]');
    await drag(page, [20, 20], [150, 120]);

    const control = page.locator(selector);
    await control.focus();
    await page.keyboard.press(nativeKey);
    if (selector === "#frame") await expect(control).toBeChecked();
    else await expect(control).toHaveValue("5");

    const shapeCount = () => page.evaluate(() => window.snapmark.doc.shapes.length);
    for (const modifier of ["Control", "Meta"]) {
      await page.keyboard.press(`${modifier}+z`);
      expect(await shapeCount()).toBe(0);
      await page.keyboard.press(`${modifier}+Shift+z`);
      expect(await shapeCount()).toBe(1);
    }

    const [download] = await Promise.all([page.waitForEvent("download"), page.keyboard.press("Control+s")]);
    expect(download.suggestedFilename()).toMatch(/^snapmark-.*\.png$/);
    await expect(control).toBeFocused();
  });
}

test("undo in annotation text leaves the drawing intact", async ({ page }) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  await drag(page, [20, 20], [150, 120]);
  await page.click('[data-tool="text"]');
  await drag(page, [30, 30], [30, 30]);

  const entry = page.locator("#text-entry");
  await expect(entry).toBeFocused();
  await page.keyboard.type("Draft annotation");
  await page.keyboard.press("Control+z");
  await expect(entry).toHaveValue("");
  expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(1);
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
  let reached = false;
  for (let i = 0; i < 4 && !reached; i++) {
    await page.keyboard.press("Tab");
    reached = await page.evaluate(() => document.activeElement.id === "open");
  }
  expect(reached).toBe(true);
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.keyboard.press("Enter")]);
  expect(chooser).toBeTruthy();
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

test("a slower image selection cannot replace the latest selection", async ({ page }) => {
  await loadSample(page);
  const finishDecode = await deferFileDecodes(page);

  const openImage = async (name, width) => {
    const data = await page.evaluate((width) => {
      const canvas = document.createElement("canvas");
      canvas.width = width;
      canvas.height = 40;
      return canvas.toDataURL("image/png").split(",")[1];
    }, width);
    await page.locator("#file").setInputFiles({ name, mimeType: "image/png", buffer: Buffer.from(data, "base64") });
  };
  await openImage("first.png", 120);
  await openImage("second.png", 240);

  const visibleWidth = () => page.locator("#canvas").evaluate((canvas) => canvas.width);
  await finishDecode("second.png");
  const afterSecond = await visibleWidth();
  await finishDecode("first.png");
  const afterFirst = await visibleWidth();
  await page.click("#undo");
  const afterUndo = await visibleWidth();
  await page.click("#redo");
  const afterRedo = await visibleWidth();

  expect({ afterSecond, afterFirst, afterUndo, afterRedo }).toEqual({
    afterSecond: 240, afterFirst: 240, afterUndo: 400, afterRedo: 240,
  });
});

test("only the latest image selection can report a decode error", async ({ page }) => {
  await loadSample(page);
  const finishDecode = await deferFileDecodes(page);
  const openInvalidImage = (name) => page.locator("#file").setInputFiles({
    name, mimeType: "image/png", buffer: Buffer.from("invalid image"),
  });
  await openInvalidImage("first.png");
  await openInvalidImage("second.png");

  const toast = page.locator("#toast");
  await finishDecode("first.png");
  const afterFirst = await toast.textContent();
  await finishDecode("second.png");

  expect(afterFirst).toBe("");
  await expect(toast).toHaveText("That file isn't an image Snapmark can open");
  await expect(page.locator("#canvas")).toHaveJSProperty("width", 400);
  await expect(page.locator("#undo")).toBeDisabled();
});

test("a corrupt file shows an error instead of throwing", async ({ page }) => {
  const [chooser] = await Promise.all([page.waitForEvent("filechooser"), page.click("#open")]);
  await chooser.setFiles({ name: "bad.png", mimeType: "image/png", buffer: Buffer.from("nope") });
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

const pressCanvas = async (page, x, y) => {
  const canvas = page.locator("#canvas");
  await canvas.evaluate((el) => {
    el.addEventListener("pointerdown", (e) => { el.dataset.testPointerId = String(e.pointerId); }, { once: true });
  });
  await page.mouse.move(x, y);
  await page.mouse.down();
  return Number(await canvas.getAttribute("data-test-pointer-id"));
};

const overlayHasInk = (page) => page.locator("#overlay").evaluate((el) => {
  const pixels = el.getContext("2d").getImageData(0, 0, el.width, el.height).data;
  return pixels.some((value, index) => index % 4 === 3 && value > 0);
});

const startRectangle = async (page) => {
  await loadSample(page);
  await page.click('[data-tool="rect"]');
  const canvas = page.locator("#canvas");
  const b = await canvas.boundingBox();
  const pointerId = await pressCanvas(page, b.x + b.width * 0.1, b.y + b.height * 0.1);
  await page.mouse.move(b.x + b.width * 0.4, b.y + b.height * 0.4, { steps: 3 });
  expect(await overlayHasInk(page)).toBe(true);
  return { canvas, pointerId, b };
};

for (const event of ["pointercancel", "lostpointercapture"]) {
  test(event + " clears the preview without committing a shape", async ({ page }) => {
    const { canvas, pointerId, b } = await startRectangle(page);
    const overlay = page.locator("#overlay");
    await overlay.evaluate((el) => {
      const ctx = el.getContext("2d");
      const clearRect = ctx.clearRect.bind(ctx);
      const strokeRect = ctx.strokeRect.bind(ctx);
      el.drawingOperations = [];
      ctx.clearRect = (...args) => {
        el.drawingOperations.push(["clear", ...args]);
        return clearRect(...args);
      };
      ctx.strokeRect = (...args) => {
        el.drawingOperations.push(["stroke", ...args]);
        return strokeRect(...args);
      };
    });
    await canvas.evaluate((el, { interruption, id }) => {
      if (interruption === "lostpointercapture") {
        el.releasePointerCapture(id);
      } else {
        el.dispatchEvent(new PointerEvent(interruption, { pointerId: id, pointerType: "mouse", bubbles: true }));
      }
    }, { interruption: event, id: pointerId });
    await page.mouse.move(b.x + b.width * 0.45, b.y + b.height * 0.45);
    const operations = await overlay.evaluate((el) => el.drawingOperations);
    await page.mouse.up();
    expect(operations).toEqual([["clear", 0, 0, 400, 300]]);
    expect(await page.evaluate(() => window.snapmark.doc.shapes)).toEqual([]);
    await expect(page.locator("#undo")).toBeDisabled();

    await drag(page, [20, 20], [100, 80]);
    expect(await page.evaluate(() => window.snapmark.doc.shapes.length)).toBe(1);
    await expect(page.locator("#undo")).toBeEnabled();
  });
}

test("a second pointer cannot change or commit an active shape", async ({ page }) => {
  const { canvas, pointerId, b } = await startRectangle(page);
  const preview = await page.locator("#overlay").evaluate((el) => el.toDataURL());
  await canvas.evaluate((el, { pointerId, b }) => {
    const event = { pointerId: pointerId + 1, pointerType: "touch", bubbles: true, clientX: b.x + b.width * 0.8, clientY: b.y + b.height * 0.8 };
    el.dispatchEvent(new PointerEvent("pointercancel", event));
    el.dispatchEvent(new PointerEvent("lostpointercapture", event));
    el.dispatchEvent(new PointerEvent("pointermove", event));
    el.dispatchEvent(new PointerEvent("pointerup", event));
  }, { pointerId, b });
  expect(await page.locator("#overlay").evaluate((el, expected) => el.toDataURL() === expected, preview)).toBe(true);
  expect(await page.evaluate(() => window.snapmark.doc.shapes)).toEqual([]);

  await page.mouse.up();
  const shapes = await page.evaluate(() => window.snapmark.doc.shapes);
  expect(shapes).toHaveLength(1);
  expect(shapes[0].x2).toBe(160);
});

test("drawing on a 5K image stays responsive", async ({ page }) => {
  await page.evaluate(async () => {
    const c = document.createElement("canvas");
    c.width = 5120; c.height = 2880;
    c.getContext("2d").fillRect(0, 0, 5120, 2880);
    await window.snapmark.loadBitmap(await new Promise((r) => c.toBlob(r)));
  });
  await page.click('[data-tool="pen"]');
  const b = await page.locator("#canvas").boundingBox();
  const pointerId = await pressCanvas(page, b.x + 50, b.y + 50);
  const perMove = await page.evaluate((pointerId) => {
    const r = canvas.getBoundingClientRect();
    const t = performance.now();
    for (let i = 0; i < 10; i++) canvas.dispatchEvent(new PointerEvent("pointermove", { pointerId, clientX: r.left + 60 + i * 5, clientY: r.top + 60, bubbles: true }));
    return (performance.now() - t) / 10;
  }, pointerId);
  await page.mouse.up();
  expect(perMove).toBeLessThan(60);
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

test("capture tells the user what to do while the picker is open", async ({ page }) => {
  await page.evaluate(() => { navigator.mediaDevices.getDisplayMedia = () => new Promise(() => {}); });
  await page.click("#capture");
  await expect(page.locator("#toast")).toHaveText(/Choose a screen/);
});

for (const [axis, end] of [
  ["horizontal", [250, 50]],
  ["vertical", [50, 150]],
]) {
  test(`a ${axis} crop drag leaves the image unchanged`, async ({ page }) => {
    await loadSample(page);
    await page.click('[data-tool="crop"]');
    await drag(page, [50, 50], end);
    const size = await page.evaluate(() => {
      const { width, height } = window.snapmark.doc.base;
      return [width, height];
    });
    expect(size).toEqual([400, 300]);
    await expect(page.locator("#undo")).toBeDisabled();
    expect(await exported(page)).toMatchObject({ w: 400, h: 300 });
  });
}
