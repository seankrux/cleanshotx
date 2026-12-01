import AppKit

enum CaptureOutput {
    static func copy(_ png: Data) throws {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        guard pasteboard.setData(png, forType: .png) else {
            throw OutputError.clipboard
        }
    }

    static func save(_ png: Data) throws -> URL {
        let url = CapturePreferences.exportFolder.appendingPathComponent(CapturePreferences.filename())
        try png.write(to: url, options: .withoutOverwriting)
        return url
    }

    enum OutputError: LocalizedError {
        case encoding, clipboard

        var errorDescription: String? {
            switch self {
            case .encoding: return "The screenshot could not be encoded as a PNG."
            case .clipboard: return "The screenshot could not be copied to the clipboard."
            }
        }
    }
}

final class CapturePreviewWindowController: NSWindowController, NSWindowDelegate {
    private static let contentSize = NSSize(width: 320, height: 252)
    private let image: CGImage
    private lazy var png = image.pngData()
    private let status = NSTextField(labelWithString: "")
    var onAnnotate: ((CGImage) -> Void)?
    var onClose: (() -> Void)?

    init(image: CGImage) {
        self.image = image
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.titled, .closable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        super.init(window: panel)
        panel.title = "Screenshot preview"
        panel.delegate = self
        panel.isReleasedWhenClosed = false
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.becomesKeyOnlyIfNeeded = true

        let thumbnail = NSImageView()
        thumbnail.image = NSImage(cgImage: image, size: .zero)
        thumbnail.imageScaling = .scaleProportionallyUpOrDown
        thumbnail.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        thumbnail.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        thumbnail.setAccessibilityLabel("Captured screenshot")

        let actions = NSStackView(views: [
            NSButton(title: "Annotate", target: self, action: #selector(annotate)),
            NSButton(title: "Copy", target: self, action: #selector(copyPNG)),
            NSButton(title: "Save", target: self, action: #selector(savePNG))
        ])
        actions.spacing = 8

        status.textColor = .secondaryLabelColor
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        status.stringValue = "\(image.width) × \(image.height) px"

        let stack = NSStackView(views: [thumbnail, actions, status])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(frame: NSRect(origin: .zero, size: Self.contentSize))
        content.addSubview(stack)
        panel.contentView = content
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 16),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -16),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 14),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: content.bottomAnchor, constant: -14),
            thumbnail.widthAnchor.constraint(equalTo: stack.widthAnchor),
            thumbnail.heightAnchor.constraint(equalToConstant: 160),
            status.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor)
        ])
        panel.setContentSize(Self.contentSize)
    }

    required init?(coder: NSCoder) { fatalError() }

    func present() {
        guard let panel = window else { return }
        let pointer = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(pointer) } ?? NSScreen.main
        if let frame = screen?.visibleFrame {
            panel.setFrameTopLeftPoint(NSPoint(
                x: frame.maxX - panel.frame.width - 20,
                y: frame.minY + panel.frame.height + 20
            ))
        }
        panel.orderFrontRegardless()
    }

    @objc private func annotate() {
        onAnnotate?(image)
        close()
    }

    @objc private func copyPNG() {
        showResult {
            try CaptureOutput.copy($0)
            return "PNG copied"
        }
    }

    @objc private func savePNG() {
        showResult { "Saved \(try CaptureOutput.save($0).lastPathComponent)" }
    }

    private func showResult(_ action: (Data) throws -> String) {
        do {
            guard let png else { throw CaptureOutput.OutputError.encoding }
            status.stringValue = try action(png)
            status.textColor = .secondaryLabelColor
        } catch {
            status.stringValue = error.localizedDescription
            status.textColor = .systemRed
        }
        status.toolTip = status.stringValue
    }

    func windowWillClose(_ notification: Notification) {
        onClose?()
    }
}
