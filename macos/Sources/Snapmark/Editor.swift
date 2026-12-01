import AppKit
import UniformTypeIdentifiers

enum EditorCommand {
    case undo, redo, copy, save

    init?(characters: String?, modifiers: NSEvent.ModifierFlags) {
        switch (characters?.lowercased(), Self.shortcutModifiers(modifiers)) {
        case ("z", .command): self = .undo
        case ("z", [.command, .shift]): self = .redo
        case ("c", .command): self = .copy
        case ("s", .command): self = .save
        default: return nil
        }
    }

    static func shortcutModifiers(_ flags: NSEvent.ModifierFlags) -> NSEvent.ModifierFlags {
        flags.intersection([.command, .shift, .control, .option, .function])
    }
}

/// Displays the document scaled to fit and turns mouse drags into shapes.
final class CanvasView: NSView, NSTextFieldDelegate {
    private struct TextEntry {
        var shape: Shape
        let field: NSTextField
    }

    var doc: Document {
        didSet {
            rendered = doc.shapes.isEmpty ? doc.base : doc.render()
            needsDisplay = true
        }
    }
    /// The committed shapes rendered once per edit, so drag previews only draw the shape in progress.
    private var rendered: CGImage
    var tool: Tool = .arrow
    var color: NSColor = .systemRed
    var strokeWidth: CGFloat = 4
    var onCommit: (Document) -> Void = { _ in }
    var onCommand: (EditorCommand) -> Void = { _ in }
    private var draft: Shape?
    private var textEntry: TextEntry?

    init(doc: Document) {
        self.doc = doc
        rendered = doc.shapes.isEmpty ? doc.base : doc.render()
        super.init(frame: .zero)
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

    func cancelDraft() {
        guard draft != nil else { return }
        draft = nil
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        cancelDraft()
        return super.resignFirstResponder()
    }

    override func cancelOperation(_ sender: Any?) { cancelDraft() }

    override func keyDown(with e: NSEvent) {
        if e.keyCode == 53, EditorCommand.shortcutModifiers(e.modifierFlags).isEmpty {
            cancelOperation(nil)
        } else {
            super.keyDown(with: e)
        }
    }

    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        if super.performKeyEquivalent(with: e) { return true }
        guard let window, window.isKeyWindow, NSApp.modalWindow == nil else { return false }
        let command = EditorCommand(characters: e.charactersIgnoringModifiers, modifiers: e.modifierFlags)
        if let editor = window.firstResponder as? NSTextView {
            guard textEntry?.field.currentEditor() === editor, !editor.hasMarkedText() else { return false }
            // Accessory apps have no Edit menu to dispatch standard editing commands.
            switch command {
            case .undo: editor.undoManager?.undo()
            case .redo: editor.undoManager?.redo()
            case .copy: editor.copy(nil)
            default:
                guard EditorCommand.shortcutModifiers(e.modifierFlags) == .command else { return false }
                switch e.charactersIgnoringModifiers?.lowercased() {
                case "x": editor.cut(nil)
                case "v": editor.paste(nil)
                case "a": editor.selectAll(nil)
                default: return false
                }
            }
            return true
        }
        guard !(window.firstResponder is NSTextField), let command else { return false }
        onCommand(command)
        return true
    }

    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        guard !imageRect.isEmpty else { return }
        let p = toImage(e)
        switch tool {
        case .text:
            guard imageRect.contains(convert(e.locationInWindow, from: nil)) else { return }
            beginText(at: p)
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
        if draft!.tool == .pen || draft!.tool == .highlight {
            draft!.points.append(p)
        }
        needsDisplay = true
    }

    override func mouseUp(with e: NSEvent) {
        guard let s = draft else { return }
        cancelDraft()
        if s.rect.width < 3, s.rect.height < 3, s.points.count < 3 { return }
        if s.tool == .crop {
            guard !s.rect.isEmpty else { return }
            onCommit(doc.cropped(to: s.rect))
        } else {
            commit(s)
        }
    }

    private func commit(_ s: Shape) {
        var next = doc
        next.shapes.append(s)
        onCommit(next)
    }

    private func beginText(at point: CGPoint) {
        let field = NSTextField()
        field.delegate = self
        field.isEditable = true
        field.isSelectable = true
        field.isBezeled = true
        field.drawsBackground = true
        field.placeholderString = "Annotation text"
        field.setAccessibilityLabel("Annotation text")
        field.textColor = color
        field.cell?.usesSingleLineMode = true
        textEntry = TextEntry(shape: Shape(tool: .text, start: point, end: point,
                                          color: color, width: strokeWidth), field: field)
        addSubview(field)
        positionTextField()
        if window?.makeFirstResponder(field) == true, let editor = field.currentEditor() as? NSTextView {
            editor.allowsUndo = true
        } else {
            finishText("", refocus: false)
        }
    }

    override func layout() {
        super.layout()
        positionTextField()
    }

    private func positionTextField() {
        guard let entry = textEntry else { return }
        let rect = imageRect
        let scale = rect.width / doc.size.width
        let field = entry.field
        let font = NSFont.systemFont(ofSize: max(13, entry.shape.textPointSize * scale), weight: .semibold)
        field.font = font
        let width = min(bounds.width, max(220, font.pointSize * 6))
        let height = min(bounds.height, max(24, field.intrinsicContentSize.height))
        let x = rect.minX + entry.shape.start.x * scale
        let y = rect.minY + entry.shape.start.y * scale
        field.frame = CGRect(x: min(x, bounds.maxX - width), y: min(y, bounds.maxY - height),
                             width: width, height: height)
    }

