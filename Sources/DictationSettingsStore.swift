import SwiftUI
import Cocoa
import CoreAudio

// MARK: - Settings store

/// Bridges the app's UserDefaults + live controllers to SwiftUI. Each property
/// writes through to the real controller so changes apply immediately. The
/// `suppress` flag lets `configure(...)` seed values without re-triggering effects.
final class DictationSettingsStore: ObservableObject {
    static let shared = DictationSettingsStore()
    private let cap = CaptionOverlayController.shared

    weak var speechManager: SpeechManager?
    weak var statusBar: StatusBarControlling?
    private var suppress = false

    // Recognition
    @Published var engine: String          { didSet { guard !suppress else { return }; applyEngine() } }
    @Published var locale: String          { didSet { guard !suppress else { return }; speechManager?.setLocale(locale); UserDefaults.standard.set(locale, forKey: "dictationLocale") } }
    @Published var micID: AudioDeviceID     { didSet { guard !suppress else { return }; speechManager?.selectMic(micID) } }
    @Published var keepOnlyModel: Bool     { didSet { guard !suppress else { return }; applyKeepOnly() } }
    @Published var incrementalMode: Bool   { didSet {
        guard !suppress else { return }
        speechManager?.incrementalMode = incrementalMode
        UserDefaults.standard.set(incrementalMode, forKey: "incrementalMode")
    } }
    @Published var appEnabled: Bool        { didSet { guard !suppress else { return }; statusBar?.isEnabled = appEnabled; statusBar?.onEnabledChanged?(appEnabled) } }

    // Shortcuts (trigger modifiers)
    @Published var modFn: Bool      { didSet { applyModifiers() } }
    @Published var modControl: Bool { didSet { applyModifiers() } }
    @Published var modOption: Bool  { didSet { applyModifiers() } }
    @Published var modCommand: Bool { didSet { applyModifiers() } }
    /// Display-only: relabel modifier keys for a non-Mac (PC) keyboard
    /// (Option→Alt, Command→Win). The macOS-level modifier flags are identical.
    @Published var pcKeyboard: Bool { didSet { UserDefaults.standard.set(pcKeyboard, forKey: "pcKeyboardLayout") } }
    /// "hold" (hold key to talk) or "toggle" (double-tap start, single-tap stop, double-tap stop + Return).
    @Published var triggerMode: String { didSet { UserDefaults.standard.set(triggerMode, forKey: "triggerMode") } }

    // Recording indicator
    @Published var dotStyle: DotStyle { didSet { DotSettings.style = dotStyle } }
    @Published var dotSpeed: Double   { didSet { DotSettings.speedMultiplier = CGFloat(dotSpeed) } }
    /// Picking a color switches the style to Custom, since that is the style that uses it.
    @Published var customColor: Color {
        didSet {
            DotSettings.customColor = NSColor(customColor)
            if dotStyle != .custom { dotStyle = .custom }
        }
    }
    @Published var showMenuBarIcon: Bool { didSet { guard !suppress else { return }; statusBar?.showMenuBarIcon = showMenuBarIcon } }
    /// Name of the user's extra trigger key, or "" when there is none.
    @Published var customKeyName: String

    func setCustomKey(code: Int?, name: String) {
        CustomTriggerKey.shared.set(keyCode: code, name: name)
        customKeyName = CustomTriggerKey.shared.name
        applyModifiers()
    }
    @Published var dotOpacity: Double { didSet { DotSettings.opacity = CGFloat(dotOpacity) } }
    @Published var idleOpacity: Double { didSet { DotSettings.idleOpacity = CGFloat(idleOpacity) } }
    @Published var motionWave: Bool    { didSet { setMotion(.wave, motionWave) } }
    @Published var motionSpin: Bool    { didSet { setMotion(.spin, motionSpin) } }
    @Published var motionRipple: Bool  { didSet { setMotion(.ripple, motionRipple) } }
    @Published var motionBreathe: Bool { didSet { setMotion(.breathe, motionBreathe) } }
    @Published var iconSize: Double    { didSet { guard !suppress else { return }; UserDefaults.standard.set(Int(iconSize), forKey: "floatingMicSize"); statusBar?.onSizeChanged?(CGFloat(iconSize)) } }
    @Published var showMicSymbol: Bool { didSet { DotSettings.showMicSymbol = showMicSymbol } }
    @Published var dotSymbol: DotSymbol = DotSettings.symbol {
        didSet { DotSettings.symbol = dotSymbol; showMicSymbol = dotSymbol != .none }
    }
    @Published var dotEmoji: String = DotSettings.emoji { didSet { DotSettings.emoji = dotEmoji } }
    /// Emoji are offered only after this is switched on.
    @Published var allowEmoji: Bool = UserDefaults.standard.bool(forKey: "dotAllowEmoji") {
        didSet {
            UserDefaults.standard.set(allowEmoji, forKey: "dotAllowEmoji")
            if !allowEmoji, dotSymbol == .emoji { dotSymbol = .mic }
        }
    }

