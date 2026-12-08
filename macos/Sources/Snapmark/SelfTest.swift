import AppKit

/// Headless checks of the rendering pipeline, run with `Snapmark --selftest`.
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

        let framed = doc.render(framed: true)
        check("frame pads", framed.width == 464 && framed.height == 364)

        let png = doc.render().pngData()
        check("png export", png.map { $0.starts(with: [0x89, 0x50, 0x4E, 0x47]) } ?? false)
        if let png, let dir = ProcessInfo.processInfo.environment["SNAPMARK_SELFTEST_OUT"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("selftest.png"))
        }

        let bad = FileManager.default.temporaryDirectory.appendingPathComponent("snapmark-bad.png")
        try? Data("not an image".utf8).write(to: bad)
        check("corrupt file is rejected", AppDelegate.load(bad) == nil)

        let big = Document(base: Document.draw(size: CGSize(width: 5120, height: 2880)) { $0.fill(CGRect(x: 0, y: 0, width: 5120, height: 2880)) })
        let t0 = Date()
        let canvas = CanvasView(doc: big)
        canvas.frame = NSRect(x: 0, y: 0, width: 1280, height: 720)
        if let rep = canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds) {
            for _ in 0..<10 { canvas.cacheDisplay(in: canvas.bounds, to: rep) }
        }
        let perFrame = Date().timeIntervalSince(t0) / 10 * 1000
        print(String(format: "INFO 5K canvas redraw %.1f ms", perFrame))
        check("5K canvas redraw under 100 ms", perFrame < 100)

        ProSelfTest.run(base: base, check: check)

        print(failures == 0 ? "ALL PASSED" : "\(failures) FAILED")
        return failures == 0 ? 0 : 1
    }
}
