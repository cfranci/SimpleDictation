import Cocoa
import Speech
import Combine
import QuartzCore

class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarController: StatusBarController?
    var speechManager: SpeechManager?
    var floatingWindow: FloatingMicWindow?
    var clipboardCycler: ClipboardCycler?
    var eventMonitor: Any?
    var localMonitor: Any?
    var triggerWatcher: TriggerWatcher?
    var lastKeyRelease: Date = Date.distantPast
    private var cancellables = Set<AnyCancellable>()

    // Hands-free ("toggle") trigger-mode state. Taps are counted within a short
    // window and resolved once the sequence settles:
    //   idle:      double tap -> start listening
    //   listening: single tap -> stop and type; double tap -> stop, type, then Return
    // Edge-detected so duplicate global+local monitor events don't double-count.
    private var hotkeyWasActive = false
    private var togglePressTime: Date = .distantPast
    private var tapCount = 0
    private var tapTimer: Timer?
    private let tapMaxHold: TimeInterval = 0.6    // a press longer than this isn't a "tap"
    private let multiTapWindow: TimeInterval = 0.5
    private var lastTapAt: Date = .distantPast    // debounce duplicate edges from the two monitors
    // A trigger key held while another key or the mouse is used is a shortcut
    // (Cmd+C, Cmd+Tab, Option-click), not a tap.
    private var otherInputDuringPress = false
    private var otherInputMonitor: Any?
    private var otherInputLocalMonitor: Any?
    private var lastHoldHintAt: Date = .distantPast
    // The two trigger sources: the modifier keycaps and the user's custom key.
    private var modifierActive = false
    private var customKeyActive = false

    // Hold-mode Return: two SHORT taps in a row. A real dictation (a long hold)
    // never counts, so starting a new dictation right after one can't fire Return.
    private var holdPressTime: Date = .distantPast
    private var lastShortTapRelease: Date = .distantPast
    private let shortTapMax: TimeInterval = 0.3

    /// "hold" (default: hold key to talk, release to stop), "both" (hold, or
    /// double-tap to go hands-free) or "toggle"
    /// (double-tap to start hands-free, single tap to stop, double-tap to stop and press Return).
    var triggerMode: String {
        get { UserDefaults.standard.string(forKey: "triggerMode") ?? "hold" }
        set { UserDefaults.standard.set(newValue, forKey: "triggerMode") }
    }
    
    /// Set of enabled modifier keys. Any one triggers recording.
    /// Stored in UserDefaults as an array of strings.
    static let allModifierKeys = ["fn", "control", "option", "command"]
    static let defaultEnabledModifiers: Set<String> = ["fn", "option"]

    var enabledModifiers: Set<String> {
        get {
            if let saved = UserDefaults.standard.array(forKey: "enabledModifiers") as? [String] {
                return Set(saved)
            }
            return AppDelegate.defaultEnabledModifiers
        }
        set {
            UserDefaults.standard.set(Array(newValue), forKey: "enabledModifiers")
        }
    }
    var currentEngine: String {
        get { UserDefaults.standard.string(forKey: "dictationEngine") ?? "whistle" }
        set { UserDefaults.standard.set(newValue, forKey: "dictationEngine") }
    }
    
    func applicationDidFinishLaunching(_ notification: Notification) {
        // First, before any preference is written: the licence check for
        // returning 1.x users reads which preferences already exist.
        _ = LicenseManager.shared
        // The old log was world-readable in /tmp and held dictated text.
        Log.removeLegacyLog()
        speechManager = SpeechManager()
        if let savedLocale = UserDefaults.standard.string(forKey: "dictationLocale") {
            speechManager?.setLocale(savedLocale)
        }
        speechManager?.onTextRecognized = { [weak self] (text: String) in
            self?.speechManager?.pasteText(text)
            // Solidify the caption: this text is finalized by the engine.
            CaptionOverlayController.shared.update(text, final: true)
        }

        // Boot into an engine that's actually ready: last model if it's downloaded,
        // else another downloaded model, else Apple Speech — so it never stalls
        // trying to fetch a model that isn't on disk.
        if let ready = speechManager?.readyEngine(preferred: currentEngine), ready != currentEngine {
            NSLog("[SimpleDictation] Startup engine adjusted: %@ -> %@", currentEngine, ready)
            currentEngine = ready
        }
        if currentEngine != "apple", !LicenseManager.shared.isUsable {
            NSLog("[SimpleDictation] Trial ended without a license: using Apple Speech")
            currentEngine = "apple"
        }
        speechManager?.engineMode = currentEngine

        // Model download/loading notifications (macOS 14+ only)
        if #available(macOS 14, *) {
            speechManager?.whisperManager.onModelLoading = { [weak self] (isLoading, model, success) in
                guard let self = self else { return }
                if isLoading {
                    // Already on disk → we're just loading it into memory (~seconds),
                    // not downloading. Only say "Downloading" on a genuine first fetch.
                    let verb = self.speechManager?.whisperManager.isModelLocal(model) == true ? "Loading" : "Downloading"
                    self.showModelNotification("\(verb) \(model.displayName)...")
                    self.statusBarController?.startDownloadFlash(forEngine: model.rawValue)
                    self.floatingWindow?.updateDownloading(true)
                } else {
                    self.statusBarController?.stopDownloadFlash()
                    self.floatingWindow?.updateDownloading(false)
                    if success {
                        self.showModelNotification("✓ \(model.displayName) ready", autoDismiss: true)
                    } else {
                        self.showModelNotification("✗ \(model.displayName) failed", autoDismiss: true)
                    }
                }
            }
        }

        speechManager?.onFallbackToApple = { [weak self] modelName in
            self?.showModelNotification("Using Apple Speech while \(modelName) downloads...")
        }

        speechManager?.onRecordingStateChanged = { [weak self] recording in
            self?.statusBarController?.isRecording = recording
            self?.floatingWindow?.updateAppearance(recording: recording)
            // Pause media / mute sound while dictating, restore when done.
            if recording {
                MediaController.shared.recordingStarted()
                CallMuter.shared.recordingStarted()
                CaptionOverlayController.shared.begin()
            } else {
                MediaController.shared.recordingStopped()
                CallMuter.shared.recordingStopped()
                CaptionOverlayController.shared.end()
            }
        }

        // Live caption overlay: mirror recognized text as it's spoken. For the
        // Apple engine this streams word-by-word; for Whisper/Moonshine it also
        // fires with the final transcript once it lands.
        speechManager?.$recognizedText
            .receive(on: DispatchQueue.main)
            .sink { text in
                CaptionOverlayController.shared.update(text)
            }
            .store(in: &cancellables)

        // Live captions for Whisper/Moonshine come from the parallel Apple
        // recognizer (those engines only produce their own text on stop).
        speechManager?.onCaptionText = { text, isFinal in
            CaptionOverlayController.shared.update(text, final: isFinal)
        }

        speechManager?.onProcessingStateChanged = { [weak self] processing in
            self?.floatingWindow?.updateProcessing(processing)
        }

        statusBarController = StatusBarController(speechManager: speechManager!)
        statusBarController?.onOpenSettings = { SettingsWindowController.shared.show() }
        statusBarController?.onOpenOnboarding = { OnboardingWindowController.shared.show() }
        statusBarController?.onModifiersChanged = { [weak self] (modifiers: Set<String>) in
            self?.enabledModifiers = modifiers
        }
        statusBarController?.onEngineChanged = { [weak self] (requested: String) in
            // License gate: once the trial has ended, only Apple Speech is free.
            var engine = requested
            if engine != "apple", !LicenseManager.shared.isUsable {
                engine = "apple"
                self?.statusBarController?.currentEngine = engine
                DictationSettingsStore.shared.setEngineSilently(engine)
                SettingsWindowController.shared.show(page: .license)
            }
            self?.currentEngine = engine
            self?.speechManager?.engineMode = engine
            self?.floatingWindow?.updateEngineLabel(engine)
            if engine.hasPrefix("moonshine-") {
                self?.speechManager?.preloadMoonshineModel()
            } else if engine != "apple" {
                self?.speechManager?.preloadWhisperModel()
            }
        }
        statusBarController?.onEnabledChanged = { [weak self] (enabled: Bool) in
            if !enabled {
                self?.speechManager?.stopRecording()
                self?.statusBarController?.isRecording = false
            }
        }
        statusBarController?.onStartRecording = { [weak self] in
            guard let self = self, let sm = self.speechManager, let sbc = self.statusBarController else { return }
            guard sbc.isEnabled else { return }
            NSLog("[SimpleDictation] Mouse: starting recording")
            sm.startRecording()
            sbc.isRecording = sm.isRecording
        }
        statusBarController?.onStopRecording = { [weak self] in
            guard let self = self, let sm = self.speechManager, let sbc = self.statusBarController else { return }
            self.statusBarController?.debugLog("onStopRecording: text='\(Log.redacted(sm.recognizedText))'")
            self.lastKeyRelease = Date()
            // Just stop recording — let the recognition callback handle paste
            // via onTextRecognized, same code path as the working hotkey flow
            sm.stopRecording()
            sbc.isRecording = false
        }
        statusBarController?.onEnterPressed = { [weak self] in
            NSLog("[SimpleDictation] Mouse: pressing Enter")
            self?.speechManager?.pressEnter()
        }
        statusBarController?.onIncrementalChanged = { (enabled: Bool) in
            UserDefaults.standard.set(enabled, forKey: "incrementalMode")
        }
        speechManager?.incrementalMode = UserDefaults.standard.bool(forKey: "incrementalMode")
        statusBarController?.enabledModifiers = enabledModifiers
        statusBarController?.currentEngine = currentEngine
        statusBarController?.onSizeChanged = { [weak self] size in
            self?.floatingWindow?.updateSize(size)
        }

        // Floating mic window — always visible fallback for menu bar
        let savedIconSize = CGFloat(UserDefaults.standard.object(forKey: "floatingMicSize") as? Int ?? 40)
        floatingWindow = FloatingMicWindow(
            speechManager: speechManager!,
            circleSize: savedIconSize,
            onToggleRecording: { [weak self] in
                guard let self = self, let sm = self.speechManager else { return }
                if sm.isRecording {
                    self.lastKeyRelease = Date()
                    sm.stopRecording()
                    self.statusBarController?.isRecording = false
                    self.floatingWindow?.updateAppearance(recording: false)
                } else {
                    sm.startRecording()
                    self.statusBarController?.isRecording = sm.isRecording
                    self.floatingWindow?.updateAppearance(recording: sm.isRecording)
                }
            },
            onEnterPressed: { [weak self] in
                self?.speechManager?.pressEnter()
            },
            onRightClick: { [weak self] view in
                guard let self = self, let menu = self.statusBarController?.menu else { return }
                guard let window = view.window, let screen = window.screen ?? NSScreen.main else {
                    menu.popUp(positioning: nil, at: NSPoint(x: 0, y: view.bounds.height + 5), in: view)
                    return
                }

                let menuSize = menu.size
                let viewFrameInScreen = window.convertToScreen(view.convert(view.bounds, to: nil))
                let sf = screen.visibleFrame

                // Decide whether to open upward or downward
                let spaceAbove = sf.maxY - viewFrameInScreen.maxY
                let spaceBelow = viewFrameInScreen.minY - sf.minY
                let openUpward = spaceBelow > spaceAbove || spaceAbove < menuSize.height

                // Horizontal: prefer left-aligned, shift left if it overflows
                var x = viewFrameInScreen.minX
                if x + menuSize.width > sf.maxX {
                    x = viewFrameInScreen.maxX - menuSize.width
                }
                x = max(x, sf.minX)

                // popUp(positioning:) places the chosen menu item at the given point.
                // positioning: nil = top of menu at the point (opens downward).
                // positioning: lastItem = bottom of menu at the point (opens upward).
                let positionItem: NSMenuItem?
                let y: CGFloat
                if openUpward {
                    // Anchor the last menu item at the top of the view
                    positionItem = menu.items.last
                    y = viewFrameInScreen.maxY + 5
                } else {
                    // Anchor the top of the menu at the top of the view
                    positionItem = nil
                    y = viewFrameInScreen.maxY + 5
                }

                let windowPoint = window.convertFromScreen(NSRect(origin: NSPoint(x: x, y: y), size: .zero)).origin
                let viewPoint = view.convert(windowPoint, from: nil)
                menu.popUp(positioning: positionItem, at: viewPoint, in: view)
            }
        )

        speechManager?.checkAuthorization()
        if currentEngine.hasPrefix("moonshine-") {
            speechManager?.preloadMoonshineModel()
        } else if currentEngine != "apple" {
            speechManager?.preloadWhisperModel()
        }

        let trusted = AXIsProcessTrusted()
        NSLog("[SimpleDictation] Accessibility trusted: %d", trusted)
        if !trusted {
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary
            AXIsProcessTrustedWithOptions(options)
        }

        setupGlobalHotkeyMonitor()
        setupLocalHotkeyMonitor()
        setupOtherInputMonitor()
        CustomTriggerKey.shared.onChange = { [weak self] down in
            self?.customKeyActive = down
            self?.triggerStateChanged()
        }
        CustomTriggerKey.shared.restart()
        CallMuter.shared.warmUp()
        // A call app opened later needs the same one-time setup.
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didLaunchApplicationNotification,
                                                          object: nil, queue: .main) { _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { CallMuter.shared.warmUp() }
        }
        setupClipboardCycler()
        setupExternalTrigger()

        // Set dock icon from bundled .icns
        if let iconPath = Bundle.main.path(forResource: "AppIcon", ofType: "icns"),
           let icon = NSImage(contentsOfFile: iconPath) {
            NSApp.applicationIconImage = icon
        }

        NSApp.setActivationPolicy(.accessory)

        // Wire the SwiftUI settings store to the live controllers, then run the
        // first-launch onboarding (permissions + preferences) if it hasn't happened.
        if let sm = speechManager, let sbc = statusBarController {
            DictationSettingsStore.shared.configure(speechManager: sm, statusBar: sbc)
        }
        OnboardingWindowController.shared.showIfFirstRun()
    }
    
    func setupGlobalHotkeyMonitor() {
        eventMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleHotkeyEvent(event)
        }
    }
    
    func setupLocalHotkeyMonitor() {
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.handleHotkeyEvent(event)
            return event
        }
    }
    
    /// Any key press or mouse click while a trigger key is down means the key is
    /// being used as a modifier, so that press must not count as a tap.
    func setupOtherInputMonitor() {
        let mask: NSEvent.EventTypeMask = [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        otherInputMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] _ in
            self?.noteOtherInput()
        }
        otherInputLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            self?.noteOtherInput()
            return event
        }
    }

    private func noteOtherInput() {
        if hotkeyWasActive { otherInputDuringPress = true }
    }

    func handleHotkeyEvent(_ event: NSEvent) {
        let flags = event.modifierFlags
        let modifiers = enabledModifiers

        // Check if ANY enabled modifier is currently held
        var active = false
        if modifiers.contains("fn") && flags.contains(.function) { active = true }
        if modifiers.contains("control") && flags.contains(.control) { active = true }
        if modifiers.contains("option") && flags.contains(.option) { active = true }
        if modifiers.contains("command") && flags.contains(.command) { active = true }
        modifierActive = active
        triggerStateChanged()
    }

    /// One place that reacts to the trigger going down or up, whichever source
    /// (modifier keycaps or the custom key) it came from.
    func triggerStateChanged() {
        guard let speechManager = speechManager, let statusBarController = statusBarController else { return }
        guard statusBarController.isEnabled else { return }

        let modifiers = enabledModifiers
        let isHotkeyActive = modifierActive || customKeyActive

        // Hands-free mode: count taps (see the tap table above).
        if triggerMode == "toggle" {
            handleToggleTrigger(isActive: isHotkeyActive)
            return
        }
        // Both: hold to talk, or double-tap to stay listening hands-free.
        if triggerMode == "both" {
            handleBothTrigger(isActive: isHotkeyActive)
            return
        }

        // Hold-to-talk mode (default).
        NSLog("[SimpleDictation] isHotkeyActive=%d isRecording=%d modifiers=%@", isHotkeyActive, speechManager.isRecording, modifiers.joined(separator: ","))
        if isHotkeyActive != speechManager.isRecording {
            if isHotkeyActive {
                holdPressTime = Date()
                NSLog("[SimpleDictation] Starting recording...")
                speechManager.startRecording()
                statusBarController.isRecording = speechManager.isRecording
                floatingWindow?.updateAppearance(recording: speechManager.isRecording)
                NSLog("[SimpleDictation] After startRecording, isRecording=%d", speechManager.isRecording)
            } else {
                NSLog("[SimpleDictation] Stopping recording...")
                let now = Date()
                let wasShortTap = now.timeIntervalSince(holdPressTime) < shortTapMax
                lastKeyRelease = now
                speechManager.stopRecording()
                statusBarController.isRecording = false
                floatingWindow?.updateAppearance(recording: false)
                if !wasShortTap {
                    // A real dictation: it must never inherit a pending Return.
                    lastShortTapRelease = .distantPast
                    speechManager.cancelPendingEnter()
                } else if now.timeIntervalSince(lastShortTapRelease) < multiTapWindow {
                    lastShortTapRelease = .distantPast
                    NSLog("[SimpleDictation] Hold mode: double tap -> Return")
                    speechManager.sendReturn()
                } else {
                    lastShortTapRelease = now
                }
            }
        }
    }

    /// Hands-free trigger: detect clean taps (quick press+release) via edges and
    /// accumulate them; once the sequence settles (`multiTapWindow`), resolve by
    /// count. Long holds are ignored so the key still works as a normal modifier.
    private func handleToggleTrigger(isActive: Bool) {
        let now = Date()
        if isActive && !hotkeyWasActive {
            hotkeyWasActive = true
            otherInputDuringPress = false
            togglePressTime = now
            return
        }
        guard !isActive && hotkeyWasActive else { return }   // only act on release edge
        hotkeyWasActive = false
        // The key was a modifier for a shortcut or a click: not a tap.
        guard !otherInputDuringPress else { return }
        let held = now.timeIntervalSince(togglePressTime)
        guard held < tapMaxHold else {
            // A hold, not a tap. Someone holding out of habit would otherwise see
            // nothing happen, so say what hands-free expects (at most every 15 s).
            if speechManager?.isRecording == false, held < 6, now.timeIntervalSince(lastHoldHintAt) > 15 {
                lastHoldHintAt = now
                showModelNotification("Hands-free: double-tap to start", autoDismiss: true)
            }
            return
        }
        // Debounce a duplicate release edge from the other monitor — a real tap
        // can't physically repeat this fast, so this can only be a dupe.
        guard now.timeIntervalSince(lastTapAt) > 0.06 else { return }
        lastTapAt = now

        tapCount += 1
        tapTimer?.invalidate()
        tapTimer = Timer.scheduledTimer(withTimeInterval: multiTapWindow, repeats: false) { [weak self] _ in
            self?.resolveTaps()
        }
    }

    /// "Both" mode. A press starts recording straight away, exactly like hold
    /// mode, so no first word is lost. What the press turns out to be decides
    /// the rest:
    ///   held          -> a normal hold dictation, typed on release
    ///   two quick taps -> hands-free listening (tap to stop, double-tap for Return)
    private var handsFreeActive = false
    private var holdCandidate = false

    private func handleBothTrigger(isActive: Bool) {
        guard let sm = speechManager, let sbc = statusBarController else { return }
        let now = Date()
        if handsFreeActive && !sm.isRecording { handsFreeActive = false }   // stopped some other way

        if isActive && !hotkeyWasActive {
            hotkeyWasActive = true
            otherInputDuringPress = false
            togglePressTime = now
            if !handsFreeActive && !sm.isRecording {
                holdCandidate = true
                sm.cancelPendingEnter()
                sm.startRecording()
                sbc.isRecording = sm.isRecording
                floatingWindow?.updateAppearance(recording: sm.isRecording)
            }
            return
        }
        guard !isActive && hotkeyWasActive else { return }
        hotkeyWasActive = false
        let held = now.timeIntervalSince(togglePressTime)

        if holdCandidate {
            holdCandidate = false
            lastKeyRelease = now
            // A quick tap records too little to type anything, so stopping is safe.
            sm.stopRecording()
            sbc.isRecording = false
            floatingWindow?.updateAppearance(recording: false)
            guard held < shortTapMax else { tapCount = 0; return }      // a real hold dictation
            guard !otherInputDuringPress else { return }               // a shortcut, not a tap
            guard now.timeIntervalSince(lastTapAt) > 0.06 else { return }
            lastTapAt = now
            tapCount += 1
            tapTimer?.invalidate()
            if tapCount >= 2 {
                // Second quick tap: go hands-free now, no need to wait.
                tapCount = 0
                NSLog("[SimpleDictation] Both: double tap -> hands-free start")
                handsFreeActive = true
                sm.startRecording()
                sbc.isRecording = sm.isRecording
                floatingWindow?.updateAppearance(recording: sm.isRecording)
            } else {
                tapTimer = Timer.scheduledTimer(withTimeInterval: multiTapWindow, repeats: false) { [weak self] _ in
                    self?.tapCount = 0
                }
            }
            return
        }

        // Listening hands-free: taps stop it, same as hands-free mode.
        guard handsFreeActive, !otherInputDuringPress, held < tapMaxHold else { return }
        guard now.timeIntervalSince(lastTapAt) > 0.06 else { return }
        lastTapAt = now
        tapCount += 1
        tapTimer?.invalidate()
        tapTimer = Timer.scheduledTimer(withTimeInterval: multiTapWindow, repeats: false) { [weak self] _ in
            self?.resolveTaps()
        }
    }

    private func resolveTaps() {
        let count = tapCount
        tapCount = 0
        guard let sm = speechManager, let sbc = statusBarController, sbc.isEnabled else { return }
        if triggerMode == "both" {
            // Only a hands-free take is stopped by taps; a hold ends on release.
            guard handsFreeActive, sm.isRecording else { return }
            handsFreeActive = false
        }

        if sm.isRecording {
            if count >= 2 {
                NSLog("[SimpleDictation] Hands-free: double tap -> stop and Return")
                sm.pressEnterAfterDelivery()
            } else {
                NSLog("[SimpleDictation] Hands-free: single tap -> stop")
            }
            lastKeyRelease = Date()
            sm.stopRecording()
            sbc.isRecording = false
            floatingWindow?.updateAppearance(recording: false)
        } else if count >= 2 {
            NSLog("[SimpleDictation] Hands-free: double tap -> start")
            sm.cancelPendingEnter()
            sm.startRecording()
            sbc.isRecording = sm.isRecording
            floatingWindow?.updateAppearance(recording: sm.isRecording)
        }
    }

    /// External trigger: another app (e.g. AAA) writes a command to the trigger
    /// file and we drive the same recording code path as the hotkey.
    func setupExternalTrigger() {
        triggerWatcher = TriggerWatcher { [weak self] cmd in
            self?.handleExternalCommand(cmd)
        }
        NSLog("[SimpleDictation] External trigger watching %@", TriggerWatcher.defaultPath)
    }

    func handleExternalCommand(_ cmd: String) {
        guard let speechManager = speechManager, let statusBarController = statusBarController else { return }
        guard statusBarController.isEnabled else { return }

        switch cmd {
        case "start":
            if speechManager.isRecording { return }
            // Double-tap detection: a fresh start right after a stop sends Enter
            if Date().timeIntervalSince(lastKeyRelease) < 0.4 {
                NSLog("[SimpleDictation] External: double-tap, pressing Enter")
                speechManager.pressEnter()
                return
            }
            NSLog("[SimpleDictation] External: starting recording")
            speechManager.startRecording()
            statusBarController.isRecording = speechManager.isRecording
            floatingWindow?.updateAppearance(recording: speechManager.isRecording)
        case "stop":
            if !speechManager.isRecording { return }
            NSLog("[SimpleDictation] External: stopping recording")
            lastKeyRelease = Date()
            speechManager.stopRecording()
            statusBarController.isRecording = false
            floatingWindow?.updateAppearance(recording: false)
        case "toggle":
            handleExternalCommand(speechManager.isRecording ? "stop" : "start")
        case "enter":
            NSLog("[SimpleDictation] External: pressing Enter")
            speechManager.pressEnter()
        #if DEBUG
        // Test-only commands: not reachable in release builds (issue #17).
        case "captiontest":
            NSLog("[SimpleDictation] External: caption test")
            runCaptionTest()
        #endif
        case "settings":
            NSLog("[SimpleDictation] External: open settings")
            SettingsWindowController.shared.show()
        case "onboarding":
            NSLog("[SimpleDictation] External: open onboarding")
            OnboardingWindowController.shared.show()
        #if DEBUG
        case "calltest":
            NSLog("[SimpleDictation] External: call mute diagnose")
            CallMuter.shared.diagnose()
        case "injecttest":
            NSLog("[SimpleDictation] External: run injection test")
            InjectionTester.shared.run()
        #endif
        default:
            // "settings:indicator" opens Settings on that page (used for testing).
            if cmd.hasPrefix("settings:"), let page = SettingPageID(rawValue: String(cmd.dropFirst(9))) {
                SettingsWindowController.shared.show(page: page)
                return
            }
            NSLog("[SimpleDictation] External: unknown command '%@'", cmd)
        }
    }

    /// Synthetic streaming caption for verifying the overlay without speaking:
    /// streams a long sentence word-by-word (so it overflows and the left edge
    /// fades), solidifies, then fades out — the exact live code path.
    func runCaptionTest() {
        let cap = CaptionOverlayController.shared
        cap.begin()
        let words = ("This is a live caption streaming test to verify the overlay appears while "
            + "speaking grows to the right hard block and old words dissolve softly off the left "
            + "edge before fading away over one second").split(separator: " ").map(String.init)
        var acc = ""
        let step = 0.18
        for (i, w) in words.enumerated() {
            acc = acc.isEmpty ? w : acc + " " + w
            let snapshot = acc
            DispatchQueue.main.asyncAfter(deadline: .now() + step * Double(i)) {
                cap.update(snapshot, final: false)
            }
        }
        let total = step * Double(words.count)
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.1) {
            cap.update(acc, final: true)   // solidify the last word
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 0.7) {
            cap.end()                      // key-release → 1s fade-out
        }
    }

    func setupClipboardCycler() {
        let cycler = ClipboardCycler()
        cycler.getClipboardHistory = { [weak self] in
            return self?.statusBarController?.clipboardHistory ?? []
        }
        cycler.onCyclingStateChanged = { [weak self] isCycling in
            self?.statusBarController?.suppressClipboardMonitoring = isCycling
            if !isCycling {
                self?.statusBarController?.syncClipboardChangeCount()
            }
        }
        cycler.enabled = UserDefaults.standard.bool(forKey: "clipboardCyclingEnabled")
        cycler.start()
        clipboardCycler = cycler

        statusBarController?.onClipboardCyclingChanged = { [weak self] enabled in
            self?.clipboardCycler?.enabled = enabled
        }
    }

    // MARK: - Model download notification

    private var notificationWindow: NSPanel?
    private var notificationDismissTimer: Timer?

    func showModelNotification(_ message: String, autoDismiss: Bool = false) {
        notificationDismissTimer?.invalidate()

        if let existing = notificationWindow {
            // Update existing notification
            if let label = existing.contentView?.subviews.first as? NSTextField {
                label.stringValue = message
            }
        } else {
            // Create floating notification near the mic window
            let width: CGFloat = 220
            let height: CGFloat = 36

            let screen = NSScreen.main ?? NSScreen.screens.first!
            let micFrame = floatingWindow?.frame ?? NSRect(x: screen.frame.maxX - 60, y: screen.frame.maxY - 80, width: 44, height: 58)
            let x = micFrame.minX - width - 8
            let y = micFrame.midY - height / 2

            let panel = NSPanel(
                contentRect: NSRect(x: x, y: y, width: width, height: height),
                styleMask: [.borderless, .nonactivatingPanel],
                backing: .buffered,
                defer: false
            )
            panel.level = .floating
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.collectionBehavior = [.canJoinAllSpaces, .stationary]
            panel.hidesOnDeactivate = false

            let bg = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            bg.wantsLayer = true
            bg.layer?.backgroundColor = NSColor(white: 0.12, alpha: 0.92).cgColor
            bg.layer?.cornerRadius = 10

            let label = NSTextField(labelWithString: message)
            label.font = NSFont.systemFont(ofSize: 12, weight: .medium)
            label.textColor = .white
            label.alignment = .center
            label.frame = NSRect(x: 8, y: 0, width: width - 16, height: height)
            bg.addSubview(label)

            panel.contentView = bg
            panel.orderFrontRegardless()
            notificationWindow = panel
        }

        if autoDismiss {
            notificationDismissTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: false) { [weak self] _ in
                self?.notificationWindow?.orderOut(nil)
                self?.notificationWindow = nil
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        // When user double-clicks the app while it's already running as an accessory,
        // show the status bar menu instead of hanging with "not responding"
        if let button = statusBarController?.statusItem?.button {
            button.performClick(nil)
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        if let monitor = eventMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localMonitor {
            NSEvent.removeMonitor(monitor)
        }
        // Make sure we never leave the system muted if we quit mid-dictation.
        MediaController.shared.recordingStopped()
    }
}