    func commitTextEntry() {
        guard let field = textEntry?.field else { return }
        finishText((field.currentEditor() as? NSTextView)?.string ?? field.stringValue, refocus: true)
    }

    private func finishText(_ text: String, refocus: Bool) {
        guard var entry = textEntry else { return }
        textEntry = nil
        if refocus {
            window?.makeFirstResponder(self)
            entry.field.removeFromSuperview()
        } else {
            // Let AppKit finish releasing the shared field editor after its blur notification.
            let field = entry.field
            DispatchQueue.main.async { field.removeFromSuperview() }
        }
        entry.shape.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !entry.shape.text.isEmpty { commit(entry.shape) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard let entry = textEntry, control === entry.field, !textView.hasMarkedText() else { return false }
        switch selector {
        case #selector(NSStandardKeyBindingResponding.insertNewline(_:)):
            finishText(textView.string, refocus: true)
        case #selector(NSResponder.cancelOperation(_:)):
            finishText("", refocus: true)
        default:
            return false
        }
        return true
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = textEntry?.field, (notification.object as? NSTextField) === field else { return }
        finishText(field.stringValue, refocus: false)
    }
}

final class EditorWindowController: NSWindowController, NSWindowDelegate {
    private let canvas: CanvasView
    private var history = EditorHistory()
    private let frameToggle = NSButton(checkboxWithTitle: "Frame", target: nil, action: nil)
    private let status = NSTextField(labelWithString: "")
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
        canvas.onCommand = { [weak self] command in
            switch command {
            case .undo: self?.undo()
            case .redo: self?.redo()
            case .copy: self?.copyImage()
            case .save: self?.save()
            }
        }

        let tools = NSSegmentedControl(labels: Tool.allCases.map(\.label), trackingMode: .selectOne,
                                       target: self, action: #selector(pickTool(_:)))
        tools.selectedSegment = 0
        let colorWell = NSColorWell()
        colorWell.color = canvas.color
        colorWell.target = self
        colorWell.action = #selector(pickColor(_:))
        let slider = NSSlider(value: 4, minValue: 1, maxValue: 24, target: self, action: #selector(pickWidth(_:)))
        slider.widthAnchor.constraint(equalToConstant: 90).isActive = true
        frameToggle.target = self
        frameToggle.action = #selector(clearStatus)
        let bar = NSStackView(views: [tools, colorWell, slider, frameToggle,
                                      button("Undo", #selector(undo)), button("Redo", #selector(redo)),
                                      button("Copy", #selector(copyImage)), button("Save…", #selector(save))])
        bar.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        status.alignment = .center
        status.lineBreakMode = .byTruncatingTail
        status.heightAnchor.constraint(equalToConstant: 22).isActive = true
        let root = NSStackView(views: [bar, canvas, status])
        root.orientation = .vertical
        root.alignment = .centerX
        root.spacing = 0
        canvas.translatesAutoresizingMaskIntoConstraints = false
        canvas.setContentHuggingPriority(.defaultLow, for: .vertical)
        canvas.widthAnchor.constraint(equalTo: root.widthAnchor).isActive = true
        status.widthAnchor.constraint(equalTo: root.widthAnchor, constant: -24).isActive = true
        window.contentView = root
        window.initialFirstResponder = canvas
        window.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func button(_ title: String, _ action: Selector) -> NSButton {
        NSButton(title: title, target: self, action: action)
    }

    private func apply(_ next: Document) {
        history.record(previous: canvas.doc, current: next)
        canvas.doc = next
        clearStatus()
    }

    @objc private func pickTool(_ s: NSSegmentedControl) {
        canvas.commitTextEntry()
        canvas.tool = Tool.allCases[s.selectedSegment]
    }
    @objc private func pickColor(_ w: NSColorWell) { canvas.color = w.color }
    @objc private func pickWidth(_ s: NSSlider) { canvas.strokeWidth = CGFloat(s.doubleValue) }
    @objc func undo() {
        canvas.commitTextEntry()
        canvas.cancelDraft()
        if let doc = history.undo(current: canvas.doc) {
            canvas.doc = doc
            clearStatus()
        }
    }

    @objc func redo() {
        canvas.commitTextEntry()
        canvas.cancelDraft()
        if let doc = history.redo(current: canvas.doc) {
            canvas.doc = doc
            clearStatus()
        }
    }

    private var output: CGImage { canvas.doc.render(framed: frameToggle.state == .on) }

    @objc private func clearStatus() { status.stringValue = "" }

    @objc func copyImage() {
        canvas.commitTextEntry()
        do {
            guard let png = output.pngData() else { throw CaptureOutput.OutputError.encoding }
            try CaptureOutput.copy(png)
            status.textColor = .secondaryLabelColor
            status.stringValue = "PNG copied to clipboard"
        } catch {
            status.textColor = .systemRed
            status.stringValue = error.localizedDescription
        }
    }

    @objc func save() {
        canvas.commitTextEntry()
        clearStatus()
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = CapturePreferences.filename()
        panel.directoryURL = CapturePreferences.exportFolder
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

    func windowDidResignKey(_ notification: Notification) { canvas.cancelDraft() }
    func windowWillClose(_ notification: Notification) { onClose(self) }
}
