import AppKit
import ServiceManagement
import SwiftUI

enum CapturePreferences {
    static let soundKey = "captureSound"
    static let annotateKey = "captureOpenEditor"
    static let copyKey = "captureCopyPNG"
    static let saveKey = "captureSavePNG"
    static let previewKey = "captureShowPreview"
    static let folderKey = "captureExportFolder"

    static var exportFolder: URL {
        let path = UserDefaults.standard.string(forKey: folderKey) ?? ""
        if !path.isEmpty { return URL(fileURLWithPath: path, isDirectory: true) }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    static func filename() -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let stamp = formatter.string(from: Date()).replacingOccurrences(of: ":", with: "-")
        return "Snapmark \(stamp).png"
    }
}

final class SettingsWindowController: NSWindowController {
    init() {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SnapmarkSettings()))
        window.title = "Snapmark Settings"
        window.styleMask = [.titled, .closable]
        window.setContentSize(NSSize(width: 680, height: 420))
        window.isReleasedWhenClosed = false
        window.center()
        super.init(window: window)
    }

    required init?(coder: NSCoder) { fatalError() }
}

private struct SnapmarkSettings: View {
    private enum Page: String, CaseIterable {
        case capture = "Capture"
        case storage = "Storage"
        case app = "App"

        var symbol: String {
            switch self {
            case .capture: return "viewfinder"
            case .storage: return "folder"
            case .app: return "gearshape"
            }
        }
    }

    @State private var page: Page = .capture
    @AppStorage(CapturePreferences.soundKey) private var playSound = false
    @AppStorage(CapturePreferences.annotateKey) private var openEditor = true
    @AppStorage(CapturePreferences.copyKey) private var copyPNG = false
    @AppStorage(CapturePreferences.saveKey) private var savePNG = false
    @AppStorage(CapturePreferences.previewKey) private var showPreview = false
    @AppStorage(CapturePreferences.folderKey) private var folder = ""
    @State private var loginStatus: SMAppService.Status = .notRegistered
    @State private var loginError = ""
    @State private var showsLoginError = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 7) {
                Label("Snapmark", systemImage: "camera.viewfinder")
                    .font(.headline)
                    .padding(.bottom, 14)
                ForEach(Page.allCases, id: \.self) { destination in
                    Button {
                        page = destination
                    } label: {
                        Label(destination.rawValue, systemImage: destination.symbol)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                page == destination ? Color.accentColor.opacity(0.18) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 7)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(page == destination ? .isSelected : [])
                }
                Spacer()
            }
            .padding(16)
            .frame(width: 161)
            .background(.regularMaterial)
            Divider()
            VStack(alignment: .leading, spacing: 14) {
                Text(page.rawValue).font(.largeTitle.weight(.semibold))
                switch page {
                case .capture: captureForm
                case .storage: storageForm
                case .app: appForm
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: 680, height: 420)
        .onAppear(perform: refreshLoginStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshLoginStatus()
        }
        .alert("Couldn’t update the login item", isPresented: $showsLoginError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(loginError)
        }
    }

    private var captureForm: some View {
        Form {
            Section("Feedback") {
                Toggle("Play a sound after capture", isOn: $playSound)
            }
            Section("After taking a screenshot") {
                Toggle("Show the screenshot preview", isOn: $showPreview)
                Toggle("Open the annotation editor", isOn: $openEditor)
                Toggle("Copy the PNG to the clipboard", isOn: $copyPNG)
                Toggle("Save the PNG automatically", isOn: $savePNG)
                if !showPreview && !openEditor && !copyPNG && !savePNG {
                    Text("Snapmark opens the editor when no action is selected.")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var appForm: some View {
        Form {
            Section("Startup") {
                Toggle("Open Snapmark at login", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: updateLoginItem
                ))
                if loginStatus == .requiresApproval {
                    Button("Approve in System Settings…") {
                        SMAppService.openSystemSettingsLoginItems()
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func refreshLoginStatus() {
        loginStatus = SMAppService.mainApp.status
    }

    private func updateLoginItem(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled {
                try service.register()
            } else {
                try service.unregister()
            }
        } catch {
            loginError = error.localizedDescription
            showsLoginError = true
        }
        refreshLoginStatus()
    }

    private var storageForm: some View {
        Form {
            Section("Export folder") {
                LabeledContent("Location") {
                    Text(folder.isEmpty ? "Desktop" : folder)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                HStack {
                    Button("Choose Folder…", action: chooseFolder)
                    Button("Use Desktop") { folder = "" }
                        .disabled(folder.isEmpty)
                }
                Text("Automatic exports use this folder. It also opens first when saving from the editor.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = CapturePreferences.exportFolder
        if panel.runModal() == .OK, let url = panel.url {
            folder = url.path
        }
    }
}
