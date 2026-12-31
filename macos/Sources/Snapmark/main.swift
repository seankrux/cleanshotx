import AppKit
import UniformTypeIdentifiers

enum CaptureMode {
    case area, window, screen
    var flags: [String] {
        switch self {
        case .area: return ["-i"]
        case .window: return ["-i", "-W"]
        case .screen: return []
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var editors: [EditorWindowController] = []
    private lazy var settingsController = SettingsWindowController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        defer { handleLaunchArguments() }
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "camera.viewfinder", accessibilityDescription: "Snapmark")
        let menu = NSMenu()
        menu.addItem(item("Capture Area", #selector(captureArea), "4"))
        menu.addItem(item("Capture Window", #selector(captureWindow), "5"))
        menu.addItem(item("Capture Screen", #selector(captureScreen), "3"))
        menu.addItem(.separator())
        menu.addItem(item("Open Image…", #selector(openImage), "o"))
        menu.addItem(.separator())
        menu.addItem(item("Settings…", #selector(openSettings), ","))
        menu.addItem(.separator())
        menu.addItem(item("Quit Snapmark", #selector(NSApplication.terminate(_:)), "q"))
        statusItem.menu = menu
    }

    private func item(_ title: String, _ action: Selector, _ key: String) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        if Int(key) != nil { i.keyEquivalentModifierMask = [.command, .shift, .option] }
        i.target = action == #selector(NSApplication.terminate(_:)) ? NSApp : self
        return i
    }

    @objc func captureArea() { capture(.area) }
    @objc func captureWindow() { capture(.window) }
    @objc func captureScreen() { capture(.screen) }
    @objc func openSettings() {
        NSApp.activate(ignoringOtherApps: true)
        settingsController.showWindow(nil)
    }

    /// Uses the system `screencapture` tool, which handles selection UI and Screen Recording permission.
    private func capture(_ mode: CaptureMode) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapmark-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x"] + mode.flags + [url.path]
        p.terminationHandler = { [weak self] _ in
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: url) }
                // Esc during selection leaves no file; that's a cancel, not an error.
                guard let img = Self.load(url) else { return }
                self?.edit(img)
            }
        }
        do { try p.run() } catch { NSAlert(error: error).runModal() }
    }

    @objc func openImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let img = Self.load(url) else {
            let alert = NSAlert()
            alert.messageText = "Snapmark can't open “\(url.lastPathComponent)”"
            alert.informativeText = "The file isn't an image, or it's damaged."
            alert.runModal()
            return
        }
        edit(img)
    }

    static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// `--open <image>` opens an editor; adding `--snapshot <out.png>` renders that window to a PNG and quits.
    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        guard let path = value("--open"), let img = Self.load(URL(fileURLWithPath: path)) else { return }
        edit(img)
        guard let out = value("--snapshot"), let ed = editors.last else { return }
        ed.demoAnnotate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let view = ed.window?.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            let ok = (try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out))) != nil
            exit(ok ? 0 : 3)
        }
    }

    private func edit(_ img: CGImage) {
        let ed = EditorWindowController(image: img)
        ed.onClose = { [weak self] e in self?.editors.removeAll { $0 === e } }
        editors.append(ed)
        NSApp.activate(ignoringOtherApps: true)
        ed.showWindow(nil)
    }
}

if CommandLine.arguments.contains("--selftest") {
    exit(SelfTest.run())
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
