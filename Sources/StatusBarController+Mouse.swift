import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    // MARK: - Mouse Handling

    func setupMouseHandling() {
        guard let button = statusItem.button else { return }

        // Use button action for left click — properly ends status bar tracking
        button.action = #selector(statusBarButtonClicked(_:))
        button.target = self

        // Local monitor for right-click on status bar icon → show menu
        localMouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown]) { [weak self] event in
            guard let self = self else { return event }
            guard let btn = self.statusItem.button, event.window == btn.window else { return event }
            self.debugLog("Right-click on status bar, showing menu")
            self.menu.popUp(positioning: nil, at: NSPoint(x: 0, y: btn.bounds.height + 5), in: btn)
            return nil
        }

        // Global monitor: left-click in other apps stops recording; right-click for double-right-click → Enter
        globalMouseMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            guard let self = self else { return }

            if event.type == .rightMouseDown {
                let now = Date()
                if now.timeIntervalSince(self.lastRightClickTime) < 0.4 {
                    self.debugLog("Double right-click detected, pressing Enter")
                    self.lastRightClickTime = Date.distantPast
                    self.onEnterPressed?()
                } else {
                    self.lastRightClickTime = now
                }
                return
            }

            // Left mouse down
            guard self.isMouseRecording else { return }
            self.debugLog("Click outside detected, will stop recording in 0.5s")
            self.isMouseRecording = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                self.debugLog("Firing onStopRecording")
                self.onStopRecording?()
            }
        }

        debugLog("Mouse handling setup complete")
    }

    @objc func statusBarButtonClicked(_ sender: Any?) {
        debugLog("statusBarButtonClicked fired")
        handleStatusBarClick()
    }

    func handleStatusBarClick() {
        guard isEnabled else {
            debugLog("handleStatusBarClick: not enabled")
            return
        }

        if isMouseRecording {
            debugLog("Status bar click: stopping recording")
            isMouseRecording = false
            onStopRecording?()

            // Check for double-click → Enter
            let now = Date()
            if now.timeIntervalSince(lastClickTime) < 0.4 {
                debugLog("Double-click detected, pressing Enter")
                lastClickTime = Date.distantPast
                onEnterPressed?()
            } else {
                lastClickTime = now
            }
        } else {
            // Not recording → check double-click first, otherwise start recording
            let now = Date()
            if now.timeIntervalSince(lastClickTime) < 0.4 {
                debugLog("Double-click detected, pressing Enter")
                lastClickTime = Date.distantPast
                onEnterPressed?()
                return
            }

            debugLog("Status bar click: starting recording")
            lastClickTime = now
            isMouseRecording = true
            onStartRecording?()
        }
    }
}
