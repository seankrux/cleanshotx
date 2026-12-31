import AppKit
import UniformTypeIdentifiers

/// Displays the document scaled to fit and turns mouse drags into shapes.
final class CanvasView: NSView {
    var doc: Document { didSet { rendered = doc.render(); needsDisplay = true } }
    /// The committed shapes rendered once per edit, so drag previews only draw the shape in progress.
    private var rendered: CGImage
    var tool: Tool = .arrow
    var color: NSColor = .systemRed
    var strokeWidth: CGFloat = 4
    var onCommit: (Document) -> Void = { _ in }
    private var draft: Shape?

    init(doc: Document) {
        self.doc = doc
        rendered = doc.render()
        super.init(frame: .zero)
        setAccessibilityLabel("Annotation Canvas")
    }
    required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    private var imageRect: CGRect {
        let s = doc.size
        let scale = min(bounds.width / s.width, bounds.height / s.height, 1)
        let w = s.width * scale, h = s.height * scale
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    private func toImage(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil), r = imageRect
        let x = (p.x - r.minX) / r.width * doc.size.width
        let y = (p.y - r.minY) / r.height * doc.size.height
        return CGPoint(x: min(max(x, 0), doc.size.width).rounded(), y: min(max(y, 0), doc.size.height).rounded())
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let r = imageRect
        Document.drawUpright(rendered, in: r, ctx: ctx)
        if let d = draft, d.tool != .crop {
            ctx.saveGState()
            ctx.clip(to: r)
            ctx.translateBy(x: r.minX, y: r.minY)
            ctx.scaleBy(x: r.width / doc.size.width, y: r.height / doc.size.height)
            Document.drawShape(d, base: doc.base, in: ctx)
            ctx.restoreGState()
        }
        if let d = draft, d.tool == .crop {
            let sx = r.width / doc.size.width
            let cr = CGRect(x: r.minX + d.rect.minX * sx, y: r.minY + d.rect.minY * sx,
                            width: d.rect.width * sx, height: d.rect.height * sx)
            let path = NSBezierPath(rect: cr)
            path.setLineDash([6, 4], count: 2, phase: 0)
            NSColor.white.setStroke()
            path.stroke()
        }
    }

    override var acceptsFirstResponder: Bool { true }

