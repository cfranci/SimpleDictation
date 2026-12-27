import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    // MARK: - Live Captions

    @objc func toggleCaptions() {
        CaptionOverlayController.shared.enabled.toggle()
        if let item = menu.item(withTag: 930) {
            item.state = CaptionOverlayController.shared.enabled ? .on : .off
        }
    }

    @objc func setCaptionFontSize(_ sender: NSMenuItem) {
        guard let size = sender.representedObject as? NSNumber else { return }
        CaptionOverlayController.shared.fontSize = CGFloat(size.intValue)
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    @objc func setCaptionPosition(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        CaptionOverlayController.shared.position = value
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    @objc func setCaptionAlignment(_ sender: NSMenuItem) {
        guard let value = sender.representedObject as? String else { return }
        CaptionOverlayController.shared.alignment = value
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    @objc func toggleCaptionBackground() {
        CaptionOverlayController.shared.showBackground.toggle()
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    @objc func toggleCaptionWindowShadow() {
        CaptionOverlayController.shared.showWindowShadow.toggle()
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    @objc func setCaptionOpacity(_ sender: NSMenuItem) {
        guard let pct = sender.representedObject as? NSNumber else { return }
        // Choosing a translucency level implies you want a background.
        CaptionOverlayController.shared.showBackground = true
        CaptionOverlayController.shared.backgroundOpacity = Double(pct.intValue) / 100.0
        updateCaptionMenus()
        CaptionOverlayController.shared.preview()
    }

    func updateCaptionMenus() {
        let cap = CaptionOverlayController.shared
        if let sizeItem = menu.item(withTag: 940), let sub = sizeItem.submenu {
            for it in sub.items {
                if let s = it.representedObject as? NSNumber {
                    it.state = Int(cap.fontSize) == s.intValue ? .on : .off
                }
            }
            sizeItem.title = "Font Size: \(Int(cap.fontSize))px"
        }
        if let posItem = menu.item(withTag: 950), let sub = posItem.submenu {
            for it in sub.items {
                if let v = it.representedObject as? String { it.state = cap.position == v ? .on : .off }
            }
            posItem.title = "Position: \(cap.position.capitalized)"
        }
        if let alignItem = menu.item(withTag: 960), let sub = alignItem.submenu {
            for it in sub.items {
                if let v = it.representedObject as? String { it.state = cap.alignment == v ? .on : .off }
            }
            alignItem.title = "Alignment: \(cap.alignment.capitalized)"
        }
        if let bgItem = menu.item(withTag: 970) {
            bgItem.state = cap.showBackground ? .on : .off
        }
        if let shadowItem = menu.item(withTag: 975) {
            shadowItem.state = cap.showWindowShadow ? .on : .off
        }
        if let opItem = menu.item(withTag: 980), let sub = opItem.submenu {
            let currentPct = Int((cap.backgroundOpacity * 100).rounded())
            for it in sub.items {
                if let p = it.representedObject as? NSNumber { it.state = p.intValue == currentPct ? .on : .off }
            }
            opItem.title = "Translucency: \(currentPct)%"
            opItem.isEnabled = cap.showBackground
        }
    }
}
