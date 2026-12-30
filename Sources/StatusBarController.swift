import Cocoa
import Combine
import UniformTypeIdentifiers

class StatusBarController: NSObject, StatusBarControlling {
    var statusItem: NSStatusItem!
    var menu: NSMenu!
    var speechManager: SpeechManager
    var cancellables = Set<AnyCancellable>()
    var clipboardHistory: [String] = []
    var clipboardTimer: Timer?
    var lastChangeCount: Int = 0
    let maxHistory = 10
    var suppressClipboardMonitoring = false
    let previewLength = 40

    // Mouse interaction tracking
    var lastClickTime: Date = Date.distantPast
    var lastRightClickTime: Date = Date.distantPast
    var isMouseRecording: Bool = false
    var globalMouseMonitor: Any?
    var localMouseMonitor: Any?

    // Callbacks for the app delegate to wire up
    var onStartRecording: (() -> Void)?
    var onStopRecording: (() -> Void)?
    var onEnterPressed: (() -> Void)?

    var onModifiersChanged: ((Set<String>) -> Void)?
    var onEngineChanged: ((String) -> Void)?
    var enabledModifiers: Set<String> = ["fn", "option"] {
        didSet {
            updateHotkeyMenu()
        }
    }

    var currentEngine: String = "whistle" {
        didSet {
            updateEngineMenu()
        }
    }

