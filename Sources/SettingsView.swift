import SwiftUI
import CoreAudio


/// One small tile in a picker row: just the shape, with a ring when chosen.
private struct PickTile<Content: View>: View {
    let selected: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        Button(action: action) {
            content()
                .frame(width: 28, height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(selected ? 0.14 : 0.05)))
                .overlay(RoundedRectangle(cornerRadius: 7)
                    .stroke(selected ? Color.accentColor : .clear, lineWidth: 2))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
    }
}

/// Indicator colours as little dots instead of a list of names.
struct SwatchPicker: View {
    @ObservedObject var store: DictationSettingsStore

    var body: some View {
        HStack(spacing: 6) {
            Text("Color").frame(width: 52, alignment: .leading)
            ForEach(DotStyle.allCases, id: \.self) { style in
                PickTile(selected: store.dotStyle == style, help: style.title, action: { store.dotStyle = style }) {
                    let tones = DotEffect.colors(style: style, phase: style == .rainbow ? 0.6 : 1.2,
                                                 customHue: DotSettings.customHue)
                    Circle()
                        .fill(style == .rainbow
                              ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red],
                                                              center: .center))
                              : AnyShapeStyle(LinearGradient(colors: [Color(tones.0), Color(tones.1)],
                                                             startPoint: .top, endPoint: .bottom)))
                        .frame(width: 18, height: 18)
                }
            }
            Spacer(minLength: 0)
        }
    }
}

/// What sits in the middle of the indicator: a row of small shapes, and
/// emoji only once they are switched on.
struct SymbolPicker: View {
    @ObservedObject var store: DictationSettingsStore
    private static let quickEmoji = ["🎙️", "🔥", "⚡️", "👻", "🎃", "🤖", "💬", "🦊", "🌈", "💀"]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Shape").frame(width: 52, alignment: .leading)
                ForEach(DotSymbol.shapes, id: \.self) { symbol in
                    PickTile(selected: store.dotSymbol == symbol, help: symbol.title,
                             action: { store.dotSymbol = symbol }) {
                        Image(systemName: symbol.systemName ?? "circle")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(symbol == .none ? .secondary : .primary)
                    }
                }
                Spacer(minLength: 0)
            }
            Toggle("Let me use an emoji instead", isOn: $store.allowEmoji).font(.callout)
            if store.allowEmoji {
                HStack(spacing: 6) {
                    Text("Emoji").frame(width: 52, alignment: .leading)
                    ForEach(Self.quickEmoji, id: \.self) { emoji in
                        PickTile(selected: store.dotSymbol == .emoji && store.dotEmoji == emoji, help: emoji,
                                 action: { pick(emoji) }) {
                            Text(emoji).font(.system(size: 15))
                        }
                    }
                    TextField("Any", text: Binding(
                        get: { Self.quickEmoji.contains(store.dotEmoji) ? "" : store.dotEmoji },
                        set: { typed in
                            // Keep only the last thing typed, so it is always one emoji.
                            if let last = typed.last { pick(String(last)) }
                        }))
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.center)
                        .frame(width: 44)
                        .help("Type or paste any emoji (Control-Command-Space opens the emoji picker).")
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func pick(_ emoji: String) {
        store.dotEmoji = emoji
        store.dotSymbol = .emoji
    }
}

/// Hosts the real floating-indicator view, so the preview is drawn by the exact
/// code that draws the indicator on screen: ring, mic glyph, opacity and all.
struct IndicatorPreview: NSViewRepresentable {
    var recording: Bool
    var phase: CGFloat
    var level: CGFloat

    func makeNSView(context: Context) -> MicPillView { MicPillView(frame: .zero) }

    func updateNSView(_ view: MicPillView, context: Context) {
        view.isRecording = recording
        view.effectPhase = phase
        view.audioLevel = recording ? level : 0
        view.needsDisplay = true
    }
}

// MARK: - Stepped settings (one major setting per page)

