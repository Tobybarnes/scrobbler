import AppKit

// All state needed to render the menu
struct AppState {
    enum Auth {
        case notAuthenticated
        case pendingApproval(token: String)
        case authenticated
    }

    var auth: Auth = .notAuthenticated
    var currentTrack: TrackState? = nil
    var isScrobblingEnabled: Bool = true
    var hasAPIError: Bool = false
    var recentArtists: [(artist: String, count: Int)] = []
}

@MainActor
class MenuController {
    /// Settings shown in the Settings submenu. Set by AppDelegate.
    weak var settings: SettingsModel?
    // Called by AppDelegate when menu items are tapped
    var onConnect: (() -> Void)?
    var onConfigureCredentials: (() -> Void)?
    var onApproved: ((String) -> Void)?      // passes the pending token
    var onPauseResume: (() -> Void)?
    var onLove: (() -> Void)?
    var onDisconnect: (() -> Void)?
    var onQuit: (() -> Void)?

    private var state = AppState()

    func buildMenu(for state: AppState) -> NSMenu {
        self.state = state
        let menu = NSMenu()
        menu.autoenablesItems = false

        switch state.auth {
        case .notAuthenticated:
            menu.addItem(withTitle: "Not connected to Last.fm", action: nil, keyEquivalent: "")
                .isEnabled = false
            menu.addItem(NSMenuItem.separator())
            menu.addItem(makeItem("Set up Last.fm credentials…", action: #selector(configureCredentialsTapped), target: self))
            menu.addItem(NSMenuItem.separator())
            menu.addItem(makeItem("Connect to Last.fm", action: #selector(connectTapped), target: self))

        case .pendingApproval(let token):
            menu.addItem(withTitle: "Waiting for approval…", action: nil, keyEquivalent: "")
                .isEnabled = false
            menu.addItem(makeItem("I've approved it", action: #selector(approvedTapped(_:)), target: self)
                .also { $0.representedObject = token })

        case .authenticated:
            buildAuthenticatedMenu(menu)
        }

        menu.addItem(NSMenuItem.separator())
        let settingsItem = NSMenuItem(title: "Settings", action: nil, keyEquivalent: "")
        settingsItem.submenu = buildSettingsMenu()
        menu.addItem(settingsItem)
        menu.addItem(makeItem("Quit", action: #selector(quitTapped), target: self))
        return menu
    }

    private func buildAuthenticatedMenu(_ menu: NSMenu) {
        // Error banner
        if state.hasAPIError {
            let errItem = NSMenuItem(title: "⚠ Last.fm unreachable", action: nil, keyEquivalent: "")
            errItem.isEnabled = false
            menu.addItem(errItem)
            menu.addItem(NSMenuItem.separator())
        }

        // Now Playing section
        let nowPlayingHeader = NSMenuItem(title: "NOW PLAYING", action: nil, keyEquivalent: "")
        nowPlayingHeader.isEnabled = false
        nowPlayingHeader.attributedTitle = sectionHeader("NOW PLAYING")
        menu.addItem(nowPlayingHeader)

        if let track = state.currentTrack, track.playerState == .playing {
            let artistItem = NSMenuItem(title: track.artist, action: nil, keyEquivalent: "")
            artistItem.attributedTitle = menuText(artistItem.title, bold: true)
            menu.addItem(artistItem)

            let dot = state.isScrobblingEnabled ? "● " : ""
            let trackItem = NSMenuItem(title: "\(dot)\(track.track)", action: nil, keyEquivalent: "")
            trackItem.attributedTitle = menuText(trackItem.title, bold: true)
            menu.addItem(trackItem)
        } else {
            let nothingItem = NSMenuItem(title: "Not playing", action: nil, keyEquivalent: "")
            nothingItem.isEnabled = false
            menu.addItem(nothingItem)
        }

        // Recent Scrobbles section (hidden if empty)
        if !state.recentArtists.isEmpty {
            menu.addItem(NSMenuItem.separator())
            let recentHeader = NSMenuItem(title: "RECENT SCROBBLES", action: nil, keyEquivalent: "")
            recentHeader.isEnabled = false
            recentHeader.attributedTitle = sectionHeader("RECENT SCROBBLES")
            menu.addItem(recentHeader)

            for entry in state.recentArtists.prefix(5) {
                let item = NSMenuItem(title: "\(entry.artist)  ×\(entry.count)", action: nil, keyEquivalent: "")
                item.isEnabled = false
                menu.addItem(item)
            }
        }

        menu.addItem(NSMenuItem.separator())

        // Actions
        let loveItem = makeItem("♡ Love this track", action: #selector(loveTapped), target: self)
        loveItem.isEnabled = state.currentTrack?.playerState == .playing
        menu.addItem(loveItem)

        let pauseTitle = state.isScrobblingEnabled ? "⏸ Pause scrobbling" : "▶ Resume scrobbling"
        menu.addItem(makeItem(pauseTitle, action: #selector(pauseResumeTapped), target: self))

        menu.addItem(NSMenuItem.separator())
        menu.addItem(makeItem("Change Last.fm credentials…", action: #selector(configureCredentialsTapped), target: self))
        menu.addItem(makeItem("Disconnect from Last.fm", action: #selector(disconnectTapped), target: self))
    }

    // MARK: - Settings submenu

    private func buildSettingsMenu() -> NSMenu {
        let sub = NSMenu()
        sub.autoenablesItems = false
        guard let s = settings else { return sub }

        // Account
        let status: String
        switch s.account {
        case .notConnected: status = "Last.fm: not connected"
        case .waitingForApproval: status = "Last.fm: waiting for approval"
        case .connected: status = "Last.fm: connected"
        }
        sub.addItem(disabled(status))
        switch state.auth {
        case .notAuthenticated:
            let login = makeItem("Log in to Last.fm", action: #selector(connectTapped), target: self)
            login.isEnabled = s.maskedAPIKey != nil
            sub.addItem(login)
        case .pendingApproval(let token):
            sub.addItem(makeItem("I've approved it", action: #selector(approvedTapped(_:)), target: self)
                .also { $0.representedObject = token })
            sub.addItem(makeItem("Cancel", action: #selector(disconnectTapped), target: self))
        case .authenticated:
            sub.addItem(makeItem("Log out", action: #selector(disconnectTapped), target: self))
        }

        // Credentials
        sub.addItem(NSMenuItem.separator())
        sub.addItem(disabled("API key: \(s.maskedAPIKey ?? "not set")"))
        sub.addItem(makeItem(s.maskedAPIKey == nil ? "Add credentials…" : "Change credentials…",
                             action: #selector(configureCredentialsTapped), target: self))
        sub.addItem(makeItem("Get an API key from Last.fm", action: #selector(getAPIKeyTapped), target: self))

        // Scrobbling
        sub.addItem(NSMenuItem.separator())
        sub.addItem(makeItem("Scrobbling", action: #selector(pauseResumeTapped), target: self)
            .also { $0.state = state.isScrobblingEnabled ? .on : .off })
        sub.addItem(makeItem("Open at login", action: #selector(launchAtLoginTapped), target: self)
            .also { $0.state = s.launchAtLogin ? .on : .off })

        // Updates
        sub.addItem(NSMenuItem.separator())
        let check = makeItem(s.isCheckingForUpdates ? "Checking…" : "Check for Updates…",
                             action: #selector(checkForUpdatesTapped), target: self)
        check.isEnabled = !s.isCheckingForUpdates
        sub.addItem(check)
        sub.addItem(makeItem("Check automatically", action: #selector(autoCheckTapped), target: self)
            .also { $0.state = s.checkForUpdatesAutomatically ? .on : .off })
        if let last = s.lastUpdateCheck {
            let f = RelativeDateTimeFormatter()
            sub.addItem(disabled("Last checked \(f.localizedString(for: last, relativeTo: Date()))"))
        }

        // About
        sub.addItem(NSMenuItem.separator())
        sub.addItem(disabled("Version \(s.version) (\(s.build))"))
        sub.addItem(makeItem("Scrobbler on GitHub", action: #selector(githubTapped), target: self))
        return sub
    }

    private func disabled(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    // MARK: - Actions

    @objc private func checkForUpdatesTapped() { settings?.onCheckForUpdates?() }
    @objc private func autoCheckTapped() { settings?.checkForUpdatesAutomatically.toggle() }
    @objc private func launchAtLoginTapped() {
        guard let s = settings else { return }
        s.setLaunchAtLogin(!s.launchAtLogin)
    }
    @objc private func getAPIKeyTapped() {
        NSWorkspace.shared.open(URL(string: "https://www.last.fm/api/account/create")!)
    }
    @objc private func githubTapped() {
        NSWorkspace.shared.open(URL(string: "https://github.com/Tobybarnes/scrobbler")!)
    }

    @objc private func connectTapped()           { onConnect?() }
    @objc private func configureCredentialsTapped() { onConfigureCredentials?() }
    @objc private func approvedTapped(_ sender: NSMenuItem) {
        onApproved?(sender.representedObject as? String ?? "")
    }
    @objc private func pauseResumeTapped()       { onPauseResume?() }
    @objc private func loveTapped()              { onLove?() }
    @objc private func disconnectTapped()        { onDisconnect?() }
    @objc private func quitTapped()              { onQuit?() }

    // MARK: - Helpers

    private func makeItem(_ title: String, action: Selector, target: AnyObject) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = target
        return item
    }

    private func sectionHeader(_ text: String) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .font: NSFont.systemFont(ofSize: 10, weight: .semibold),
            .foregroundColor: NSColor.secondaryLabelColor
        ])
    }

    private func menuText(_ text: String, bold: Bool = false) -> NSAttributedString {
        NSAttributedString(string: text, attributes: [
            .foregroundColor: NSColor.labelColor,
            .font: bold ? NSFont.boldSystemFont(ofSize: NSFont.systemFontSize) : NSFont.systemFont(ofSize: NSFont.systemFontSize)
        ])
    }
}

private extension NSMenuItem {
    func also(_ configure: (NSMenuItem) -> Void) -> NSMenuItem {
        configure(self)
        return self
    }
}
