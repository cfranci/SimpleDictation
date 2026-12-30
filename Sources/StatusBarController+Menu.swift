import Cocoa
import Combine
import UniformTypeIdentifiers

extension StatusBarController {
    func setupMenu() {
        menu = NSMenu()
        
        let titleItem = NSMenuItem(title: "Simple Dictation", action: nil, keyEquivalent: "")
        titleItem.isEnabled = false
        menu.addItem(titleItem)
        
        menu.addItem(NSMenuItem.separator())
        
        let statusTitle = speechManager.isAuthorized ? "Ready" : "Not Authorized"
        let statusItem = NSMenuItem(title: "Status: \(statusTitle)", action: nil, keyEquivalent: "")
        statusItem.isEnabled = false
        statusItem.tag = 100
        menu.addItem(statusItem)
        
        menu.addItem(NSMenuItem.separator())
        
        let hotkeyHeader = NSMenuItem(title: "Trigger Modifiers:", action: nil, keyEquivalent: "")
        hotkeyHeader.isEnabled = false
        menu.addItem(hotkeyHeader)

        let fnItem = NSMenuItem(title: "Fn", action: #selector(toggleModifier(_:)), keyEquivalent: "")
        fnItem.target = self
        fnItem.tag = 1
        fnItem.representedObject = "fn" as NSString
        menu.addItem(fnItem)

        let ctrlItem = NSMenuItem(title: "Control", action: #selector(toggleModifier(_:)), keyEquivalent: "")
        ctrlItem.target = self
        ctrlItem.tag = 2
        ctrlItem.representedObject = "control" as NSString
        menu.addItem(ctrlItem)

        let optionItem = NSMenuItem(title: "Option", action: #selector(toggleModifier(_:)), keyEquivalent: "")
        optionItem.target = self
        optionItem.tag = 3
        optionItem.representedObject = "option" as NSString
        menu.addItem(optionItem)

        let cmdItem = NSMenuItem(title: "Command", action: #selector(toggleModifier(_:)), keyEquivalent: "")
        cmdItem.target = self
        cmdItem.tag = 4
        cmdItem.representedObject = "command" as NSString
        menu.addItem(cmdItem)
        
        menu.addItem(NSMenuItem.separator())

        let micHeader = NSMenuItem(title: "Microphone:", action: nil, keyEquivalent: "")
        micHeader.isEnabled = false
        menu.addItem(micHeader)

        let micSubmenu = NSMenu()
        let micItem = NSMenuItem(title: "Select Mic", action: nil, keyEquivalent: "")
        micItem.tag = 400
        micItem.submenu = micSubmenu
        menu.addItem(micItem)
        updateMicMenu()

        menu.addItem(NSMenuItem.separator())

        let langHeader = NSMenuItem(title: "Language:", action: nil, keyEquivalent: "")
        langHeader.isEnabled = false
        menu.addItem(langHeader)

        let langSubmenu = NSMenu()
        let langItem = NSMenuItem(title: "English (US)", action: nil, keyEquivalent: "")
        langItem.tag = 500
        langItem.submenu = langSubmenu
        menu.addItem(langItem)
        updateLanguageMenu()

        menu.addItem(NSMenuItem.separator())

        let engineHeader = NSMenuItem(title: "Engine:", action: nil, keyEquivalent: "")
        engineHeader.isEnabled = false
        menu.addItem(engineHeader)

        let appleItem = NSMenuItem(title: "Apple Speech", action: #selector(setEngine(_:)), keyEquivalent: "")
        appleItem.target = self
        appleItem.tag = 601
        menu.addItem(appleItem)

        // Whistle (Cactus Needle) — bundled, on-device, works on any macOS
        let whistleItem = NSMenuItem(title: "Whistle (17MB, on-device)", action: #selector(setEngine(_:)), keyEquivalent: "")
        whistleItem.target = self
        whistleItem.tag = 611
        menu.addItem(whistleItem)

        // Whisper & Moonshine engines — macOS 14+ only
        if #available(macOS 14, *) {
            let whisperTinyItem = NSMenuItem(title: "Whisper Tiny (~40MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            whisperTinyItem.target = self
            whisperTinyItem.tag = 602
            menu.addItem(whisperTinyItem)

            let whisperBaseItem = NSMenuItem(title: "Whisper Base (~140MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            whisperBaseItem.target = self
            whisperBaseItem.tag = 603
            menu.addItem(whisperBaseItem)

            let whisperSmallItem = NSMenuItem(title: "Whisper Small (~460MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            whisperSmallItem.target = self
            whisperSmallItem.tag = 604
            menu.addItem(whisperSmallItem)

            let whisperMediumItem = NSMenuItem(title: "Whisper Medium (~1.5GB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            whisperMediumItem.target = self
            whisperMediumItem.tag = 605
            menu.addItem(whisperMediumItem)

            let distilV3Item = NSMenuItem(title: "Distil-Whisper Large v3 (~594MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            distilV3Item.target = self
            distilV3Item.tag = 606
            menu.addItem(distilV3Item)

            let distilV3TurboItem = NSMenuItem(title: "Distil-Whisper Large v3 Turbo (~600MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            distilV3TurboItem.target = self
            distilV3TurboItem.tag = 607
            menu.addItem(distilV3TurboItem)

            let largev3TurboItem = NSMenuItem(title: "Whisper Large v3 Turbo", action: #selector(setEngine(_:)), keyEquivalent: "")
            largev3TurboItem.target = self
            largev3TurboItem.tag = 609
            menu.addItem(largev3TurboItem)

            let largev3TurboCompItem = NSMenuItem(title: "Whisper Large v3 Turbo (632MB)", action: #selector(setEngine(_:)), keyEquivalent: "")
            largev3TurboCompItem.target = self
            largev3TurboCompItem.tag = 610
            menu.addItem(largev3TurboCompItem)

            let moonTinyItem = NSMenuItem(title: "Moonshine Tiny (bundled)", action: #selector(setEngine(_:)), keyEquivalent: "")
            moonTinyItem.target = self
            moonTinyItem.tag = 608
            menu.addItem(moonTinyItem)

            let keepOnlyItem = NSMenuItem(title: "Keep Only Selected Model", action: #selector(toggleKeepOnlySelectedModel), keyEquivalent: "")
            keepOnlyItem.target = self
            keepOnlyItem.tag = 290
            keepOnlyItem.state = UserDefaults.standard.bool(forKey: "keepOnlySelectedModel") ? .on : .off
            menu.addItem(keepOnlyItem)
        }

        menu.addItem(NSMenuItem.separator())

        let incrementalItem = NSMenuItem(title: "Incremental Mode", action: #selector(toggleIncrementalMode), keyEquivalent: "")
        incrementalItem.target = self
        incrementalItem.tag = 700
        incrementalItem.state = speechManager.incrementalMode ? .on : .off
        menu.addItem(incrementalItem)

        let sizeSubmenu = NSMenu()
        let savedSize = UserDefaults.standard.object(forKey: "floatingMicSize") as? Int ?? 40
        for size in stride(from: 10, through: 50, by: 10) {
            let item = NSMenuItem(title: "\(size)px", action: #selector(setIconSize(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = size as NSNumber
            item.state = size == savedSize ? .on : .off
            sizeSubmenu.addItem(item)
        }
        let sizeItem = NSMenuItem(title: "Icon Size: \(savedSize)px", action: nil, keyEquivalent: "")
        sizeItem.tag = 899
        sizeItem.submenu = sizeSubmenu
        menu.addItem(sizeItem)

        menu.addItem(NSMenuItem.separator())

        let toggleItem = NSMenuItem(title: "Turn Off", action: #selector(toggleEnabled), keyEquivalent: "")
        toggleItem.target = self
        toggleItem.tag = 200
        menu.addItem(toggleItem)

        menu.addItem(NSMenuItem.separator())

        let cycleItem = NSMenuItem(title: "Clipboard Cycling (Cmd+V×2)", action: #selector(toggleClipboardCycling), keyEquivalent: "")
        cycleItem.target = self
        cycleItem.tag = 800
        cycleItem.state = UserDefaults.standard.bool(forKey: "clipboardCyclingEnabled") ? .on : .off
        menu.addItem(cycleItem)

        menu.addItem(NSMenuItem.separator())

        // Pause media / mute sound while dictating
        let pauseHeader = NSMenuItem(title: "While Dictating:", action: nil, keyEquivalent: "")
        pauseHeader.isEnabled = false
        menu.addItem(pauseHeader)

        let pauseToggle = NSMenuItem(title: "Pause Media / Sound", action: #selector(togglePauseMedia), keyEquivalent: "")
        pauseToggle.target = self
        pauseToggle.tag = 900
        pauseToggle.state = MediaController.shared.enabled ? .on : .off
        menu.addItem(pauseToggle)

        let methodSubmenu = NSMenu()
        let pauseAppsItem = NSMenuItem(title: "Pause Media Players", action: #selector(setPauseMethod(_:)), keyEquivalent: "")
        pauseAppsItem.target = self
        pauseAppsItem.representedObject = "pauseApps" as NSString
        methodSubmenu.addItem(pauseAppsItem)
        let muteItem = NSMenuItem(title: "Mute All Sound", action: #selector(setPauseMethod(_:)), keyEquivalent: "")
        muteItem.target = self
        muteItem.representedObject = "muteSystem" as NSString
        methodSubmenu.addItem(muteItem)
        let methodItem = NSMenuItem(title: "Method", action: nil, keyEquivalent: "")
        methodItem.tag = 910
        methodItem.submenu = methodSubmenu
        menu.addItem(methodItem)

        let appsItem = NSMenuItem(title: "Apps to Pause", action: nil, keyEquivalent: "")
        appsItem.tag = 920
        appsItem.submenu = NSMenu()
        menu.addItem(appsItem)

        updatePauseMethodMenu()
        updatePauseAppsMenu()

        menu.addItem(NSMenuItem.separator())

        // Live captions across the screen with the active cursor
        let capHeader = NSMenuItem(title: "Live Captions:", action: nil, keyEquivalent: "")
        capHeader.isEnabled = false
        menu.addItem(capHeader)

        let capToggle = NSMenuItem(title: "Show Live Captions", action: #selector(toggleCaptions), keyEquivalent: "")
        capToggle.target = self
        capToggle.tag = 930
        capToggle.state = CaptionOverlayController.shared.enabled ? .on : .off
        menu.addItem(capToggle)

        let capSizeSub = NSMenu()
        for s in [8, 10, 12, 14, 18, 24, 32, 40, 52, 64] {
            let it = NSMenuItem(title: "\(s)px", action: #selector(setCaptionFontSize(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = s as NSNumber
            capSizeSub.addItem(it)
        }
        let capSizeItem = NSMenuItem(title: "Font Size", action: nil, keyEquivalent: "")
        capSizeItem.tag = 940
        capSizeItem.submenu = capSizeSub
        menu.addItem(capSizeItem)

        let capPosSub = NSMenu()
        let capTop = NSMenuItem(title: "Top", action: #selector(setCaptionPosition(_:)), keyEquivalent: "")
        capTop.target = self; capTop.representedObject = "top" as NSString
        capPosSub.addItem(capTop)
        let capBottom = NSMenuItem(title: "Bottom", action: #selector(setCaptionPosition(_:)), keyEquivalent: "")
        capBottom.target = self; capBottom.representedObject = "bottom" as NSString
        capPosSub.addItem(capBottom)
        let capPosItem = NSMenuItem(title: "Position", action: nil, keyEquivalent: "")
        capPosItem.tag = 950
        capPosItem.submenu = capPosSub
        menu.addItem(capPosItem)

        let capAlignSub = NSMenu()
        for (title, value) in [("Left", "left"), ("Center", "center"), ("Right", "right")] {
            let it = NSMenuItem(title: title, action: #selector(setCaptionAlignment(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = value as NSString
            capAlignSub.addItem(it)
        }
        let capAlignItem = NSMenuItem(title: "Alignment", action: nil, keyEquivalent: "")
        capAlignItem.tag = 960
        capAlignItem.submenu = capAlignSub
        menu.addItem(capAlignItem)

        let capBgItem = NSMenuItem(title: "Background", action: #selector(toggleCaptionBackground), keyEquivalent: "")
        capBgItem.target = self
        capBgItem.tag = 970
        capBgItem.state = CaptionOverlayController.shared.showBackground ? .on : .off
        menu.addItem(capBgItem)

        let capShadowItem = NSMenuItem(title: "Shadow Window", action: #selector(toggleCaptionWindowShadow), keyEquivalent: "")
        capShadowItem.target = self
        capShadowItem.tag = 975
        capShadowItem.state = CaptionOverlayController.shared.showWindowShadow ? .on : .off
        menu.addItem(capShadowItem)

        let capOpacitySub = NSMenu()
        for pct in [100, 85, 72, 55, 40, 25, 10] {
            let it = NSMenuItem(title: "\(pct)%", action: #selector(setCaptionOpacity(_:)), keyEquivalent: "")
            it.target = self
            it.representedObject = pct as NSNumber
            capOpacitySub.addItem(it)
        }
        let capOpacityItem = NSMenuItem(title: "Translucency", action: nil, keyEquivalent: "")
        capOpacityItem.tag = 980
        capOpacityItem.submenu = capOpacitySub
        menu.addItem(capOpacityItem)

        updateCaptionMenus()

        menu.addItem(NSMenuItem.separator())

        let clipHeader = NSMenuItem(title: "Clipboard History:", action: nil, keyEquivalent: "")
        clipHeader.isEnabled = false
        clipHeader.tag = 300
        menu.addItem(clipHeader)

        let emptyItem = NSMenuItem(title: "  (empty)", action: nil, keyEquivalent: "")
        emptyItem.isEnabled = false
        emptyItem.tag = 301
        menu.addItem(emptyItem)

        menu.addItem(NSMenuItem.separator())

        let authItem = NSMenuItem(title: "Request Permissions...", action: #selector(requestPermissions), keyEquivalent: "")
        authItem.target = self
        menu.addItem(authItem)

        let resetBarItem = NSMenuItem(title: "Reset Menu Bar Icon", action: #selector(resetMenuBarIcon), keyEquivalent: "")
        resetBarItem.target = self
        menu.addItem(resetBarItem)

        let showBarItem = NSMenuItem(title: "Menu Bar Icon", action: #selector(toggleMenuBarIcon(_:)), keyEquivalent: "")
        showBarItem.target = self
        showBarItem.state = showMenuBarIcon ? .on : .off
        menu.addItem(showBarItem)

        menu.addItem(NSMenuItem.separator())

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(openSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        let setupItem = NSMenuItem(title: "Setup Assistant…", action: #selector(openOnboarding), keyEquivalent: "")
        setupItem.target = self
        menu.addItem(setupItem)

        let restartItem = NSMenuItem(title: "Restart", action: #selector(restartApp), keyEquivalent: "r")
        restartItem.target = self
        menu.addItem(restartItem)

        let quitItem = NSMenuItem(title: "Quit", action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
        
        updateHotkeyMenu()
        updateEngineMenu()

        // Don't assign menu to statusItem — we handle clicks manually
        setupMouseHandling()
    }
    
    func updateHotkeyMenu() {
        for item in menu.items where (1...4).contains(item.tag) {
            if let key = item.representedObject as? String {
                item.state = enabledModifiers.contains(key) ? .on : .off
            }
        }
    }

    @objc func toggleModifier(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        var mods = enabledModifiers
        if mods.contains(key) {
            // Don't allow disabling the last modifier
            if mods.count > 1 {
                mods.remove(key)
            }
        } else {
            mods.insert(key)
        }
        enabledModifiers = mods
        onModifiersChanged?(enabledModifiers)
    }
    
    func updateMicMenu() {
        speechManager.refreshMicList()
        guard let micItem = menu.item(withTag: 400), let submenu = micItem.submenu else { return }
        submenu.removeAllItems()

        let mics = speechManager.availableMics
        if mics.isEmpty {
            let noMic = NSMenuItem(title: "No microphones found", action: nil, keyEquivalent: "")
            noMic.isEnabled = false
            submenu.addItem(noMic)
        } else {
            for mic in mics {
                let item = NSMenuItem(title: mic.name, action: #selector(selectMic(_:)), keyEquivalent: "")
                item.target = self
                item.representedObject = mic.id as NSNumber
                item.state = mic.id == speechManager.selectedMicID ? .on : .off
                submenu.addItem(item)
            }
        }

        if let selected = mics.first(where: { $0.id == speechManager.selectedMicID }) {
            micItem.title = selected.name
        } else if let first = mics.first {
            micItem.title = first.name
        } else {
            micItem.title = "No Mic"
        }
    }

    @objc func selectMic(_ sender: NSMenuItem) {
        guard let deviceID = sender.representedObject as? NSNumber else { return }
        speechManager.selectMic(deviceID.uint32Value)
        updateMicMenu()
    }

    func updateLanguageMenu() {
        guard let langItem = menu.item(withTag: 500), let submenu = langItem.submenu else { return }
        submenu.removeAllItems()

        for locale in SpeechManager.supportedLocales {
            let item = NSMenuItem(title: locale.name, action: #selector(selectLanguage(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = locale.id
            item.state = locale.id == speechManager.currentLocale ? .on : .off
            submenu.addItem(item)
        }

        if let current = SpeechManager.supportedLocales.first(where: { $0.id == speechManager.currentLocale }) {
            langItem.title = current.name
        }
    }

    @objc func selectLanguage(_ sender: NSMenuItem) {
        guard let localeID = sender.representedObject as? String else { return }
        speechManager.setLocale(localeID)
        UserDefaults.standard.set(localeID, forKey: "dictationLocale")
        updateLanguageMenu()
    }
}