enum SettingPageID: String, CaseIterable, Identifiable {
    case general
    case engine, microphone, language
    case triggerMode, triggerKeys
    case indicator, captions
    case cleanup, dictionary, characters
    case incremental, clipboard, media, callMute
    case license

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:      return "General"
        case .engine:       return "Engine"
        case .microphone:   return "Microphone"
        case .language:     return "Language"
        case .triggerMode:  return "Trigger mode"
        case .triggerKeys:  return "Trigger keys"
        case .indicator:    return "Indicator"
        case .captions:     return "Captions"
        case .cleanup:      return "Cleanup"
        case .dictionary:   return "Dictionary"
        case .characters:   return "Characters"
        case .incremental:  return "Paste as you speak"
        case .clipboard:    return "Clipboard cycling"
        case .media:        return "Pause media"
        case .callMute:     return "Mute on calls"
        case .license:      return "License"
        }
    }

    var icon: String {
        switch self {
        case .general:      return "power"
        case .engine:       return "cpu"
        case .microphone:   return "mic.fill"
        case .language:     return "globe"
        case .triggerMode:  return "hand.tap.fill"
        case .triggerKeys:  return "keyboard"
        case .indicator:    return "circle.hexagongrid.fill"
        case .captions:     return "captions.bubble.fill"
        case .cleanup:      return "wand.and.stars"
        case .dictionary:   return "character.book.closed.fill"
        case .characters:   return "textformat.abc.dottedunderline"
        case .incremental:  return "text.cursor"
        case .clipboard:    return "doc.on.clipboard.fill"
        case .media:        return "speaker.slash.fill"
        case .callMute:     return "mic.slash.fill"
        case .license:      return "key.fill"
        }
    }
}

/// A selectable, explained option row (radio-style) for one-of-N choices.
struct OptionCard: View {
    let title: String
    let description: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.callout.weight(.medium))
                    Text(description).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A clean, centered page that explains and hosts exactly one setting.
struct SettingPage<Content: View>: View {
    let icon: String
    let title: String
    let subtitle: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 20)
            Image(systemName: icon)
                .font(.system(size: 40, weight: .regular))
                .foregroundStyle(Color.accentColor)
            Text(title).font(.system(size: 26, weight: .bold))
                .multilineTextAlignment(.center)
            Text(subtitle)
                .font(.callout).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 440)
                .fixedSize(horizontal: false, vertical: true)
            content
                .frame(maxWidth: 460)
                .padding(.top, 8)
            Spacer(minLength: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.horizontal, 36)
    }
}

struct SettingsView: View {
    @ObservedObject var store: DictationSettingsStore
    @State private var selection: SettingPageID? = .general
    @State private var showLargeModels = false

