import AppKit

/// Clean-room Settings window (`⌘,`) backed by `UserDefaults.standard`.
final class SettingsWindowController: NSWindowController {
    private let frameCheckbox = NSButton(checkboxWithTitle: "Include gradient frame on export", target: nil, action: nil)
    private let proCheckbox = NSButton(checkboxWithTitle: "Enable Snapmark Pro (original) features", target: nil, action: nil)

    static let frameByDefaultKey = "snapmark.settings.frameByDefault"

    init() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 420, height: 180),
            styleMask: [.titled, .closable],
            backing: .buffered,
            defer: false
        )
        window.title = "Snapmark Settings"
        window.center()
        super.init(window: window)
        setupUI()
    }

    required init?(coder: NSCoder) { fatalError() }

    private func setupUI() {
        guard let content = window?.contentView else { return }

        frameCheckbox.state = UserDefaults.standard.bool(forKey: Self.frameByDefaultKey) ? .on : .off
        frameCheckbox.target = self
        frameCheckbox.action = #selector(toggleFrame)
        frameCheckbox.setAccessibilityLabel("Include gradient frame on export")

        proCheckbox.state = ProEntitlement.isEnabled ? .on : .off
        proCheckbox.target = self
        proCheckbox.action = #selector(togglePro)
        proCheckbox.setAccessibilityLabel("Enable Snapmark Pro features")

        let stack = NSStackView(views: [frameCheckbox, proCheckbox])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false

        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 24),
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 24),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: content.trailingAnchor, constant: -24)
        ])
    }

    @objc private func toggleFrame() {
        UserDefaults.standard.set(frameCheckbox.state == .on, forKey: Self.frameByDefaultKey)
    }

    @objc private func togglePro() {
        ProEntitlement.isEnabled = (proCheckbox.state == .on)
    }
}
