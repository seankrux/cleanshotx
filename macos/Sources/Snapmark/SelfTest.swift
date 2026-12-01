import AppKit

/// Headless checks run with `Snapmark --selftest`.
enum SelfTest {
    static func run() -> Int32 {
        var failures = 0
        func check(_ name: String, _ ok: Bool) {
            print(ok ? "PASS" : "FAIL", name)
            if !ok { failures += 1 }
        }

        // 400x300: left half white, right half a 2px green/black checkerboard.
        let base = Document.draw(size: CGSize(width: 400, height: 300)) { ctx in
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(CGRect(x: 0, y: 0, width: 400, height: 300))
            for x in stride(from: 200, to: 400, by: 2) {
                for y in stride(from: 0, to: 300, by: 2) {
                    ctx.setFillColor(((x + y) % 4 != 0 ? NSColor.black : NSColor.green).cgColor)
                    ctx.fill(CGRect(x: x, y: y, width: 2, height: 2))
                }
            }
        }
        var doc = Document(base: base)
        check("base renders upright", doc.render().pixel(10, 10)[0...2] == [255, 255, 255])
        check("checkerboard has detail", doc.render().pixel(250, 50) != doc.render().pixel(252, 50))

        let blue = NSColor(srgbRed: 0, green: 0, blue: 1, alpha: 1)
        doc.shapes.append(Shape(tool: .rect, start: CGPoint(x: 20, y: 20), end: CGPoint(x: 150, y: 120), color: blue, width: 4))
        let px = doc.render().pixel(20, 70)
        check("rectangle stroke is blue at top-left edge", px[0] < 30 && px[1] < 30 && px[2] > 220)
        check("rectangle interior untouched", doc.render().pixel(80, 70)[0...2] == [255, 255, 255])

        doc.shapes.append(Shape(tool: .pixelate, start: CGPoint(x: 210, y: 10), end: CGPoint(x: 390, y: 290), color: blue, width: 4))
        let out = doc.render()
        check("pixelate removes detail", out.pixel(250, 50) == out.pixel(252, 50))

        for t in [Tool.arrow, .ellipse, .line, .pen, .highlight, .step, .text] {
            var d = Document(base: base)
            d.shapes.append(Shape(tool: t, start: CGPoint(x: 30, y: 30), end: CGPoint(x: 180, y: 250),
                                  points: [CGPoint(x: 30, y: 30), CGPoint(x: 100, y: 140), CGPoint(x: 180, y: 250)],
                                  color: blue, width: 6, text: "Hi", number: 1))
            let changed = (0..<200).contains { i in d.render().pixel(30 + i % 150, 30 + i) != base.pixel(30 + i % 150, 30 + i) }
                || d.render().pixel(30, 30) != base.pixel(30, 30)
            check("\(t.rawValue) draws", changed)
        }

        let cropped = doc.cropped(to: CGRect(x: 50, y: 50, width: 200, height: 100))
        check("crop size", cropped.size == CGSize(width: 200, height: 100))
        check("crop keeps annotations", cropped.shapes.isEmpty && cropped.base.pixel(0, 0) == doc.render().pixel(50, 50))
        check("crop matches source across vector and pixelated regions",
              cropped.base.pixel(100, 20) == out.pixel(150, 70)
              && cropped.base.pixel(190, 60) == out.pixel(240, 110))
        check("crop limits its backing raster", cropped.base.bytesPerRow < out.bytesPerRow)
        check("out-of-bounds crop leaves the document intact",
              doc.cropped(to: CGRect(x: 500, y: 0, width: 100, height: 100)).base === base)

        let original = Document(base: base)
        var history = EditorHistory(maxSteps: 2)
        var current = original
        for _ in 0..<3 {
            let previous = current
            current.shapes.append(doc.shapes[0])
            history.record(previous: previous, current: current)
        }
        let undoOne = history.undo(current: current) ?? current
        let undoTwo = history.undo(current: undoOne) ?? undoOne
        check("undo evicts the oldest step and retains recent edits",
              undoOne.shapes.count == 2 && undoTwo.shapes.count == 1 && history.undo(current: undoTwo) == nil)
        let redoOne = history.redo(current: undoTwo) ?? undoTwo
        check("redo restores the next edit", redoOne.shapes.count == 2)
        history.record(previous: redoOne, current: cropped)
        check("a new edit clears redo history", history.redo(current: cropped) == nil)

        let baseBytes = base.bytesPerRow * base.height
        var bitmapHistory = EditorHistory(maxBytes: baseBytes - 1)
        bitmapHistory.record(previous: original, current: cropped)
        check("an oversized crop can be undone", bitmapHistory.undo(current: cropped)?.base === base)
        check("an oversized crop can be redone", bitmapHistory.redo(current: original)?.base === cropped.base)
        let smaller = cropped.cropped(to: CGRect(x: 0, y: 0, width: 40, height: 30))
        bitmapHistory.record(previous: cropped, current: smaller)
        check("an older oversized raster is evicted once a newer undo step is available",
              bitmapHistory.undo(current: smaller)?.base === cropped.base
              && bitmapHistory.undo(current: cropped) == nil)
        bitmapHistory.record(previous: original, current: doc)
        check("annotation-only history shares the active raster", bitmapHistory.undo(current: doc)?.base === base)

        var cropHistory = EditorHistory(maxBytes: baseBytes)
        cropHistory.record(previous: original, current: cropped)
        check("undo crop restores the original bitmap", cropHistory.undo(current: cropped)?.base === base)
        check("redo crop restores the crop bitmap", cropHistory.redo(current: original)?.base === cropped.base)

        let commands: [(String, NSEvent.ModifierFlags, EditorCommand)] = [
            ("z", .command, .undo), ("Z", [.command, .shift], .redo),
            ("c", .command, .copy), ("s", .command, .save)
        ]
        for (key, modifiers, command) in commands {
            check("editor shortcut \(command)", EditorCommand(characters: key, modifiers: modifiers) == command)
        }
        check("editor ignores unrelated shortcut variants",
              EditorCommand(characters: "c", modifiers: []) == nil
              && EditorCommand(characters: "s", modifiers: [.command, .option]) == nil
              && EditorCommand(characters: "c", modifiers: [.command, .shift]) == nil)

        func captureResult(_ mode: CaptureMode, status: Int32 = 0, diagnostic: String = "",
                           hasFile: Bool = false, hasImage: Bool = false, exitedNormally: Bool = true) -> CaptureCompletion {
            CaptureCompletion(mode: mode, exitedNormally: exitedNormally, status: status,
                              diagnostic: diagnostic, hasFile: hasFile, hasImage: hasImage)
        }
        check("silent interactive capture with no file is cancellation",
              captureResult(.area) == .cancelled && captureResult(.window) == .cancelled)
        check("capture nonzero exit surfaces a diagnostic",
              captureResult(.area, status: 1, diagnostic: "could not create image\n") == .failed("could not create image"))
        check("an interactive diagnostic with no file is a failure",
              captureResult(.window, diagnostic: "capture failed") == .failed("capture failed"))
        check("full-screen capture without a file is a failure",
              captureResult(.screen) == .failed("The macOS screenshot tool did not produce an image."))
        check("an unreadable capture file is a failure",
              captureResult(.area, hasFile: true) == .failed("The macOS screenshot tool produced an unreadable image."))
        check("signal termination is a capture failure",
              captureResult(.area, status: 15, exitedNormally: false)
              == .failed("The macOS screenshot tool was interrupted (signal 15)."))
        check("a valid image completes capture", captureResult(.screen, hasFile: true, hasImage: true) == .captured)

        let framed = doc.render(framed: true)
        check("frame pads", framed.width == 464 && framed.height == 364)

        let png = doc.render().pngData()
        check("png export", png.map { $0.starts(with: [0x89, 0x50, 0x4E, 0x47]) } ?? false)
        if let png, let dir = ProcessInfo.processInfo.environment["SNAPMARK_SELFTEST_OUT"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("selftest.png"))
        }

        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("snapmark-bad-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: bad) }
        do {
            try Data("not an image".utf8).write(to: bad)
            check("corrupt file is rejected", AppDelegate.load(bad) == nil)
        } catch {
            check("corrupt image fixture can be written", false)
        }

        let big = Document(base: Document.draw(size: CGSize(width: 5120, height: 2880)) { $0.fill(CGRect(x: 0, y: 0, width: 5120, height: 2880)) })
        let canvas = CanvasView(doc: big)
        canvas.frame = NSRect(x: 0, y: 0, width: 1280, height: 720)
        if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
            let start = ProcessInfo.processInfo.systemUptime
            for _ in 0..<10 { canvas.cacheDisplay(in: canvas.bounds, to: rep) }
            let perFrame = (ProcessInfo.processInfo.systemUptime - start) / 10 * 1000
            print(String(format: "INFO 5K canvas redraw %.1f ms", perFrame))
            check("5K canvas redraw under 50 ms", perFrame < 50)
        } else {
            check("5K canvas can allocate a preview bitmap", false)
        }

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