    // Captions
    @Published var captionsEnabled: Bool    { didSet { cap.enabled = captionsEnabled } }
    @Published var position: String         { didSet { cap.position = position; cap.preview() } }
    @Published var alignment: String        { didSet { cap.alignment = alignment; cap.preview() } }
    @Published var fontSize: Double         { didSet { cap.fontSize = CGFloat(fontSize); cap.preview() } }
    @Published var textColor: Color         { didSet { cap.textColor = NSColor(textColor); cap.preview() } }
    @Published var textOpacity: Double      { didSet { cap.textOpacity = textOpacity; cap.preview() } }
    @Published var showBackground: Bool     { didSet { cap.showBackground = showBackground; cap.preview() } }
    @Published var backgroundOpacity: Double { didSet { cap.backgroundOpacity = backgroundOpacity; cap.preview() } }
    @Published var showWindowShadow: Bool   { didSet { cap.showWindowShadow = showWindowShadow; cap.preview() } }

    // Behavior
    @Published var clipboardCycling: Bool  { didSet { guard !suppress else { return }; UserDefaults.standard.set(clipboardCycling, forKey: "clipboardCyclingEnabled"); statusBar?.onClipboardCyclingChanged?(clipboardCycling) } }
    @Published var pauseMediaEnabled: Bool { didSet { guard !suppress else { return }; MediaController.shared.enabled = pauseMediaEnabled } }
    @Published var pauseMethod: String     { didSet { guard !suppress else { return }; MediaController.shared.method = MediaController.Method(rawValue: pauseMethod) ?? .pauseApps } }
    @Published var pausedApps: Set<String> { didSet { guard !suppress else { return }; MediaController.shared.apps = Array(pausedApps).sorted() } }

    // Writing
    @Published var muteCalls: Bool = CallMuter.shared.enabled { didSet { CallMuter.shared.enabled = muteCalls } }
    @Published var cleanupEnabled: Bool { didSet { TextPolish.cleanupEnabled = cleanupEnabled } }
    @Published var aiPolish: Bool       { didSet { AIPolish.enabled = aiPolish } }
    @Published var allowServerSpeech: Bool = SpeechManager.allowServerSpeech {
        didSet { UserDefaults.standard.set(allowServerSpeech, forKey: SpeechManager.allowServerSpeechKey) }
    }
    @Published var dictionary: [DictionaryEntry] { didSet { TextPolish.entries = dictionary } }
    @Published var characters: CharacterRules { didSet { TextPolish.characterRules = characters } }

    var mics: [SpeechManager.AudioDeviceInfo] { speechManager?.availableMics ?? [] }

    private func setMotion(_ m: DotMotion, _ on: Bool) {
        var s = DotSettings.motions
        if on { s.insert(m) } else { s.remove(m) }
        DotSettings.motions = s
    }

    /// Set by code that wants Settings to jump to a page (e.g. the license gate).
    @Published var requestedPage: SettingPageID?

    /// Change the engine shown in Settings without re-running the engine switch.
    func setEngineSilently(_ value: String) {
        suppress = true
        engine = value
        suppress = false
    }

    private func applyEngine() {
        statusBar?.currentEngine = engine        // refresh engine-menu checkmarks
        statusBar?.onEngineChanged?(engine)       // persist + preload + relabel
        if keepOnlyModel, #available(macOS 14, *) { speechManager?.pruneModelsKeepingCurrent() }
        if statusBar == nil { UserDefaults.standard.set(engine, forKey: "dictationEngine") }
    }

    private func applyKeepOnly() {
        UserDefaults.standard.set(keepOnlyModel, forKey: "keepOnlySelectedModel")
        if keepOnlyModel, #available(macOS 14, *) { speechManager?.pruneModelsKeepingCurrent() }
    }