    private let order = SettingPageID.allCases
    private let groups: [(String, [SettingPageID])] = [
        ("App", [.general]),
        ("Recognition", [.engine, .microphone, .language]),
        ("Input", [.triggerMode, .triggerKeys]),
        ("Feedback", [.indicator, .captions]),
        ("Writing", [.cleanup, .dictionary, .characters]),
        ("Extras", [.incremental, .clipboard, .media, .callMute]),
        ("Purchase", [.license]),
    ]

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider()
            VStack(spacing: 0) {
                page(selection ?? .general)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Divider()
                stepBar
            }
        }
        .frame(width: 780, height: 560)
        .onAppear { store.speechManager?.refreshMicList(); store.syncFromMenu() }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.syncFromMenu() }
        .onReceive(store.$requestedPage) { page in
            if let page { selection = page; store.requestedPage = nil }
        }
    }

    private var sidebar: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(groups, id: \.0) { group in
                    Text(group.0.uppercased())
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 2)
                    ForEach(group.1) { id in sidebarRow(id) }
                }
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 208)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func sidebarRow(_ id: SettingPageID) -> some View {
        let isSel = (selection ?? .general) == id
        return Button { selection = id } label: {
            HStack(spacing: 9) {
                Image(systemName: id.icon)
                    .frame(width: 18)
                    .foregroundStyle(isSel ? Color.accentColor : .secondary)
                Text(id.title)
                    .foregroundStyle(.primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(isSel ? Color.accentColor.opacity(0.20) : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focusable(false)
        .padding(.horizontal, 8)
    }

    private var stepBar: some View {
        let sel = selection ?? .general
        let idx = order.firstIndex(of: sel) ?? 0
        return HStack {
            Button { if idx > 0 { selection = order[idx - 1] } } label: {
                Label("Previous", systemImage: "chevron.left")
            }.disabled(idx == 0)
            Spacer()
            Text("\(idx + 1) of \(order.count)").font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button { if idx < order.count - 1 { selection = order[idx + 1] } } label: {
                Label("Next", systemImage: "chevron.right").labelStyle(.titleAndIcon)
            }.disabled(idx == order.count - 1)
        }
        .padding(.horizontal, 20).padding(.vertical, 12)
    }

    @ViewBuilder
    private func page(_ id: SettingPageID) -> some View {
        switch id {
        case .general:
            SettingPage(icon: id.icon, title: "General",
                        subtitle: "Turn dictation on or off, and see at a glance whether each permission is actually working.") {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Toggle(isOn: $store.appEnabled) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Dictation is on")
                                Text("When off, the trigger keys do nothing until you turn it back on.")
                                    .font(.caption2).foregroundStyle(.secondary)
                            }
                        }.toggleStyle(.switch)
                        Divider()
                        PermissionStatusList()
                        Divider()
                        Text("MENU BAR ICON").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        Toggle(isOn: $store.showMenuBarIcon) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Show the menu bar icon")
                                Text("Hide it to keep the menu bar clear. The floating mic keeps working, and right-clicking it opens the same menu.")
                                    .font(.caption2).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }.toggleStyle(.switch)
                        HStack(spacing: 8) {
                            Button("Reset menu bar icon") { store.statusBar?.resetMenuBarIcon(); store.syncFromMenu() }
                                .help("Puts the icon back if macOS dropped it from a crowded menu bar.")
                            Button("Setup assistant…") { OnboardingWindowController.shared.show() }
                            Button("Restart app") { store.statusBar?.restartApp() }
                        }
                    }
                    .padding(.trailing, 6)
                }.frame(maxHeight: 340)
            }
        case .characters:
            SettingPage(icon: id.icon, title: "Characters",
                        subtitle: "Advanced. Choose which characters dictation is allowed to type. Turn one off and it is left out of everything you dictate.") {
                CharacterRulesEditor(rules: $store.characters)
            }
        case .engine:
            SettingPage(icon: id.icon, title: "Dictation engine",
                        subtitle: "The on-device model that turns your voice into text. Your audio never leaves your Mac.") {
                VStack(spacing: 10) {
                    ScrollView { EngineChooser(store: store, showLarge: $showLargeModels) }
                        .frame(maxHeight: 300)
                    if #available(macOS 14, *) {
                        Toggle("Keep only the selected model (reclaim disk)", isOn: $store.keepOnlyModel)
                            .font(.callout)
                    }
                }
            }
        case .microphone:
            SettingPage(icon: id.icon, title: "Microphone",
                        subtitle: "Choose which microphone to listen to while you dictate.") {
                HStack {
                    Picker("", selection: $store.micID) {
                        if store.mics.isEmpty { Text("No microphones found").tag(AudioDeviceID(0)) }
                        ForEach(store.mics) { Text($0.name).tag($0.id) }
                    }.labelsHidden()
                    Button { store.speechManager?.refreshMicList(); store.objectWillChange.send() } label: {
                        Image(systemName: "arrow.clockwise")
                    }.help("Refresh microphone list")
                }
            }
        case .language:
            SettingPage(icon: id.icon, title: "Language",
                        subtitle: "The language you'll speak in.") {
                Picker("", selection: $store.locale) {
                    ForEach(SpeechManager.supportedLocales.indices, id: \.self) { i in
                        Text(SpeechManager.supportedLocales[i].name).tag(SpeechManager.supportedLocales[i].id)
                    }
                }.labelsHidden()
            }
        case .triggerMode:
            SettingPage(icon: id.icon, title: "Trigger mode",
                        subtitle: "How you start and stop dictation.") {
                VStack(spacing: 8) {
                    OptionCard(title: "Hold to talk",
                               description: "Hold a trigger key while you speak, release to type. Tap it twice quickly for Return.",
                               selected: store.triggerMode == "hold") { store.triggerMode = "hold" }
                    OptionCard(title: "Hands-free",
                               description: "Double-tap a trigger key to start listening. Tap once to stop, or double-tap to stop and press Return. Holding the key does nothing here, and using it in a shortcut like ⌘C doesn't count as a tap.",
                               selected: store.triggerMode == "toggle") { store.triggerMode = "toggle" }
                    OptionCard(title: "Both",
                               description: "Hold to talk like always, or double-tap to keep listening hands-free. While hands-free, tap once to stop or double-tap to stop and press Return. Double-tap for Return on its own isn't available here.",
                               selected: store.triggerMode == "both") { store.triggerMode = "both" }
                    if store.triggerMode != "hold" { DictationConflictNotice() }
                }
            }
        case .triggerKeys:
            SettingPage(icon: id.icon, title: "Trigger keys",
                        subtitle: "Tap a key to turn it on or off. Highlighted keys start dictation. At least one trigger stays on.") {
                ScrollView { KeycapKeyboard(store: store) }.frame(maxHeight: 320)
            }
        case .indicator:
            SettingPage(icon: id.icon, title: "Recording indicator",
                        subtitle: "How the floating mic looks while you dictate.") {
                ScrollView {
                    VStack(spacing: 12) {
                        // A mid-grey backdrop stands in for whatever is on screen, so
                        // faint idle settings are still visible while adjusting them.
                        HStack(spacing: 28) {
                            VStack(spacing: 2) {
                                DotPreview(store: store, recording: true).frame(width: 78, height: 78)
                                Text("Recording").font(.caption2).foregroundStyle(.white.opacity(0.85))
                            }
                            VStack(spacing: 2) {
                                DotPreview(store: store, recording: false).frame(width: 78, height: 78)
                                Text("Idle").font(.caption2).foregroundStyle(.white.opacity(0.85))
                            }
                        }
                        .padding(.horizontal, 26).padding(.vertical, 8)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.5)))
                        SwatchPicker(store: store)
                        SymbolPicker(store: store)
                        ColorPicker("Your own color", selection: $store.customColor, supportsOpacity: false)
                            .help("Picking a color switches the style to Custom.")
                        HStack {
                            Text(String(format: "Speed %.1f×", store.dotSpeed))
                            Slider(value: $store.dotSpeed, in: DotSettings.speedRange)
                        }
                        HStack { Text("While recording \(Int(store.dotOpacity * 100))%"); Slider(value: $store.dotOpacity, in: 0.2...1) }
                        HStack { Text("When idle \(Int(store.idleOpacity * 100))%"); Slider(value: $store.idleOpacity, in: 0...1) }
                        HStack { Text("Size \(Int(store.iconSize))px"); Slider(value: $store.iconSize, in: 24...80, step: 2) }
                        HStack(spacing: 14) {
                            Toggle("Wave", isOn: $store.motionWave)
                            Toggle("Spin", isOn: $store.motionSpin)
                            Toggle("Ripple", isOn: $store.motionRipple)
                            Toggle("Breathe", isOn: $store.motionBreathe)
                        }.toggleStyle(.checkbox).font(.caption)
                    }
                }.frame(maxHeight: 330)
            }
        case .captions:
            SettingPage(icon: id.icon, title: "Live captions",
                        subtitle: "See your words on screen as you speak.") {
                ScrollView {
                    VStack(spacing: 12) {
                        Toggle("Show live captions", isOn: $store.captionsEnabled)
                        if store.captionsEnabled {
                            Picker("Position", selection: $store.position) {
                                Text("Top").tag("top"); Text("Bottom").tag("bottom")
                            }.pickerStyle(.segmented)
                            Picker("Alignment", selection: $store.alignment) {
                                Text("Left").tag("left"); Text("Center").tag("center"); Text("Right").tag("right")
                            }.pickerStyle(.segmented)
                            HStack { Text("Size \(Int(store.fontSize))"); Slider(value: $store.fontSize, in: 14...72) }
                            ColorPicker("Color", selection: $store.textColor, supportsOpacity: false)
                            HStack { Text("Opacity"); Slider(value: $store.textOpacity, in: 0.2...1) }
                            Toggle("Background box", isOn: $store.showBackground)
                            if store.showBackground {
                                HStack { Text("Box opacity"); Slider(value: $store.backgroundOpacity, in: 0...1) }
                            }
                            Toggle("Window shadow", isOn: $store.showWindowShadow)
                        }
                    }
                }.frame(maxHeight: 330)
            }
        case .cleanup:
            SettingPage(icon: id.icon, title: "Cleanup",
                        subtitle: "Tidy what you said before it is typed. Everything runs on your Mac.") {
                VStack(alignment: .leading, spacing: 14) {
                    Toggle(isOn: $store.cleanupEnabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Remove filler words")
                            Text("Drops um and uh, repeated words like \"the the\", and anything before \"scratch that\". English only.")
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.toggleStyle(.switch)
                    Toggle(isOn: $store.aiPolish) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Polish with Apple Intelligence (beta)")
                            Text(AIPolish.isAvailable
                                 ? "Fixes punctuation and self-corrections with Apple's on-device model. Adds about a second after you finish, and does not run with Paste as you speak."
                                 : "Needs macOS 26 or later with Apple Intelligence turned on.")
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.toggleStyle(.switch).disabled(!AIPolish.isAvailable)
                    Toggle(isOn: $store.allowServerSpeech) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Allow Apple's servers for Apple Speech")
                            Text("Off, your voice never leaves this Mac. Turn on only if the Apple Speech engine or live captions have no on-device model for your language.")
                                .font(.caption2).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }.toggleStyle(.switch)
                }
            }
        case .dictionary:
            SettingPage(icon: id.icon, title: "Dictionary",
                        subtitle: "Teach it your names and terms. Leave the first box empty to add a word it should simply recognize.") {
                VStack(spacing: 8) {
                    if store.dictionary.isEmpty {
                        Text("No words yet. Add a name it keeps getting wrong.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach($store.dictionary) { $entry in
                                HStack(spacing: 6) {
                                    TextField("When it hears", text: $entry.heard)
                                    Image(systemName: "arrow.right").foregroundStyle(.secondary)
                                    TextField("Write", text: $entry.write)
                                    Button {
                                        store.dictionary.removeAll { $0.id == entry.id }
                                    } label: { Image(systemName: "minus.circle") }
                                        .buttonStyle(.plain).foregroundStyle(.secondary)
                                        .help("Remove this word")
                                }
                                .textFieldStyle(.roundedBorder)
                            }
                        }
                    }.frame(maxHeight: 230)
                    Button {
                        store.dictionary.append(DictionaryEntry(heard: "", write: ""))
                    } label: { Label("Add word", systemImage: "plus") }
                }
            }
        case .incremental:
            SettingPage(icon: id.icon, title: "Paste as you speak",
                        subtitle: "Type words as you talk (updating every few seconds) instead of all at once when you finish. Works in either trigger mode.") {
                Toggle("Paste as you speak", isOn: $store.incrementalMode).toggleStyle(.switch)
            }
        case .clipboard:
            SettingPage(icon: id.icon, title: "Clipboard cycling",
                        subtitle: "After you paste, hold ⌘ and tap V again to cycle back through earlier clipboard items.") {
                VStack(spacing: 12) {
                    Toggle("Enable clipboard cycling", isOn: $store.clipboardCycling).toggleStyle(.switch)
                    ClipboardHistoryList(store: store)
                }
            }
        case .license:
            SettingPage(icon: id.icon, title: "License",
                        subtitle: "One payment of $4.20 unlocks every engine. No subscription. Polar emails the key after checkout.") {
                LicensePage()
            }
        case .callMute:
            SettingPage(icon: id.icon, title: "Mute on calls",
                        subtitle: "Mutes you on a call while you dictate, so the people on it don't hear you, then unmutes you when you finish.") {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle(isOn: $store.muteCalls) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Mute my call while I dictate")
                            Text("Off means SimpleDictation never touches your call.")
                                .font(.caption2).foregroundStyle(.secondary)
                        }
                    }.toggleStyle(.switch)
                    Text("It presses the call app's own mute button for you, and only unmutes a call it muted. If you were already muted, you stay muted. The first dictation in a call can take a second to find the button, so a word or two may get through.")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Looks in: Slack, Zoom, Teams, Discord, FaceTime, Webex, WhatsApp, and Meet in the front tab of Chrome, Brave, Edge, Arc or Safari.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        case .media:
            SettingPage(icon: id.icon, title: "Pause media",
                        subtitle: "Pause your music or mute all sound while you dictate, then restore it after.") {
                VStack(spacing: 12) {
                    Toggle("Pause media / mute sound while dictating", isOn: $store.pauseMediaEnabled)
                    if store.pauseMediaEnabled {
                        Picker("Method", selection: $store.pauseMethod) {
                            Text("Pause media players").tag("pauseApps")
                            Text("Mute all sound").tag("muteSystem")
                        }.pickerStyle(.segmented)
                        if store.pauseMethod == "pauseApps" {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(MediaController.commonApps + store.pausedApps.subtracting(MediaController.commonApps).sorted(), id: \.self) { app in
                                    Toggle(app, isOn: Binding(
                                        get: { store.pausedApps.contains(app) },
                                        set: { on in
                                            if on { store.pausedApps.insert(app) } else { store.pausedApps.remove(app) }
                                        }))
                                }
                                Button {
                                    store.statusBar?.addPauseApp()
                                    store.syncFromMenu()
                                } label: { Label("Add app…", systemImage: "plus") }
                                    .padding(.top, 4)
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
        }
    }
}

/// The clipboard items cycling steps through, newest first. Click one to put
/// it back on the clipboard. Refreshes every second while the page is open.
struct ClipboardHistoryList: View {
    @ObservedObject var store: DictationSettingsStore
    @State private var copied: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let items = store.statusBar?.clipboardHistory ?? []
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("HISTORY").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Clear") { store.statusBar?.clearClipboardHistory(); copied = nil }
                        .controlSize(.small).disabled(items.isEmpty)
                }
                if items.isEmpty {
                    Text("Nothing yet. Copy something and it shows up here.")
                        .font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    ScrollView {
                        VStack(spacing: 4) {
                            ForEach(Array(items.enumerated()), id: \.offset) { i, text in
                                Button {
                                    store.statusBar?.copyHistoryItem(text)
                                    copied = text
                                } label: {
                                    HStack(spacing: 8) {
                                        Text("\(i + 1)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                                            .frame(width: 16, alignment: .trailing)
                                        Text(StatusBarController.clipboardPreview(text, length: 58))
                                            .font(.callout).lineLimit(1).truncationMode(.middle)
                                        Spacer(minLength: 0)
                                        if copied == text {
                                            Text("Copied").font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 5)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.05)))
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(text)
                            }
                        }
                    }.frame(maxHeight: 220)
                }
            }
        }
    }
}

