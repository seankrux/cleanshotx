import AppKit
import CoreGraphics
import ImageIO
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

enum CaptureCompletion: Equatable {
    case captured, cancelled, failed(String)

    init(mode: CaptureMode, exitedNormally: Bool, status: Int32, diagnostic: String,
         hasFile: Bool, hasImage: Bool) {
        let message = diagnostic.trimmingCharacters(in: .whitespacesAndNewlines)
        if !exitedNormally {
            self = .failed("The macOS screenshot tool was interrupted (signal \(status)).")
        } else if status != 0 {
            self = .failed(message.isEmpty ? "The macOS screenshot tool exited with status \(status)." : message)
        } else if hasImage {
            self = .captured
        } else if hasFile {
            self = .failed("The macOS screenshot tool produced an unreadable image.")
        } else if mode != .screen && message.isEmpty {
            self = .cancelled
        } else {
            self = .failed(message.isEmpty ? "The macOS screenshot tool did not produce an image." : message)
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItem: NSStatusItem!
    private var editors: [EditorWindowController] = []
    private lazy var settings = SettingsWindowController()
    private var capturePreview: CapturePreviewWindowController?
    private var isCapturing = false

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
        settings.showWindow(nil)
        settings.window?.makeKeyAndOrderFront(nil)
    }

    /// Uses the system `screencapture` tool, which handles selection UI and Screen Recording permission.
    private func capture(_ mode: CaptureMode) {
        guard !isCapturing else { return }
        isCapturing = true
        if !CGPreflightScreenCaptureAccess() {
            NSApp.activate(ignoringOtherApps: true)
            guard CGRequestScreenCaptureAccess() else {
                isCapturing = false
                captureError("Screen Recording permission is required",
                             "In System Settings → Privacy & Security, allow Snapmark under Screen Recording (or Screen & System Audio Recording), then reopen Snapmark and try again.")
                return
            }
        }
        capturePreview?.window?.orderOut(nil)

        let url = FileManager.default.temporaryDirectory.appendingPathComponent("snapmark-\(UUID().uuidString).png")
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        p.arguments = ["-x"] + mode.flags + [url.path]
        let stderr = Pipe()
        p.standardError = stderr
        do {
            try p.run()
        } catch {
            isCapturing = false
            capturePreview?.present()
            captureError("Snapmark couldn’t take a screenshot", error.localizedDescription)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            // Drain before waiting so a full pipe cannot block the capture process.
            let diagnostic = String(decoding: stderr.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            p.waitUntilExit()
            let exitedNormally = p.terminationReason == .exit
            let status = p.terminationStatus
            let hasFile = FileManager.default.fileExists(atPath: url.path)
            let image = exitedNormally && status == 0 && hasFile ? Self.load(url) : nil
            let completion = CaptureCompletion(mode: mode, exitedNormally: exitedNormally,
                                               status: status, diagnostic: diagnostic,
                                               hasFile: hasFile, hasImage: image != nil)
            DispatchQueue.main.async {
                defer { try? FileManager.default.removeItem(at: url) }
                guard let self else { return }
                self.isCapturing = false
                if let image, completion == .captured {
                    self.finishCapture(image)
                    return
                }
                self.capturePreview?.present()
                if case let .failed(message) = completion {
                    self.captureError("Snapmark couldn’t take a screenshot", message)
                }
            }
        }
    }

    private func finishCapture(_ image: CGImage) {
        let defaults = UserDefaults.standard
        let openEditor = defaults.object(forKey: CapturePreferences.annotateKey) as? Bool ?? true
        let copyPNG = defaults.bool(forKey: CapturePreferences.copyKey)
        let savePNG = defaults.bool(forKey: CapturePreferences.saveKey)
        let showPreview = defaults.bool(forKey: CapturePreferences.previewKey)

        if defaults.bool(forKey: CapturePreferences.soundKey) {
            NSSound(named: NSSound.Name("Glass"))?.play()
        }
        capturePreview?.close()
        if openEditor || (!showPreview && !copyPNG && !savePNG) {
            edit(image)
        }
        if showPreview { presentCapturePreview(image) }
        guard copyPNG || savePNG else { return }
        guard let png = image.pngData() else {
            if !openEditor && !showPreview { edit(image) }
            captureOutputError("The screenshot could not be encoded as a PNG.")
            return
        }

        var failures: [String] = []
        var hasOutput = false
        if copyPNG {
            do {
                try CaptureOutput.copy(png)
                hasOutput = true
            } catch {
                failures.append(error.localizedDescription)
            }
        }
        if savePNG {
            do {
                _ = try CaptureOutput.save(png)
                hasOutput = true
            } catch {
                failures.append("Could not save to \(CapturePreferences.exportFolder.path): \(error.localizedDescription)")
            }
        }
        if !failures.isEmpty {
            if !openEditor && !showPreview && !hasOutput { edit(image) }
            captureOutputError(failures.joined(separator: "\n"))
        }
    }

    private func presentCapturePreview(_ image: CGImage) {
        let preview = CapturePreviewWindowController(image: image)
        preview.onAnnotate = { [weak self] image in self?.edit(image) }
        preview.onClose = { [weak self] in self?.capturePreview = nil }
        capturePreview = preview
        preview.present()
    }

    private func captureOutputError(_ message: String) {
        captureError("Snapmark couldn’t finish the capture actions", message)
    }

    private func captureError(_ title: String, _ message: String) {
        NSApp.activate(ignoringOtherApps: true)
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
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

    nonisolated static func load(_ url: URL) -> CGImage? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(src, 0, nil)
    }

    /// Add `--snapshot <out.png>` to a window launch command to render it and quit.
    private func handleLaunchArguments() {
        let args = CommandLine.arguments
        func value(_ flag: String) -> String? {
            args.firstIndex(of: flag).flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        }
        let window: NSWindow?
        if args.contains("--settings") {
            openSettings()
            window = settings.window
        } else if let path = value("--capture-preview") {
            guard let img = Self.load(URL(fileURLWithPath: path)) else { exit(2) }
            presentCapturePreview(img)
            window = capturePreview?.window
        } else {
            guard let path = value("--open"), let img = Self.load(URL(fileURLWithPath: path)) else { return }
            edit(img)
            if value("--snapshot") != nil { editors.last?.demoAnnotate() }
            window = editors.last?.window
        }
        guard let out = value("--snapshot") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            guard let window, let view = window.contentView else { exit(2) }
            view.layoutSubtreeIfNeeded()
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { exit(2) }
            view.cacheDisplay(in: view.bounds, to: rep)
            guard let content = rep.cgImage else { exit(2) }
            let bounds = CGRect(x: 0, y: 0, width: content.width, height: content.height)
            var png: Data?
            view.effectiveAppearance.performAsCurrentDrawingAppearance {
                // cacheDisplay renders the view hierarchy without the window's backing color.
                png = Document.draw(size: bounds.size) { context in
                    context.setFillColor(window.backgroundColor.cgColor)
                    context.fill(bounds)
                    Document.drawUpright(content, in: bounds, ctx: context)
                }.pngData()
            }
            guard let png else { exit(3) }
            let ok = (try? png.write(to: URL(fileURLWithPath: out))) != nil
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
