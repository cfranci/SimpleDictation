import Cocoa
import Speech
import Combine
import QuartzCore

// MARK: - Media Controller

/// Pauses media (or mutes the whole system) while dictation is active and
/// restores it when dictation ends. Driven from the recording-state hook so it
/// fires no matter how recording was started — hotkey, menu-bar/floating mic
/// click, or an external trigger.
final class MediaController {
    static let shared = MediaController()

    enum Method: String {
        case pauseApps   // pause running media players (Music, Spotify, …)
        case muteSystem  // mute all system audio output
    }

    /// Players offered in the menu by default. Only apps that expose the
    /// standard `player state` / `play` / `pause` AppleScript verbs can be
    /// paused precisely; anything else is best handled by "Mute All Sound".
    static let commonApps = ["Music", "Spotify", "TV", "Podcasts"]
    static let defaultApps = ["Music", "Spotify", "TV", "Podcasts"]

    private let enabledKey = "pauseMediaEnabled"
    private let methodKey  = "pauseMediaMethod"
    private let appsKey    = "pauseMediaApps"

    /// Serial queue so AppleScript runs off the main thread and never blocks
    /// the moment recording starts/stops.
    private let queue = DispatchQueue(label: "com.simpledictation.mediacontroller")

    // Restore state (only touched on `queue`).
    private var pausedApps: [String] = []
    private var restoreUnmute = false

    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    var method: Method {
        get { Method(rawValue: UserDefaults.standard.string(forKey: methodKey) ?? "") ?? .pauseApps }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: methodKey) }
    }

    var apps: [String] {
        get { UserDefaults.standard.array(forKey: appsKey) as? [String] ?? MediaController.defaultApps }
        set { UserDefaults.standard.set(newValue, forKey: appsKey) }
    }

    func recordingStarted() {
        guard enabled else { return }
        let method = self.method
        let apps = self.apps
        queue.async { [weak self] in
            switch method {
            case .pauseApps:  self?.pauseApps(apps)
            case .muteSystem: self?.muteSystem()
            }
        }
    }

    func recordingStopped() {
        // Always run on stop so a half-open state can't leave media paused /
        // the system muted, even if the setting was toggled mid-session.
        let method = self.method
        queue.async { [weak self] in
            switch method {
            case .pauseApps:  self?.resumeApps()
            case .muteSystem: self?.unmuteSystem()
            }
        }
    }

    // MARK: Pause / resume media players

    private func pauseApps(_ apps: [String]) {
        pausedApps = []
        // Only talk to players that are open right now. AppleScript resolves an
        // app by name before it runs, so naming one that isn't installed (Spotify
        // on a Mac without it) makes macOS pop up "Where is Spotify?".
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName })
        for app in apps where running.contains(app) {
            let script = """
            if application "\(app)" is running then
              tell application "\(app)"
                try
                  if player state is playing then
                    pause
                    return "paused"
                  end if
                end try
              end tell
            end if
            return "no"
            """
            if runScript(script) == "paused" {
                pausedApps.append(app)
            }
        }
    }

    private func resumeApps() {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.localizedName })
        for app in pausedApps where running.contains(app) {
            _ = runScript("""
            if application "\(app)" is running then
              tell application "\(app)" to play
            end if
            """)
        }
        pausedApps = []
    }

    // MARK: Mute / unmute the whole system

    private func muteSystem() {
        // Don't unmute later if the user was already muted before dictating.
        let wasMuted = runScript("""
        if output muted of (get volume settings) then
          return "true"
        else
          return "false"
        end if
        """) == "true"
        restoreUnmute = !wasMuted
        if restoreUnmute {
            _ = runScript("set volume output muted true")
        }
    }

    private func unmuteSystem() {
        if restoreUnmute {
            _ = runScript("set volume output muted false")
        }
        restoreUnmute = false
    }

    // MARK: AppleScript helper

    @discardableResult
    private func runScript(_ source: String) -> String? {
        guard let script = NSAppleScript(source: source) else { return nil }
        var err: NSDictionary?
        let result = script.executeAndReturnError(&err)
        if let err = err {
            NSLog("[SimpleDictation] MediaController AppleScript error: %@", err)
            return nil
        }
        return result.stringValue
    }
}
