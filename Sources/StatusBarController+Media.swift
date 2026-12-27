import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    // MARK: - Pause Media / Mute While Dictating

    @objc func togglePauseMedia() {
        MediaController.shared.enabled.toggle()
        if let item = menu.item(withTag: 900) {
            item.state = MediaController.shared.enabled ? .on : .off
        }
    }

    @objc func setPauseMethod(_ sender: NSMenuItem) {
        guard let raw = sender.representedObject as? String,
              let method = MediaController.Method(rawValue: raw) else { return }
        MediaController.shared.method = method
        updatePauseMethodMenu()
        updatePauseAppsMenu()
    }

    func updatePauseMethodMenu() {
        guard let methodItem = menu.item(withTag: 910), let sub = methodItem.submenu else { return }
        let current = MediaController.shared.method.rawValue
        for item in sub.items {
            if let raw = item.representedObject as? String {
                item.state = raw == current ? .on : .off
            }
        }
        methodItem.title = MediaController.shared.method == .muteSystem
            ? "Method: Mute All Sound" : "Method: Pause Players"
    }

    func updatePauseAppsMenu() {
        guard let appsItem = menu.item(withTag: 920), let sub = appsItem.submenu else { return }
        sub.removeAllItems()

        let enabled = MediaController.shared.apps
        var all = MediaController.commonApps
        for app in enabled where !all.contains(app) { all.append(app) }

        for app in all {
            let item = NSMenuItem(title: app, action: #selector(togglePauseApp(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = app as NSString
            item.state = enabled.contains(app) ? .on : .off
            sub.addItem(item)
        }
        sub.addItem(NSMenuItem.separator())
        let addItem = NSMenuItem(title: "Add App…", action: #selector(addPauseApp), keyEquivalent: "")
        addItem.target = self
        sub.addItem(addItem)

        // Only relevant when pausing players (mute mode covers everything).
        appsItem.isEnabled = MediaController.shared.method == .pauseApps
    }

    @objc func togglePauseApp(_ sender: NSMenuItem) {
        guard let app = sender.representedObject as? String else { return }
        var list = MediaController.shared.apps
        if list.contains(app) {
            list.removeAll { $0 == app }
        } else {
            list.append(app)
        }
        MediaController.shared.apps = list
        updatePauseAppsMenu()
    }

    @objc func addPauseApp() {
        let panel = NSOpenPanel()
        panel.title = "Choose a media app to pause while dictating"
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.deletingPathExtension().lastPathComponent
        var list = MediaController.shared.apps
        if !list.contains(name) { list.append(name) }
        MediaController.shared.apps = list
        updatePauseAppsMenu()
    }
}
