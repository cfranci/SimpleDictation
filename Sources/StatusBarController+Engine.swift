import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    @objc func setEngine(_ sender: NSMenuItem) {
        switch sender.tag {
        case 601:
            currentEngine = "apple"
        case 611:
            currentEngine = "whistle"
        case 602:
            currentEngine = "whisper-tiny"
        case 603:
            currentEngine = "whisper-base"
        case 604:
            currentEngine = "whisper-small"
        case 605:
            currentEngine = "whisper-medium"
        case 606:
            currentEngine = "distil-large-v3"
        case 607:
            currentEngine = "distil-large-v3-turbo"
        case 608:
            currentEngine = "moonshine-tiny"
        case 609:
            currentEngine = "whisper-large-v3-turbo"
        case 610:
            currentEngine = "whisper-large-v3-turbo-632"
        default:
            break
        }
        onEngineChanged?(currentEngine)

        // If "keep only selected model" is on, reclaim disk from the others.
        if #available(macOS 14, *), UserDefaults.standard.bool(forKey: "keepOnlySelectedModel") {
            speechManager.pruneModelsKeepingCurrent()
        }
    }

    @objc func toggleKeepOnlySelectedModel() {
        let key = "keepOnlySelectedModel"
        let now = !UserDefaults.standard.bool(forKey: key)
        UserDefaults.standard.set(now, forKey: key)
        if let item = menu.item(withTag: 290) { item.state = now ? .on : .off }
        if now, #available(macOS 14, *) { speechManager.pruneModelsKeepingCurrent() }
    }

    func updateEngineMenu() {
        let engineMap: [(tag: Int, mode: String, whisperModel: WhisperManager.Model?)] = [
            (601, "apple", nil),
            (611, "whistle", nil),       // bundled Cactus Whistle, no download
            (602, "whisper-tiny", .tiny),
            (603, "whisper-base", .base),
            (604, "whisper-small", .small),
            (605, "whisper-medium", .medium),
            (606, "distil-large-v3", .distilLargeV3),
            (607, "distil-large-v3-turbo", .distilLargeV3Turbo),
            (609, "whisper-large-v3-turbo", .largev3Turbo),
            (610, "whisper-large-v3-turbo-632", .largev3TurboCompressed),
            (608, "moonshine-tiny", nil),  // bundled
        ]
        for entry in engineMap {
            guard let item = menu.item(withTag: entry.tag) else { continue }
            item.state = currentEngine == entry.mode ? .on : .off

            // Gray out non-local whisper models (but keep them clickable)
            if let model = entry.whisperModel {
                let isLocal = speechManager.whisperManager.isModelLocal(model)
                if !isLocal && currentEngine != entry.mode {
                    let attrs: [NSAttributedString.Key: Any] = [
                        .foregroundColor: NSColor.secondaryLabelColor,
                        .font: NSFont.menuFont(ofSize: 0),
                    ]
                    item.attributedTitle = NSAttributedString(string: item.title, attributes: attrs)
                } else {
                    item.attributedTitle = nil  // reset to normal
                }
            }
        }
    }

    /// Start flashing a menu item (while model downloads)
    func startDownloadFlash(forEngine mode: String) {
        let tagMap: [String: Int] = [
            "whisper-tiny": 602, "whisper-base": 603, "whisper-small": 604,
            "whisper-medium": 605, "distil-large-v3": 606, "distil-large-v3-turbo": 607,
            "whisper-large-v3-turbo": 609, "whisper-large-v3-turbo-632": 610,
        ]
        guard let tag = tagMap[mode] else { return }
        flashingTag = tag
        flashState = false
        downloadFlashTimer?.invalidate()
        downloadFlashTimer = Timer.scheduledTimer(withTimeInterval: 0.8, repeats: true) { [weak self] _ in
            guard let self = self, let item = self.menu.item(withTag: self.flashingTag) else { return }
            self.flashState.toggle()
            let color: NSColor = self.flashState ? .systemOrange : .secondaryLabelColor
            let attrs: [NSAttributedString.Key: Any] = [
                .foregroundColor: color,
                .font: NSFont.menuFont(ofSize: 0),
            ]
            item.attributedTitle = NSAttributedString(string: item.title, attributes: attrs)
        }
    }

    /// Stop flashing
    func stopDownloadFlash() {
        downloadFlashTimer?.invalidate()
        downloadFlashTimer = nil
        flashingTag = 0
        updateEngineMenu()
    }
}
