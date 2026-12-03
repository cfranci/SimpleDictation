import Cocoa

/// An extra trigger key the user records themselves (F13, Right Option, …), on
/// top of the Fn / Control / Option / Command keycaps.
///
/// A plain key is swallowed while it is the trigger, so it never also types or
/// runs its usual shortcut. A modifier key is watched but passed through.
final class CustomTriggerKey {
    static let shared = CustomTriggerKey()

    private static let codeKey = "customTriggerKeyCode"
    private static let nameKey = "customTriggerKeyName"

    /// Called on the main thread with true on press, false on release.
    var onChange: ((Bool) -> Void)?
    /// Settings sets this while recording a new key, so the old one stays quiet.
    var paused = false

    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var isDown = false

    var keyCode: Int? {
        guard let v = UserDefaults.standard.object(forKey: Self.codeKey) as? Int, v >= 0 else { return nil }
        return v
    }
    var name: String { keyCode == nil ? "" : (UserDefaults.standard.string(forKey: Self.nameKey) ?? "") }

    func set(keyCode: Int?, name: String) {
        if let code = keyCode {
            UserDefaults.standard.set(code, forKey: Self.codeKey)
            UserDefaults.standard.set(name, forKey: Self.nameKey)
        } else {
            UserDefaults.standard.removeObject(forKey: Self.codeKey)
            UserDefaults.standard.removeObject(forKey: Self.nameKey)
        }
        restart()
    }

    func restart() {
        stop()
        guard keyCode != nil else { return }
        start()
    }

    private func start() {
        let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
            | (1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
            eventsOfInterest: CGEventMask(mask),
            callback: { _, type, event, _ in CustomTriggerKey.shared.handle(type: type, event: event) },
            userInfo: nil)
        else {
            NSLog("[SimpleDictation] Custom trigger key: could not create event tap (Accessibility not working?)")
            return
        }
        tap = port
        source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        NSLog("[SimpleDictation] Custom trigger key active: %@ (code %d)", name, keyCode ?? -1)
    }

    private func stop() {
        if let port = tap { CGEvent.tapEnable(tap: port, enable: false) }
        if let src = source { CFRunLoopRemoveSource(CFRunLoopGetMain(), src, .commonModes) }
        tap = nil
        source = nil
        if isDown { isDown = false; onChange?(false) }
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        // macOS switches a tap off if it ever stalls; switch it straight back on.
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            if let port = tap { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        }
        guard !paused, let code = keyCode,
              Int(event.getIntegerValueField(.keyboardEventKeycode)) == code else {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .keyDown:
            if event.getIntegerValueField(.keyboardEventAutorepeat) == 0 { update(true) }
            return nil                                  // swallow: it's the trigger now
        case .keyUp:
            update(false)
            return nil
        case .flagsChanged:
            if let flag = Self.modifierFlag(for: code) {
                update(event.flags.contains(flag))
            }
            return Unmanaged.passUnretained(event)
        default:
            return Unmanaged.passUnretained(event)
        }
    }

    private func update(_ down: Bool) {
        guard down != isDown else { return }
        isDown = down
        onChange?(down)
    }

    // MARK: Key names

    static func modifierFlag(for keyCode: Int) -> CGEventFlags? {
        switch keyCode {
        case 54, 55: return .maskCommand
        case 56, 60: return .maskShift
        case 58, 61: return .maskAlternate
        case 59, 62: return .maskControl
        case 63:     return .maskSecondaryFn
        case 57:     return .maskAlphaShift
        default:     return nil
        }
    }

    static func isModifier(_ keyCode: Int) -> Bool { modifierFlag(for: keyCode) != nil }

    private static let names: [Int: String] = [
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12", 105: "F13", 107: "F14", 113: "F15",
        106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
        36: "Return", 48: "Tab", 49: "Space", 51: "Delete", 117: "Forward Delete", 76: "Enter",
        57: "Caps Lock", 54: "Right Command", 55: "Left Command", 56: "Left Shift", 60: "Right Shift",
        58: "Left Option", 61: "Right Option", 59: "Left Control", 62: "Right Control", 63: "Fn",
        115: "Home", 119: "End", 116: "Page Up", 121: "Page Down", 114: "Help / Insert",
        123: "Left Arrow", 124: "Right Arrow", 125: "Down Arrow", 126: "Up Arrow",
        50: "`", 10: "§", 110: "Menu",
    ]

    static func displayName(keyCode: Int, characters: String?) -> String {
        if let n = names[keyCode] { return n }
        if let c = characters?.trimmingCharacters(in: .whitespacesAndNewlines), !c.isEmpty { return c.uppercased() }
        return "Key \(keyCode)"
    }
}
