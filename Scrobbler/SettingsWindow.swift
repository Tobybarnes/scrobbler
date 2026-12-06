import AppKit
import SwiftUI
import ServiceManagement

/// Observable state the Settings window renders. AppDelegate keeps it in sync
/// with AppState and supplies the actions.
@MainActor
final class SettingsModel: ObservableObject {
    enum AccountStatus { case notConnected, waitingForApproval, connected }

    @Published var account: AccountStatus = .notConnected
    @Published var maskedAPIKey: String? = nil
    @Published var isScrobblingEnabled = true
    @Published var isCheckingForUpdates = false
    @Published var lastUpdateCheck: Date? = UserDefaults.standard.object(forKey: SettingsModel.lastCheckKey) as? Date
    @Published var checkForUpdatesAutomatically: Bool = UserDefaults.standard.object(forKey: SettingsModel.autoCheckKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(checkForUpdatesAutomatically, forKey: Self.autoCheckKey) }
    }
    @Published var launchAtLogin: Bool = SMAppService.mainApp.status == .enabled

    static let autoCheckKey = "settings.checkForUpdatesAutomatically"
    static let lastCheckKey = "settings.lastUpdateCheck"

    var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }
    var build: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
    }

    var onConnect: (() -> Void)?
    var onApproved: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onChangeCredentials: (() -> Void)?
    var onToggleScrobbling: (() -> Void)?
    var onCheckForUpdates: (() -> Void)?

    func recordUpdateCheck() {
        lastUpdateCheck = Date()
        UserDefaults.standard.set(lastUpdateCheck, forKey: Self.lastCheckKey)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSSound.beep()
        }
        launchAtLogin = SMAppService.mainApp.status == .enabled
    }

    static func mask(_ key: String?) -> String? {
        guard let key, !key.isEmpty else { return nil }
        return "••••••••" + String(key.suffix(4))
    }
}

struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        Form {
            Section("Last.fm account") {
                LabeledContent("Status") { Text(statusText).foregroundStyle(.secondary) }
                HStack {
                    switch model.account {
                    case .notConnected:
                        Button("Log in to Last.fm") { model.onConnect?() }
                            .disabled(model.maskedAPIKey == nil)
                    case .waitingForApproval:
                        Button("I've approved it") { model.onApproved?() }
                        Button("Cancel") { model.onDisconnect?() }
                    case .connected:
                        Button("Log out") { model.onDisconnect?() }
                    }
                }
            }

            Section("Credentials") {
                LabeledContent("API key") {
                    Text(model.maskedAPIKey ?? "Not set").foregroundStyle(.secondary).monospacedDigit()
                }
                Button(model.maskedAPIKey == nil ? "Add credentials…" : "Change credentials…") {
                    model.onChangeCredentials?()
                }
                Link("Get an API key from Last.fm", destination: URL(string: "https://www.last.fm/api/account/create")!)
                    .font(.callout)
            }

            Section("Scrobbling") {
                Toggle("Scrobble tracks from Apple Music", isOn: Binding(
                    get: { model.isScrobblingEnabled },
                    set: { _ in model.onToggleScrobbling?() }
                ))
                .disabled(model.account != .connected)
                Toggle("Open Scrobbler at login", isOn: Binding(
                    get: { model.launchAtLogin },
                    set: { model.setLaunchAtLogin($0) }
                ))
            }

            Section("Updates") {
                LabeledContent("Version") {
                    Text(model.build.isEmpty || model.build == model.version ? model.version : "\(model.version) (\(model.build))")
                        .foregroundStyle(.secondary)
                }
                Toggle("Check for updates automatically", isOn: $model.checkForUpdatesAutomatically)
                HStack {
                    Button(model.isCheckingForUpdates ? "Checking…" : "Check for updates") { model.onCheckForUpdates?() }
                        .disabled(model.isCheckingForUpdates)
                    Spacer()
                    if let last = model.lastUpdateCheck {
                        Text("Last checked \(last.formatted(.relative(presentation: .named)))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }

            Section {
                Link("Scrobbler on GitHub", destination: URL(string: "https://github.com/Tobybarnes/scrobbler")!)
            }
        }
        .formStyle(.grouped)
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var statusText: String {
        switch model.account {
        case .notConnected: return model.maskedAPIKey == nil ? "Add credentials to log in" : "Not logged in"
        case .waitingForApproval: return "Waiting for approval on Last.fm"
        case .connected: return "Logged in"
        }
    }
}

@MainActor
final class SettingsWindowController {
    private var window: NSWindow?
    let model: SettingsModel

    init(model: SettingsModel) { self.model = model }

    func show() {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: SettingsView(model: model)))
            w.title = "Scrobbler Settings"
            w.styleMask = [.titled, .closable]
            w.isReleasedWhenClosed = false
            w.center()
            window = w
        }
        model.launchAtLogin = SMAppService.mainApp.status == .enabled
        NSApplication.shared.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