    /// Esc abandons the shape being dragged.
    override func cancelOperation(_ sender: Any?) {
        guard draft != nil else { return }
        draft = nil
        needsDisplay = true
    }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: e) }
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        let p = toImage(e)
        switch tool {
        case .text:
            guard let text = Self.ask("Text") else { return }
            commit(Shape(tool: .text, start: p, end: p, color: color, width: strokeWidth, text: text))
        case .step:
            let n = doc.shapes.filter { $0.tool == .step }.count + 1
            commit(Shape(tool: .step, start: p, end: p, color: color, width: strokeWidth, number: n))
        default:
            draft = Shape(tool: tool, start: p, end: p, points: [p], color: color, width: strokeWidth)
        }
    }

    override func mouseDragged(with e: NSEvent) {
        guard draft != nil else { return }
        let p = toImage(e)
        draft!.end = p
        draft!.points.append(p)
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard let s = draft else { return }
        draft = nil
        if s.rect.width < 3, s.rect.height < 3, s.points.count < 3 { needsDisplay = true; return }
        if s.tool == .crop { onCommit(doc.cropped(to: s.rect)) } else { commit(s) }
    }

    private func commit(_ s: Shape) {
        var next = doc
        next.shapes.append(s)
        onCommit(next)
    }

    static func ask(_ title: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        alert.accessoryView = field
        alert.addButton(withTitle: "Add")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return field.stringValue
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private let canvas: CanvasView
    private var past: [Document] = []
    private var future: [Document] = []
    private let frameToggle = NSButton(checkboxWithTitle: "Frame", target: nil, action: nil)
    var onClose: (EditorWindowController) -> Void = { _ in }

    init(image: CGImage) {
        canvas = CanvasView(doc: Document(base: image))
        let screen = NSScreen.main?.visibleFrame.size ?? CGSize(width: 1200, height: 800)
        let w = min(CGFloat(image.width), screen.width * 0.8), h = min(CGFloat(image.height), screen.height * 0.8) + 60
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: max(w, 760), height: max(h, 400)),
                              styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "Snapmark"
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        canvas.onCommit = { [weak self] in self?.apply($0) }

        let tools = NSSegmentedControl(labels: Tool.allCases.map(\.label), trackingMode: .selectOne,
                                       target: self, action: #selector(pickTool(_:)))
        tools.selectedSegment = 0
        tools.setAccessibilityLabel("Annotation Tools")
        let colorWell = NSColorWell()
        colorWell.color = canvas.color
        colorWell.target = self
        colorWell.action = #selector(pickColor(_:))
        colorWell.setAccessibilityLabel("Stroke Color")
        let slider = NSSlider(value: 4, minValue: 1, maxValue: 24, target: self, action: #selector(pickWidth(_:)))
        slider.widthAnchor.constraint(equalToConstant: 90).isActive = true
        slider.setAccessibilityLabel("Stroke Width")
        frameToggle.state = UserDefaults.standard.bool(forKey: SettingsWindowController.frameByDefaultKey) ? .on : .off
        frameToggle.setAccessibilityLabel("Include gradient frame")
        let bar = NSStackView(views: [tools, colorWell, slider, frameToggle,
                                      button("Undo", #selector(undo), "z"),
                                      button("Redo", #selector(redo), "Z"),
                                      button("Copy", #selector(copyImage), "c"),
                                      button("Save…", #selector(save), "s")])
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        let root = NSStackView(views: [bar, canvas])
        root.orientation = .vertical
        root.spacing = 0
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        window.contentView = root
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ title: String, _ action: Selector, _ key: String = "") -> NSButton {
        let btn = NSButton(title: title, target: self, action: action)
        if !key.isEmpty {
            btn.keyEquivalent = key
            btn.keyEquivalentModifierMask = key == key.uppercased() ? [.command, .shift] : [.command]
        }
        return btn
    }

    private func apply(_ next: Document) {
        past.append(canvas.doc)
        future.removeAll()
        canvas.doc = next
    }

    @objc private func pickTool(_ s: NSSegmentedControl) { canvas.tool = Tool.allCases[s.selectedSegment] }
    @objc private func pickColor(_ w: NSColorWell) { canvas.color = w.color }
    @objc private func pickWidth(_ s: NSSlider) { canvas.strokeWidth = CGFloat(s.doubleValue) }
    @objc func undo() { if let d = past.popLast() { future.append(canvas.doc); canvas.doc = d } }
    @objc func redo() { if let d = future.popLast() { past.append(canvas.doc); canvas.doc = d } }

    private var output: CGImage { canvas.doc.render(framed: frameToggle.state == .on) }

    @objc func copyImage() {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let png = output.pngData() { pb.setData(png, forType: .png) }
    }

    @objc func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = "Snapmark \(stamp).png"
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url, let png = output.pngData() else { return }
        do { try png.write(to: url) } catch { NSAlert(error: error).runModal() }
    }

    /// Sample annotations used by the `--snapshot` smoke run.
    func demoAnnotate() {
        let s = canvas.doc.size
        func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: s.width * x, y: s.height * y) }
        var d = canvas.doc
        d.shapes += [
            Shape(tool: .rect, start: pt(0.1, 0.15), end: pt(0.45, 0.5), color: .systemRed, width: 5),
            Shape(tool: .arrow, start: pt(0.8, 0.8), end: pt(0.5, 0.45), color: .systemRed, width: 5),
            Shape(tool: .pixelate, start: pt(0.55, 0.1), end: pt(0.9, 0.35), color: .systemRed, width: 5),
            Shape(tool: .step, start: pt(0.1, 0.7), end: pt(0.1, 0.7), color: .systemRed, width: 5, number: 1),
            Shape(tool: .text, start: pt(0.15, 0.66), end: pt(0.15, 0.66), color: .systemRed, width: 5, text: "Snapmark"),
        ]
        apply(d)
    }

    func windowWillClose(_ notification: Notification) { onClose(self) }
}