    var isEnabled: Bool = (UserDefaults.standard.object(forKey: "dictationEnabled") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: "dictationEnabled")
            updateStatusIcon()
            updateEnabledMenu()
        }
    }

    var onEnabledChanged: ((Bool) -> Void)?
    /// Wired by the app delegate so the menu does not depend on the settings/onboarding windows.
    var onOpenSettings: (() -> Void)?
    var onOpenOnboarding: (() -> Void)?

    var isRecording: Bool = false {
        didSet {
            updateStatusIcon()
        }
    }
    
    init(speechManager: SpeechManager) {
        self.speechManager = speechManager
        super.init()
        setupStatusItem()
        setupMenu()
        observeSpeechManager()
        startClipboardMonitor()
    }
    
    func setupStatusItem() {
        // Remove any existing status item first
        if let old = statusItem {
            NSStatusBar.system.removeStatusItem(old)
        }

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.isVisible = showMenuBarIcon

        if let button = statusItem.button {
            button.title = ""
            button.image = NSImage(systemSymbolName: "mic.circle", accessibilityDescription: "SimpleDictation")
            button.image?.isTemplate = true
            button.imagePosition = .imageOnly
            button.toolTip = "Simple Dictation"
        }

        NSLog("[SimpleDictation] Status item created, button=%@, frame=%@",
              statusItem.button != nil ? "YES" : "NO",
              statusItem.button?.window != nil ? "has window" : "NO window")
    }

    /// Whether the menu bar icon is shown. The floating mic keeps working (and
    /// keeps its right-click menu) when this is off.
    var showMenuBarIcon: Bool = (UserDefaults.standard.object(forKey: "showMenuBarIcon") as? Bool) ?? true {
        didSet {
            UserDefaults.standard.set(showMenuBarIcon, forKey: "showMenuBarIcon")
            statusItem?.isVisible = showMenuBarIcon
        }
    }

    /// Force-recreate the status item (useful when macOS drops it from crowded menu bars)
    func recreateStatusItem() {
        NSLog("[SimpleDictation] Recreating status item")
        if !showMenuBarIcon { showMenuBarIcon = true }
        setupStatusItem()
        if let button = statusItem.button {
            button.action = #selector(statusBarButtonClicked(_:))
            button.target = self
        }
        updateStatusIcon()
        setupMouseHandling()
    }
    
    func createCircleImage(filled: Bool) -> NSImage {
        let size = NSSize(width: 18, height: 18)
        let image = NSImage(size: size, flipped: false) { rect in
            let circlePath = NSBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
            if filled {
                NSColor.black.setFill()
                circlePath.fill()
            } else {
                NSColor.black.setStroke()
                circlePath.lineWidth = 1.5
                circlePath.stroke()
            }
            return true
        }
        image.isTemplate = !filled
        return image
    }

    func createRecordingImage() -> NSImage {
        guard let symbol = NSImage(systemSymbolName: "mic.circle.fill", accessibilityDescription: "Recording") else {
            return NSImage()
        }
        let config = NSImage.SymbolConfiguration(hierarchicalColor: NSColor.red.withAlphaComponent(0.15))
        let result = symbol.withSymbolConfiguration(config) ?? symbol
        result.isTemplate = false
        return result
    }

    func updateStatusIcon() {
        if let button = statusItem.button {
            if !isEnabled {
                stopDotAnimation()
                button.image = NSImage(systemSymbolName: "minus.circle", accessibilityDescription: "Disabled")
                button.image?.isTemplate = true
            } else if isRecording {
                // Same animated multicolor dot as the floating bubble.
                startDotAnimation()
            } else {
                stopDotAnimation()
                button.image = NSImage(systemSymbolName: "mic.circle", accessibilityDescription: "SimpleDictation")
                button.image?.isTemplate = true
            }
        }
    }

    // MARK: - Menu-bar dot animation (mirrors FloatingMicWindow)

    var dotPhase: CGFloat = 0
    var dotAnimTimer: Timer?

    


    var downloadFlashTimer: Timer?
    var flashingTag: Int = 0
    var flashState: Bool = false


    @objc func toggleEnabled() {
        isEnabled = !isEnabled
        onEnabledChanged?(isEnabled)
    }

    var onIncrementalChanged: ((Bool) -> Void)?
    var onSizeChanged: ((CGFloat) -> Void)?

    @objc func toggleIncrementalMode() {
        speechManager.incrementalMode = !speechManager.incrementalMode
        if let item = menu.item(withTag: 700) {
            item.state = speechManager.incrementalMode ? .on : .off
        }
        onIncrementalChanged?(speechManager.incrementalMode)
    }

    @objc func setIconSize(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? NSNumber else { return }
        UserDefaults.standard.set(size.intValue, forKey: "floatingMicSize")
        if let sizeItem = menu.item(withTag: 899), let submenu = sizeItem.submenu {
            for item in submenu.items {
                if let s = item.representedObject as? NSNumber {
                    item.state = s.intValue == size.intValue ? .on : .off
                }
            }
            sizeItem.title = "Icon Size: \(size.intValue)px"
        }
        onSizeChanged?(CGFloat(size.intValue))
    }

    func updateEnabledMenu() {
        if let item = menu.item(withTag: 200) {
            item.title = isEnabled ? "Turn Off" : "Turn On"
        }
        if let statusItem = menu.item(withTag: 100) {
            if !isEnabled {
                statusItem.title = "Status: Off"
            } else {
                let statusTitle = speechManager.isAuthorized ? "Ready" : "Not Authorized"
                statusItem.title = "Status: \(statusTitle)"
            }
        }
    }


    @objc func requestPermissions() {
        speechManager.checkAuthorization()
    }

    @objc func resetMenuBarIcon() {
        recreateStatusItem()
    }

    @objc func toggleMenuBarIcon(_ sender: NSMenuItem) {
        showMenuBarIcon.toggle()
        sender.state = showMenuBarIcon ? .on : .off
    }

    var onClipboardCyclingChanged: ((Bool) -> Void)?



    
    @objc func restartApp() {
        let bundlePath = Bundle.main.bundlePath
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/sh")
        task.arguments = ["-c", "sleep 1 && open \"\(bundlePath)\""]
        try? task.run()
        NSApp.terminate(nil)
    }

    @objc func openSettings() {
        onOpenSettings?()
    }

    @objc func openOnboarding() {
        onOpenOnboarding?()
    }

    @objc func quitApp() {
        NSApp.terminate(nil)
    }
    
    func observeSpeechManager() {
        speechManager.$isAuthorized
            .receive(on: DispatchQueue.main)
            .sink { [weak self] authorized in
                guard let self = self else { return }
                if let statusItem = self.menu.item(withTag: 100) {
                    statusItem.title = "Status: \(authorized ? "Ready" : "Not Authorized")"
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Debug Log

    func debugLog(_ msg: String) { Log.write(msg) }


    deinit {
        if let monitor = globalMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
        if let monitor = localMouseMonitor {
            NSEvent.removeMonitor(monitor)
        }
    }
}