/// The Characters page: one switch per character family plus a live example.
struct CharacterRulesEditor: View {
    @Binding var rules: CharacterRules

    private static let sample = "Wait, really? Yes! It costs $5 (about 10%) \u{2014} see \u{201C}the note\u{201D}: it\u{2019}s done."

    private var rows: [(String, String, WritableKeyPath<CharacterRules, Bool>)] {
        [
            ("Periods", ".", \.periods),
            ("Commas", ",", \.commas),
            ("Question marks", "?", \.questionMarks),
            ("Exclamation marks", "!", \.exclamationMarks),
            ("Colons and semicolons", ":  ;", \.colons),
            ("Quotation marks", "\u{201C} \u{201D}", \.quotes),
            ("Dashes and ellipses", "\u{2014}  \u{2026}", \.dashes),
            ("Parentheses and brackets", "( )  [ ]", \.brackets),
            ("Symbols", "$ % & @ # + = /", \.symbols),
            ("Capital letters", "Aa", \.capitals),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                      alignment: .leading, spacing: 7) {
                ForEach(rows, id: \.0) { row in
                    Toggle(isOn: binding(row.2)) {
                        HStack(spacing: 6) {
                            Text(row.0)
                            Text(row.1).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }.toggleStyle(.checkbox)
                }
            }
            Toggle("Period at the very end of what you said", isOn: binding(\.finalPeriod))
                .toggleStyle(.checkbox)
                .disabled(!rules.periods)
                .help("Turn off for chat-style messages that don't end with a period.")
            VStack(alignment: .leading, spacing: 4) {
                Text("EXAMPLE").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                Text(TextPolish.applyCharacters(Self.sample, rules: rules))
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05)))
            HStack {
                Text("Numbers, apostrophes inside words (don\u{2019}t) and hyphenated words are always kept.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Reset") { rules = CharacterRules() }.disabled(rules == CharacterRules())
            }
        }
    }

    private func binding(_ path: WritableKeyPath<CharacterRules, Bool>) -> Binding<Bool> {
        Binding(get: { rules[keyPath: path] }, set: { rules[keyPath: path] = $0 })
    }
}

/// Places a window centered on the screen that currently has the mouse cursor,
/// clamped to its visible area — so it never opens off-screen or on an inactive
/// display (NSWindow.center() can land on the wrong screen in multi-monitor setups).
func placeWindowOnActiveScreen(_ win: NSWindow, fallbackSize: NSSize) {
    var size = win.frame.size
    if size.width < 100 || size.height < 100 { size = fallbackSize }
    let mouse = NSEvent.mouseLocation
    let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) }
        ?? NSScreen.main ?? NSScreen.screens.first
    guard let vf = screen?.visibleFrame else { win.center(); return }
    let x = vf.midX - size.width / 2
    let y = vf.midY - size.height / 2
    win.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
}

/// Owns the settings NSWindow so it survives and reuses a single instance.
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(page: SettingPageID) {
        DictationSettingsStore.shared.requestedPage = page
        show()
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(store: .shared))
            let win = NSWindow(contentViewController: host)
            win.title = "SimpleDictation Settings"
            win.styleMask = [.titled, .closable, .miniaturizable]
            win.isReleasedWhenClosed = false
            window = win
        }
        if let win = window { placeWindowOnActiveScreen(win, fallbackSize: NSSize(width: 780, height: 592)) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
