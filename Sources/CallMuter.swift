import Cocoa
import ApplicationServices

// The public window list only covers the desktop you are looking at. A call is
// usually on another desktop while you reply to a message, so windows are also
// looked up by id, the same way window switchers do it.
@_silgen_name("_AXUIElementCreateWithRemoteToken") @discardableResult
private func _AXUIElementCreateWithRemoteToken(_ data: CFData) -> Unmanaged<AXUIElement>?

/// Mutes you in a call app (Slack huddle, Zoom, Teams, Meet, …) while you
/// dictate, then unmutes you after, so the people on the call don't hear the
/// dictation.
///
/// macOS can't mute a microphone for one app only, so this presses the call
/// app's own mute button through Accessibility. It only ever unmutes a call it
/// muted itself: if you were already muted, it leaves you muted.
final class CallMuter {
    static let shared = CallMuter()

    private static let enabledKey = "muteCallsWhileDictating"
    var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.enabledKey); if newValue { warmUp() } }
    }

    /// Call apps we know how to look inside, by bundle id.
    static let apps: [String: String] = [
        "com.tinyspeck.slackmacgap": "Slack",
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Teams",
        "com.microsoft.teams": "Teams",
        "com.hnc.Discord": "Discord",
        "com.apple.FaceTime": "FaceTime",
        "Cisco-Systems.Spark": "Webex",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "com.google.Chrome": "Chrome",
        "com.brave.Browser": "Brave",
        "com.microsoft.edgemac": "Edge",
        "company.thebrowser.Browser": "Arc",
        "com.apple.Safari": "Safari",
    ]
    private static let browsers: Set<String> = ["com.google.Chrome", "com.brave.Browser", "com.microsoft.edgemac",
                                                "company.thebrowser.Browser"]

    private enum MicState { case live, muted }

    private let queue = DispatchQueue(label: "com.simpledictation.callmuter", qos: .userInitiated)
    // Only touched on `queue`.
    private var mutedByUs: [(pid: pid_t, name: String)] = []
    private var cache: [pid_t: AXUIElement] = [:]
    private var prepared: Set<pid_t> = []

    func recordingStarted() {
        guard enabled else { return }
        guard AXIsProcessTrusted() else { log("skipped: Accessibility is not granted"); return }
        queue.async { [weak self] in self?.muteAll() }
    }

    func recordingStopped() {
        // Always runs, so turning the setting off mid-dictation can't strand a mute.
        queue.async { [weak self] in self?.unmuteAll() }
    }

    /// Logs what each running call app exposes, without pressing anything.
    func diagnose() {
        queue.async { [weak self] in
            guard let self else { return }
            for (app, name) in self.runningCallApps() {
                self.prepare(app)
                let found = self.walk(pid: app.processIdentifier, bundleID: app.bundleIdentifier ?? "", wanting: nil, logAll: true)
                self.log("diagnose \(name): \(found == nil ? "no mic control matched" : "matched")")
            }
        }
    }

    // MARK: Mute / unmute

    private func muteAll() {
        mutedByUs = []
        startWatching()
        for (app, name) in runningCallApps() {
            let pid = app.processIdentifier
            let bundleID = app.bundleIdentifier ?? ""
            prepare(app)
            guard let control = micControl(pid: pid, bundleID: bundleID) else {
                log("nothing to mute in \(name) (no call found)")
                continue
            }
            guard known[pid] == .live else {
                log("\(name) is already muted, leaving it alone")
                continue
            }
            if toggle(pid: pid, bundleID: bundleID, control: control) {
                known[pid] = .muted
                lastToggle[pid] = Date()
                mutedByUs.append((pid, name))
                log("muted \(name)\(Self.isOnScreen(pid) ? "" : " (on another desktop)")")
            } else {
                log("could not press mute in \(name)")
                forget(pid)
            }
        }
    }

    private func unmuteAll() {
        let targets = mutedByUs
        mutedByUs = []
        for target in targets {
            let pid = target.pid
            let bundleID = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? ""
            // Pick up anything the button showed since the last check.
            observe(pid)
            guard let control = cache[pid] else {
                log("\(target.name): the call ended while you were dictating, nothing to unmute")
                continue
            }
            if known[pid] == .live {
                log("\(target.name) was already unmuted by you")
                continue
            }
            if toggle(pid: pid, bundleID: bundleID, control: control) {
                known[pid] = .live
                lastToggle[pid] = Date()
                log("unmuted \(target.name)\(Self.isOnScreen(pid) ? "" : " (on another desktop)")")
            } else {
                log("WARNING: could not press unmute in \(target.name); you may still be muted")
            }
        }
    }

    // MARK: Flipping the mic

    /// Apps whose own mute shortcut is used instead of pressing their button.
    /// Slack's button only half works on another desktop: the first press mutes,
    /// but Slack stops redrawing there, so a second press just mutes again and
    /// never unmutes. Its shortcut (Cmd+Shift+Space) toggles correctly anywhere.
    private static let toggleShortcuts: [String: (key: CGKeyCode, flags: CGEventFlags)] = [
        "com.tinyspeck.slackmacgap": (49, [.maskCommand, .maskShift]),
    ]

    private func toggle(pid: pid_t, bundleID: String, control: AXUIElement) -> Bool {
        guard let shortcut = Self.toggleShortcuts[bundleID] else {
            return AXUIElementPerformAction(control, kAXPressAction as CFString) == .success
        }
        // Sent straight to the app, so it never lands in the window you're typing in.
        let source = CGEventSource(stateID: .hidSystemState)
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: shortcut.key, keyDown: down) else { return false }
            event.flags = shortcut.flags
            event.postToPid(pid)
            usleep(40_000)
        }
        return true
    }

    // MARK: Knowing the mic state

    /// Whether you are muted in each call, as best we know.
    ///
    /// A call window that is on another desktop, or fully covered, stops
    /// updating its button: it keeps saying "Mute microphone" after you have
    /// been muted. So the button is never read as "the state right now".
    /// Instead: our own mutes and unmutes update this record directly, and the
    /// button is believed only when its label *changes*, because a change can
    /// only come from a window that is drawing again, and it always moves to
    /// the truth. The button is watched once a second, so a mute you do
    /// yourself is picked up while the window is still visible and is still
    /// known after you move to another desktop.
    private var known: [pid_t: MicState] = [:]
    /// What each button last said, to spot a change.
    private var lastSeen: [pid_t: MicState] = [:]
    private var lastToggle: [pid_t: Date] = [:]
    private var watcher: DispatchSourceTimer?

    private func micControl(pid: pid_t, bundleID: String) -> AXUIElement? {
        observe(pid)
        if let cached = cache[pid] { return cached }
        guard let found = walk(pid: pid, bundleID: bundleID, wanting: nil, logAll: false) else { return nil }
        AXUIElementSetMessagingTimeout(found, 0.5)
        // First sight of this call. Nothing of ours has touched it yet, so even
        // a stale button still shows how you left it.
        let state = Self.label(of: found).flatMap(Self.classify)
        known[pid] = state
        lastSeen[pid] = state
        return found
    }

    private func forget(_ pid: pid_t) {
        cache[pid] = nil
        known[pid] = nil
        lastSeen[pid] = nil
        lastToggle[pid] = nil
    }

    /// Reads one call's button and updates the record if the label moved.
    private func observe(_ pid: pid_t) {
        guard let control = cache[pid] else { return }
        guard let state = Self.label(of: control).flatMap(Self.classify) else {
            forget(pid)   // the call ended
            return
        }
        guard state != lastSeen[pid] else { return }
        if known[pid] == nil {
            known[pid] = state
        } else if state != known[pid] {
            // Right after our own press the button can still be mid-change.
            if let pressed = lastToggle[pid], Date().timeIntervalSince(pressed) < 1.0 { return }
            known[pid] = state
            let name = NSRunningApplication(processIdentifier: pid)?.localizedName ?? "call"
            log("\(name): you \(state == .muted ? "muted" : "unmuted") yourself")
        }
        lastSeen[pid] = state
    }

    private func startWatching() {
        guard watcher == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1.0, leeway: .milliseconds(200))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            for pid in Array(self.cache.keys) { self.observe(pid) }
        }
        timer.resume()
        watcher = timer
    }

    /// True when the app has a normal window on the desktop being looked at.
    private static func isOnScreen(_ pid: pid_t) -> Bool {
        let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
            as? [[String: Any]] ?? []
        return list.contains {
            ($0[kCGWindowOwnerPID as String] as? pid_t) == pid && ($0[kCGWindowLayer as String] as? Int) == 0
        }
    }

    // MARK: Finding the mic control

    /// Dedicated call apps first, browsers last: a browser has far more to
    /// search, and it must not hold up muting the app you are actually on.
    private func runningCallApps() -> [(NSRunningApplication, String)] {
        let found: [(NSRunningApplication, String)] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let id = app.bundleIdentifier, let name = Self.apps[id] else { return nil }
            return (app, name)
        }
        let slow: Set<String> = Self.browsers.union(["com.apple.Safari"])
        return found.sorted { a, b in
            !slow.contains(a.0.bundleIdentifier ?? "") && slow.contains(b.0.bundleIdentifier ?? "")
        }
    }

    /// Does the one-time setup for every open call app ahead of time, so the
    /// first dictation in a call doesn't pay for it.
    func warmUp() {
        guard enabled, AXIsProcessTrusted() else { return }
        queue.async { [weak self] in
            guard let self else { return }
            for (app, _) in self.runningCallApps() { self.prepare(app) }
        }
    }

    /// Electron and Chromium apps only build their accessibility tree when asked.
    private func prepare(_ app: NSRunningApplication) {
        let pid = app.processIdentifier
        guard !prepared.contains(pid) else { return }
        prepared.insert(pid)
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, 0.5)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        if Self.browsers.contains(app.bundleIdentifier ?? "") {
            AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        usleep(400_000)   // give it a moment to build the tree the first time
    }

    private static let wantedAttributes = [kAXRoleAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
                                           kAXChildrenAttribute] as CFArray
    private static let pressableRoles: Set<String> = ["AXButton", "AXCheckBox", "AXMenuItem", "AXMenuButton",
                                                      "AXRadioButton", "AXSwitch", "AXToggle"]

    /// Breadth-first search of the app's windows for a mic control. With
    /// `wanting == nil` nothing is chosen by state; the first control is returned.
    private func walk(pid: pid_t, bundleID: String, wanting: MicState?, logAll: Bool) -> AXUIElement? {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var roots: [AXUIElement] = []
        var value: CFTypeRef?
        if AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &value) == .success,
           let windows = value as? [AXUIElement] { roots += windows }
        for window in Self.windowsOnEveryDesktop(pid: pid) where !roots.contains(where: { CFEqual($0, window) }) {
            roots.append(window)
        }
        // Zoom keeps "Mute audio" in its Meeting menu, which works from any window.
        if bundleID == "us.zoom.xos",
           AXUIElementCopyAttributeValue(app, kAXMenuBarAttribute as CFString, &value) == .success,
           let bar = value, CFGetTypeID(bar) == AXUIElementGetTypeID() {
            roots.append(bar as! AXUIElement)
        }

        let started = Date()
        var queue = roots
        var index = 0
        var result: AXUIElement?
        while index < queue.count, index < 12_000, Date().timeIntervalSince(started) < 2.5 {
            let element = queue[index]
            index += 1
            var values: CFArray?
            guard AXUIElementCopyMultipleAttributeValues(element, Self.wantedAttributes, [], &values) == .success,
                  let attrs = values as? [Any], attrs.count == 4 else { continue }
            if let children = attrs[3] as? [AXUIElement] { queue.append(contentsOf: children) }
            guard let role = attrs[0] as? String, Self.pressableRoles.contains(role) else { continue }
            for case let text as String in [attrs[2], attrs[1]] {
                let lower = text.lowercased()
                if logAll, lower.contains("mute") || lower.contains("mic") || lower.contains("huddle") {
                    log("  candidate [\(role)] \"\(text.prefix(70))\" -> \(Self.classify(text).map { "\($0)" } ?? "ignored")")
                }
                guard let state = Self.classify(text) else { continue }
                if wanting == nil || state == wanting {
                    if result == nil { result = element; cache[pid] = element }
                    if !logAll { return result }
                }
            }
        }
        if logAll { log("  walked \(index) elements in \(String(format: "%.2f", Date().timeIntervalSince(started)))s") }
        return result
    }

    /// Every window of the app, including ones on other desktops and in full screen.
    private static func windowsOnEveryDesktop(pid: pid_t) -> [AXUIElement] {
        var found: [AXUIElement] = []
        // Ids climb as an app opens windows; a Slack huddle window was seen at 1029.
        for id: UInt64 in 0..<4000 {
            var token = Data(count: 20)
            token.replaceSubrange(0..<4, with: withUnsafeBytes(of: pid) { Data($0) })
            token.replaceSubrange(4..<8, with: withUnsafeBytes(of: Int32(0)) { Data($0) })
            token.replaceSubrange(8..<12, with: withUnsafeBytes(of: Int32(0x636f636f)) { Data($0) })
            token.replaceSubrange(12..<20, with: withUnsafeBytes(of: id) { Data($0) })
            guard let element = _AXUIElementCreateWithRemoteToken(token as CFData)?.takeRetainedValue() else { continue }
            var role: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role) == .success,
               (role as? String) == "AXWindow" {
                found.append(element)
            }
        }
        return found
    }

    private static func label(of element: AXUIElement) -> String? {
        var value: CFTypeRef?
        for attr in [kAXDescriptionAttribute, kAXTitleAttribute] {
            if AXUIElementCopyAttributeValue(element, attr as CFString, &value) == .success,
               let s = value as? String, !s.isEmpty { return s }
        }
        return nil
    }

    /// Things that say "mute" but are not your microphone.
    private static let notTheMic = ["channel", "conversation", "notification", "thread", "site", "tab", "video",
                                    "camera", "speaker", "sound", "everyone", "participant", "all ", "dm",
                                    "server", "category", "user", "member", "deafen", "chat"]

    /// What a control's label says about the mic right now: a "Mute" button
    /// means you are live, an "Unmute" button means you are muted.
    private static func classify(_ raw: String) -> MicState? {
        let text = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, text.count <= 60 else { return nil }
        guard !notTheMic.contains(where: { text.contains($0) }) else { return nil }
        if text.hasPrefix("unmute") || text.contains("turn on mic") || text.contains("turn microphone on") { return .muted }
        if text.hasPrefix("mute") || text.contains("turn off mic") || text.contains("turn microphone off") { return .live }
        return nil
    }

    private func log(_ message: String) {
        NSLog("[SimpleDictation] CallMuter: %@", message)
        let line = "\(Date()): CallMuter: \(message)\n"
        let path = "/tmp/simpledictation.log"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(line.data(using: .utf8)!)
            handle.closeFile()
        }
    }
}
