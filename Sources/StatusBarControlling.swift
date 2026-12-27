import Foundation

/// The slice of the menu-bar controller that the settings store drives. Lets the
/// store depend on this protocol instead of the concrete controller (which in
/// turn opens the settings window), so the two no longer form a cycle.
protocol StatusBarControlling: AnyObject {
    var isEnabled: Bool { get set }
    var onEnabledChanged: ((Bool) -> Void)? { get set }
    var showMenuBarIcon: Bool { get set }
    var currentEngine: String { get set }
    var onEngineChanged: ((String) -> Void)? { get set }
    var enabledModifiers: Set<String> { get set }
    var onModifiersChanged: ((Set<String>) -> Void)? { get set }
    var onSizeChanged: ((CGFloat) -> Void)? { get set }
    var onClipboardCyclingChanged: ((Bool) -> Void)? { get set }
    var clipboardHistory: [String] { get set }
    func copyHistoryItem(_ text: String)
    func clearClipboardHistory()
    func resetMenuBarIcon()
    func addPauseApp()
    func restartApp()
}
