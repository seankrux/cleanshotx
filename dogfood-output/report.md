# Snapmark dogfood report

- **Date:** 2026-11-29
- **Platform:** web (Chromium 159 headless), desktop 1280×800, mobile 390×844 (touch), dark mode, offline
- **Target:** Snapmark web app at `http://127.0.0.1:4173` (commit `64d3ca9` before fixes)
- **Tools:** `agent-device 0.21.41 --platform web` (audit, snapshot, clicks, screenshots); a Playwright journey probe (`dogfood-output/journeys.mjs`) for the steps the agent-device web backend can't drive: file chooser, canvas drags, paste, drop, touch
- **Scope:** every critical journey: capture, open, paste, drop, annotate (all 10 tools), undo/redo, crop, save, copy, replace image, keyboard-only use, mobile, dark mode, offline, large images, bad input

## Severity counts (before fixes)

| Critical | High | Medium | Low |
|---|---|---|---|
| 0 | 3 | 4 | 2 |

All 9 are fixed. Each fix has a regression test in `tests/app.spec.js`; the suite went from 10 to 16 tests and all 16 pass.

## Journeys

| Journey | Before | After |
|---|---|---|
| Open image (mouse) | Works, 800×500 loaded | Works |
| Board hidden before any image is loaded | n/a | Pass (a CSS regression introduced and fixed during this pass) |
| Open image (keyboard only) | **Fail**: Open never in the tab order | Pass: `capture \| open \| arrow …` |
| Capture screen | Works with a fake source (1280×720) | Works; blocked or unsupported capture now shows a message |
| Paste / drop image | Works (320×200, 250×150) | Works |
| Annotate: all tools, step numbering after undo | Works (`[1, 2]`) | Works |
| Undo / redo, crop + undo | Works (320×200 → 800×500, shapes restored) | Works |
| Save PNG | Works (18,380-byte download) | Works |
| Replace image with unsaved edits | **Fail**: 6 shapes and history silently lost | Pass: undo brings the previous image back, with a toast |
| Corrupt file | **Fail**: uncaught `The source image could not be decoded.`, no message | Pass: toast, no page error |
| Large image (5120×2880) drawing | **Fail**: 202.6 ms per pointer move (~5 fps) | Pass: 0.1 ms |
| Mobile 390 px | Toolbar 225 px tall, canvas 239 px | Toolbar 175 px, canvas 249 px, no horizontal overflow |
| Dark mode | White on `rgb(61,139,255)` for the pressed tool, readable | Same |
| Offline after first load | Works | Works |
| Accessibility audit (agent-device) | No findings | No findings |

## Findings

**SM-001 · High · accessibility · Open can't be reached by keyboard**
- Flow: Open image, keyboard only.
- Repro: load the page and press Tab 25 times.
- Expected: Open gets focus and Enter opens the picker.
- Actual: the tab stops were `capture | arrow | …`. Open was a `<label>` around a hidden input, so it never got focus.
- Fix: Open is now a real `<button>` that opens the file picker.
- Evidence: `dogfood-output/screenshots/initial.png`, probe output.

**SM-002 · High · functional · Opening a new image throws away all edits and history**
- Repro: open an image, draw 6 shapes, then open another image.
- Expected: confirm first, or let undo get the old image back.
- Actual: shapes went from 6 to 0, undo was disabled and no confirm appeared.
- Fix: opening an image is now an undoable step, and a toast says so.

**SM-003 · High · performance · Drawing on large captures runs at about 5 fps**
- Repro: open a 5120×2880 image, choose Pen and drag.
- Expected: under about 16–50 ms per move.
- Actual: 202.6 ms per pointer move; a 16-step drag took 3,840 ms. Every move redrew the whole image and every shape.
- Fix: the finished shapes are cached as one image, and the shape being drawn goes on its own overlay canvas, so a pointer move never repaints the image. Now 0.1 ms per move. (An earlier cache-only fix measured 20.2 ms, but on the loaded box it hit 86.6 ms and failed the test.)

**SM-004 · Medium · diagnostics · A corrupt or non-image file fails silently**
- Repro: open a file named `bad.png` containing the text "not an image".
- Expected: an error message.
- Actual: no message and an uncaught page error.
- Fix: the error is caught and shown as a toast.

**SM-005 · Medium · UX · A blocked or unsupported capture gives no feedback**
- Repro: `agent-device --platform web open …`, then `click 'label="Capture"'`.
- Actual: nothing happens (`dogfood-output/screenshots/j2-capture.png`). The code hid the `NotAllowedError` that a denied Screen Recording permission produces.
- Fix: there are now messages for blocked, failed and unsupported capture. Plain Chromium now shows `Capture failed: Not supported`.

**SM-006 · Medium · UX · The mobile toolbar takes over a quarter of the screen**
- At 390 px the toolbar wrapped to 225 px of the 844 px screen.
- Fix: the tools now sit in one row that scrolls sideways. The toolbar is 175 px and the canvas is taller.
- Evidence: `after-j9-mobile.png`.

**SM-007 · Medium · functional · Points dragged off the image were stored outside it**
- Repro: draw a line past the right edge of the image.
- Actual: the end point was stored at x=1000 on an 800-px-wide image, which can give crops and pixelation areas larger than the image.
- Fix: points are clamped to the image (x=800).

**SM-008 · Low · UX · Copy and Save were enabled with no image**
- Clicking them did nothing.
- Fix: they're disabled until an image is loaded (`after-j2-capture-feedback.png`).

**SM-009 · Low · UX · Esc didn't cancel a shape mid-drag**
- Repro: start a rectangle drag, press Esc, release.
- Actual: the rectangle was added anyway.
- Fix: Esc throws away the shape being drawn.

## Follow-up fixes (residual risks closed)

- **Capture waiting for a picker** (the agent-device backend never settles the capture request): a "Choose a screen, window or tab to capture" toast now shows as soon as you click Capture. `agent-device find text "Choose a screen"` returns `Found: true` (`after-j2-capture-waiting.png`), and a test fakes a picker that never answers.
- **Copy proven end to end:** a test reads the clipboard back and decodes a 400×300 PNG.
- **Text tool:** the browser's `prompt()` is replaced by an inline field on the canvas. Enter places the text, Esc cancels, and the field has an accessible label. Tested.
- **Native macOS app**, same classes of fixes:
  - The committed render is cached, so dragging only draws the shape in progress. A 5K canvas redraws in 25.5 ms, measured in CI.
  - Esc cancels a drag.
  - An unreadable file shows an alert.
  - The self-test checks the corrupt-file and 5K cases (`ALL PASSED`, CI run 46264847339).
- **Same file picked twice:** the input is reset after every pick.

Web suite: 18/18 passing. Native CI: success, and the release `Snapmark.zip` has been rebuilt.