    private func applyModifiers() {
        guard !suppress else { return }
        var set = Set<String>()
        if modFn { set.insert("fn") }
        if modControl { set.insert("control") }
        if modOption { set.insert("option") }
        if modCommand { set.insert("command") }
        if set.isEmpty, customKeyName.isEmpty {   // never allow zero triggers: re-arm Fn
            suppress = true; modFn = true; suppress = false
            set = ["fn"]
        }
        statusBar?.enabledModifiers = set
        statusBar?.onModifiersChanged?(set)
    }

    /// Called from the app delegate once the live controllers exist: wire references and
    /// seed the values that only they know (mic, enabled, locale, incremental).
    func configure(speechManager: SpeechManager, statusBar: StatusBarControlling) {
        self.speechManager = speechManager
        self.statusBar = statusBar
        suppress = true
        speechManager.refreshMicList()
        micID = speechManager.selectedMicID
        appEnabled = statusBar.isEnabled
        locale = speechManager.currentLocale
        incrementalMode = speechManager.incrementalMode
        suppress = false
    }

    init() {
        let d = UserDefaults.standard
        engine = d.string(forKey: "dictationEngine") ?? "whistle"
        locale = d.string(forKey: "dictationLocale") ?? "en-US"
        micID = 0
        keepOnlyModel = d.bool(forKey: "keepOnlySelectedModel")
        incrementalMode = d.bool(forKey: "incrementalMode")
        appEnabled = true

        let mods = Set((d.array(forKey: "enabledModifiers") as? [String]) ?? ["fn", "option"])
        modFn = mods.contains("fn")
        modControl = mods.contains("control")
        modOption = mods.contains("option")
        modCommand = mods.contains("command")
        pcKeyboard = d.bool(forKey: "pcKeyboardLayout")
        triggerMode = d.string(forKey: "triggerMode") ?? "hold"

        dotStyle = DotSettings.style
        dotSpeed = Double(DotSettings.speedMultiplier)
        customColor = Color(DotSettings.customColor
            ?? NSColor(hue: DotSettings.customHue, saturation: 0.9, brightness: 1, alpha: 1))
        showMenuBarIcon = (d.object(forKey: "showMenuBarIcon") as? Bool) ?? true
        customKeyName = CustomTriggerKey.shared.name
        dotOpacity = Double(DotSettings.opacity)
        idleOpacity = Double(DotSettings.idleOpacity)
        let motions = DotSettings.motions
        motionWave = motions.contains(.wave)
        motionSpin = motions.contains(.spin)
        motionRipple = motions.contains(.ripple)
        motionBreathe = motions.contains(.breathe)
        iconSize = Double(d.object(forKey: "floatingMicSize") as? Int ?? 40)
        showMicSymbol = DotSettings.showMicSymbol

        captionsEnabled = cap.enabled
        position = cap.position
        alignment = cap.alignment
        fontSize = Double(cap.fontSize)
        textColor = Color(cap.textColor)
        textOpacity = cap.textOpacity
        showBackground = cap.showBackground
        backgroundOpacity = cap.backgroundOpacity
        showWindowShadow = cap.showWindowShadow

        clipboardCycling = d.bool(forKey: "clipboardCyclingEnabled")
        pauseMediaEnabled = MediaController.shared.enabled
        pauseMethod = MediaController.shared.method.rawValue
        pausedApps = Set(MediaController.shared.apps)

        cleanupEnabled = TextPolish.cleanupEnabled
        aiPolish = AIPolish.enabled
        dictionary = TextPolish.entries
        characters = TextPolish.characterRules
    }

    /// Re-read the values the right-click menu can also change, so Settings
    /// never shows a stale switch after the menu was used.
    func syncFromMenu() {
        suppress = true
        if let sb = statusBar { appEnabled = sb.isEnabled }
        if let sm = speechManager { incrementalMode = sm.incrementalMode; micID = sm.selectedMicID; locale = sm.currentLocale }
        let d = UserDefaults.standard
        engine = d.string(forKey: "dictationEngine") ?? engine
        keepOnlyModel = d.bool(forKey: "keepOnlySelectedModel")
        clipboardCycling = d.bool(forKey: "clipboardCyclingEnabled")
        iconSize = Double(d.object(forKey: "floatingMicSize") as? Int ?? 40)
        if let sb = statusBar { showMenuBarIcon = sb.showMenuBarIcon }
        pauseMediaEnabled = MediaController.shared.enabled
        pauseMethod = MediaController.shared.method.rawValue
        pausedApps = Set(MediaController.shared.apps)
        suppress = false
        captionsEnabled = cap.enabled
    }
}
