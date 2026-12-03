import SwiftUI
import AVFoundation
import Speech
import ApplicationServices

// MARK: - Permission state

enum PermState {
    /// `expired`: it was granted on this Mac before and macOS has since dropped it.
    /// `notWorking`: macOS says granted, but the thing it is for doesn't work.
    case granted, denied, notDetermined, expired, notWorking

    var label: String {
        switch self {
        case .granted:       return "Granted and working"
        case .denied:        return "Denied"
        case .notDetermined: return "Not granted yet"
        case .expired:       return "Expired"
        case .notWorking:    return "Granted, but not working"
        }
    }
    var color: Color {
        switch self {
        case .granted:       return .green
        case .denied:        return .red
        case .notDetermined: return .secondary
        case .expired, .notWorking: return .orange
        }
    }
    var symbol: String {
        switch self {
        case .granted:       return "checkmark.circle.fill"
        case .denied:        return "xmark.circle.fill"
        case .notDetermined: return "circle.dashed"
        case .expired:       return "clock.badge.exclamationmark.fill"
        case .notWorking:    return "exclamationmark.triangle.fill"
        }
    }
}

/// Live view of the three system permissions the app needs. Accessibility has no
/// callback, so we poll; mic/speech update immediately after their request sheets.
final class PermissionsModel: ObservableObject {
    @Published var accessibility: PermState = .notDetermined
    @Published var microphone: PermState = .notDetermined
    @Published var speech: PermState = .notDetermined

    private var timer: Timer?
    private var tick = 0
    private var tapWorks = true
    private var micPresent = true
    private var speechAvailable = true

    func refresh() {
        // The "does it actually work" probes are heavier, so run them on the
        // first pass and then every fifth second.
        let deep = tick % 5 == 0
        tick += 1

        let trusted = AXIsProcessTrusted()
        if trusted, deep { tapWorks = Self.eventTapWorks() }
        accessibility = resolve("accessibility", granted: trusted, denied: false, working: tapWorks)

        let micStatus = AVCaptureDevice.authorizationStatus(for: .audio)
        if micStatus == .authorized, deep { micPresent = AVCaptureDevice.default(for: .audio) != nil }
        microphone = resolve("microphone", granted: micStatus == .authorized,
                             denied: micStatus == .denied || micStatus == .restricted, working: micPresent)

        let speechStatus = SFSpeechRecognizer.authorizationStatus()
        if speechStatus == .authorized, deep {
            let locale = Locale(identifier: UserDefaults.standard.string(forKey: "dictationLocale") ?? "en-US")
            speechAvailable = SFSpeechRecognizer(locale: locale)?.isAvailable ?? false
        }
        speech = resolve("speech", granted: speechStatus == .authorized,
                         denied: speechStatus == .denied || speechStatus == .restricted, working: speechAvailable)
    }

    /// Turns the raw answer into words: remembers a past grant so a dropped
    /// permission reads as "expired" instead of looking like a first run.
    private func resolve(_ name: String, granted: Bool, denied: Bool, working: Bool) -> PermState {
        let key = "perm.wasGranted.\(name)"
        if granted {
            UserDefaults.standard.set(true, forKey: key)
            return working ? .granted : .notWorking
        }
        if UserDefaults.standard.bool(forKey: key) { return .expired }
        return denied ? .denied : .notDetermined
    }

    /// macOS can report Accessibility as granted while still blocking key
    /// events (typically after the app is updated or re-signed).
    private static func eventTapWorks() -> Bool {
        let mask = CGEventMask(1 << CGEventType.flagsChanged.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .tailAppendEventTap,
                                           options: .defaultTap, eventsOfInterest: mask,
                                           callback: { _, _, event, _ in Unmanaged.passUnretained(event) },
                                           userInfo: nil) else { return false }
        CFMachPortInvalidate(port)
        return true
    }

    // MARK: What to tell the user

    var accessibilityNote: String? {
        switch accessibility {
        case .expired:    return "It was on before and macOS has dropped it, which happens after an app update. Remove SimpleDictation from the Accessibility list, add it again, and switch it on."
        case .notWorking: return "macOS shows it as on but is still blocking key presses. Switch SimpleDictation off and on again in the Accessibility list, then restart the app."
        default:          return nil
        }
    }
    var microphoneNote: String? {
        switch microphone {
        case .expired:    return "It was allowed before and macOS has turned it off. Allow SimpleDictation again under Privacy & Security, Microphone."
        case .denied:     return "macOS won't ask again. Allow SimpleDictation under Privacy & Security, Microphone."
        case .notWorking: return "Permission is fine, but no microphone is connected right now."
        default:          return nil
        }
    }
    var speechNote: String? {
        switch speech {
        case .expired:    return "It was allowed before and macOS has turned it off. Allow SimpleDictation again under Privacy & Security, Speech Recognition."
        case .denied:     return "macOS won't ask again. Allow SimpleDictation under Privacy & Security, Speech Recognition."
        case .notWorking: return "Permission is fine, but Siri and Dictation are switched off on this Mac, so live captions and Apple Speech can't run. Turn Siri on."
        default:          return nil
        }
    }

    func startPolling() {
        tick = 0
        refresh()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refresh()
        }
    }

    func stopPolling() {
        timer?.invalidate()
        timer = nil
    }

    var allEssentialGranted: Bool {
        accessibility == .granted && microphone == .granted
    }

    // MARK: Requests

    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openAccessibilitySettings()
    }

    func requestMicrophone() {
        // macOS only shows its prompt once; after that the switch is in Settings.
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined else {
            openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
            return
        }
        AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    func requestSpeech() {
        if speech == .notWorking {
            openSettings("x-apple.systempreferences:com.apple.Siri-Settings.extension")
            return
        }
        guard SFSpeechRecognizer.authorizationStatus() == .notDetermined else {
            openSettings("x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
            return
        }
        SFSpeechRecognizer.requestAuthorization { [weak self] _ in
            DispatchQueue.main.async { self?.refresh() }
        }
    }

    private func openSettings(_ link: String) {
        if let url = URL(string: link) { NSWorkspace.shared.open(url) }
    }

    func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Onboarding window

struct OnboardingView: View {
    @ObservedObject var store: DictationSettingsStore
    @ObservedObject var perms: PermissionsModel
    var onFinish: () -> Void

    @State private var step = 0
    @State private var showLargeModels = false
    private let titles = ["Welcome", "Permissions", "Preferences", "You're ready"]
    private var lastStep: Int { titles.count - 1 }

    var body: some View {
        VStack(spacing: 0) {
            StepHeader(index: step, titles: titles)
            Divider()

            ScrollView {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: permissions
                    case 2: preferences
                    default: ready
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(26)
            }

            Divider()
            footer
        }
        .frame(width: 560, height: 600)
        .onAppear { perms.startPolling() }
        .onDisappear { perms.stopPolling() }
    }

    // MARK: Pages

    private var welcome: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 8)
            DotPreview(store: store).frame(width: 84, height: 84)
            Text("Welcome to SimpleDictation")
                .font(.largeTitle.bold())
                .multilineTextAlignment(.center)
            Text("Click the mic icon or hold a key, speak, and your words are typed right where your cursor is.")
                .font(.title3)
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Chip(icon: "lock.fill", text: "100% on-device — your voice never leaves your Mac", tint: .green)

            VStack(alignment: .leading, spacing: 10) {
                SetupStepRow(number: 1, text: "Grant a couple of quick permissions")
                SetupStepRow(number: 2, text: "Set up your trigger keys. They are the hotkeys that start dictation, so nothing happens from the keyboard until you choose them")
                SetupStepRow(number: 3, text: "Then hold your key and speak, or just click the floating mic icon and speak")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))
            Spacer(minLength: 8)
        }
    }

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Grant permissions")
                .font(.title.bold())
            Text("SimpleDictation only works locally. Here's exactly what each one is for:")
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            PermissionRow(
                symbol: "accessibility", title: "Accessibility", tag: "Required", tint: .blue,
                why: "Types the transcribed text into your app, reads selected text, and listens for your trigger key system-wide.",
                state: perms.accessibility, note: perms.accessibilityNote,
                numberedHint: ["Click \u{201C}Open Settings\u{201D} below", "Find SimpleDictation in the list", "Flip its switch on — this screen updates itself"],
                action: { perms.requestAccessibility() }, actionLabel: "Open Settings")

            PermissionRow(
                symbol: "mic.fill", title: "Microphone", tag: "Required", tint: .pink,
                why: "Captures your speech while you hold the trigger key. Transcribed on-device, never uploaded.",
                state: perms.microphone, note: perms.microphoneNote, numberedHint: nil,
                action: { perms.requestMicrophone() }, actionLabel: "Grant")

            PermissionRow(
                symbol: "waveform", title: "Speech Recognition", tag: "Optional", tint: .purple,
                why: "Only used by the built-in Apple engine. The Whisper, Moonshine and Whistle engines don't need it.",
                state: perms.speech, note: perms.speechNote, numberedHint: nil,
                action: { perms.requestSpeech() }, actionLabel: "Grant")

            if perms.allEssentialGranted {
                Banner(icon: "checkmark.seal.fill", tint: .green,
                       text: "All set — you're good to continue.")
            } else {
                Banner(icon: "info.circle.fill", tint: .secondary,
                       text: "Accessibility and Microphone are needed to dictate. You can continue now and finish them anytime from the menu.")
            }
        }
    }

    private var preferences: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("Pick your preferences")
                .font(.title.bold())
            Text("You can change all of these later in Settings.")
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 8) {
                Text("Dictation engine").font(.callout.weight(.semibold))
                EngineChooser(store: store, showLarge: $showLargeModels)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Trigger keys").font(.callout.weight(.semibold))
                Text("Set these up first. They are how you start dictation from the keyboard. Without them, you can still click the floating mic icon and speak.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Picker("Mode", selection: $store.triggerMode) {
                    Text("Hold to talk").tag("hold")
                    Text("Hands-free").tag("toggle")
                    Text("Both").tag("both")
                }.pickerStyle(.segmented)
                Text(store.triggerMode == "both"
                     ? "Hold a key to talk, or double-tap to keep listening hands-free. Tap once to stop."
                     : store.triggerMode == "toggle"
                     ? "Double-tap to start listening. Tap once to stop, or double-tap to stop and press Return."
                     : "Hold a key to talk, release to type. Tap it twice quickly for Return.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if store.triggerMode != "hold" { DictationConflictNotice() }
                KeycapKeyboard(store: store)
                Text("Tap a key to toggle it. Highlighted keys are active.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Toggle("Show live captions while dictating", isOn: $store.captionsEnabled)
            Spacer(minLength: 0)
        }
    }

    private var ready: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 4)
            Image(systemName: perms.allEssentialGranted ? "checkmark.seal.fill" : "hand.wave.fill")
                .font(.system(size: 52))
                .foregroundStyle(perms.allEssentialGranted ? .green : .blue)
            Text(perms.allEssentialGranted ? "You're ready" : "Almost there")
                .font(.largeTitle.bold())

            VStack(alignment: .leading, spacing: 12) {
                Text("How to dictate").font(.headline)
                if store.triggerMode == "both" {
                    SetupStepRow(number: 1, text: "Hold \(triggerKeysText) and speak, then release")
                    SetupStepRow(number: 2, text: "Or double-tap it to keep listening hands-free")
                    SetupStepRow(number: 3, text: "Tap once to stop. Your words are typed at the cursor")
                } else if store.triggerMode == "toggle" {
                    SetupStepRow(number: 1, text: "Double-tap \(triggerKeysText) to start listening")
                    SetupStepRow(number: 2, text: "Speak naturally — hands-free")
                    SetupStepRow(number: 3, text: "Tap once to stop. Your words are typed at the cursor")
                } else {
                    SetupStepRow(number: 1, text: "Hold \(triggerKeysText)")
                    SetupStepRow(number: 2, text: "Speak naturally")
                    SetupStepRow(number: 3, text: "Release — your words are typed at the cursor")
                }
                Divider()
                Label("No hotkey needed: click the floating mic icon, speak, and click it again to stop.", systemImage: "mic.circle")
                    .font(.caption).foregroundStyle(.secondary)
                if store.triggerMode == "toggle" {
                    Label("Holding the key does nothing in hands-free. It has to be a quick double-tap.", systemImage: "hand.tap")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Label(store.triggerMode == "hold" ? "Tap the key twice quickly to press Return." : "While hands-free, double-tap to stop and press Return.", systemImage: "return")
                    .font(.caption).foregroundStyle(.secondary)
                Label("Right-click the floating mic any time for Settings.", systemImage: "cursorarrow.rays")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))

            VStack(alignment: .leading, spacing: 10) {
                Text("More you can do").font(.headline)
                FeatureToggle(icon: "doc.on.clipboard.fill", tint: .teal,
                              title: "Clipboard cycling",
                              desc: "Hold ⌘ and tap V repeatedly to paste older clipboard items.",
                              isOn: $store.clipboardCycling)
                FeatureToggle(icon: "speaker.slash.fill", tint: .orange,
                              title: "Pause media while dictating",
                              desc: "Auto-pause music / mute sound when you start, restore after.",
                              isOn: $store.pauseMediaEnabled)
                FeatureInfo(icon: "captions.bubble.fill", tint: .blue,
                            title: "Live captions",
                            desc: "See your words on screen as you speak.")
                FeatureInfo(icon: "cpu.fill", tint: .purple,
                            title: "Swap engines anytime",
                            desc: "Apple, Whistle, Whisper, Moonshine — switch in Settings.")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.04)))

            if !perms.allEssentialGranted {
                Banner(icon: "exclamationmark.triangle.fill", tint: .orange,
                       text: "Accessibility and Microphone aren't both granted yet — dictation won't work until they are. Reopen setup from the menu's \u{201C}Setup Assistant\u{2026}\u{201D} anytime.")
            }
            Spacer(minLength: 4)
        }
    }

    private var triggerKeysText: String {
        var keys: [String] = []
        if store.modFn { keys.append("Fn") }
        if store.modControl { keys.append("Control") }
        if store.modOption { keys.append("Option") }
        if store.modCommand { keys.append("Command") }
        if !store.customKeyName.isEmpty { keys.append(store.customKeyName) }
        if keys.isEmpty { keys = ["Fn"] }
        return keys.joined(separator: " or ")
    }

    // MARK: Footer nav

    private var footer: some View {
        HStack {
            if step > 0 {
                Button("Back") { withAnimation { step -= 1 } }
            } else {
                Button("Skip setup") { onFinish() }
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if step < lastStep {
                Button(primaryLabel) { withAnimation { step += 1 } }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            } else {
                Button("Start dictating") { onFinish() }
                    .keyboardShortcut(.defaultAction)
                    .controlSize(.large)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var primaryLabel: String {
        switch step {
        case 0: return "Get Started"
        case 1: return perms.allEssentialGranted ? "Continue" : "Continue anyway"
        default: return "Continue"
        }
    }
}

// MARK: - Small building blocks

private struct StepHeader: View {
    let index: Int
    let titles: [String]
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                ForEach(titles.indices, id: \.self) { i in
                    Capsule()
                        .fill(i <= index ? Color.accentColor : Color.secondary.opacity(0.22))
                        .frame(height: 4)
                }
            }
            HStack {
                Text("Step \(index + 1) of \(titles.count)")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(titles[index])
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 20).padding(.top, 14).padding(.bottom, 10)
    }
}

private struct SetupStepRow: View {
    let number: Int
    let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(Color.accentColor.opacity(0.15)).frame(width: 22, height: 22)
                Text("\(number)").font(.caption.bold()).foregroundStyle(Color.accentColor)
            }
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}

private struct Chip: View {
    let icon: String; let text: String; let tint: Color
    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.caption)
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .background(Capsule().fill(tint.opacity(0.12)))
    }
}

private struct Banner: View {
    let icon: String; let tint: Color; let text: String
    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: icon).foregroundStyle(tint)
            Text(text).font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.10)))
    }
}

private struct PermissionRow: View {
    let symbol: String
    let title: String
    let tag: String
    let tint: Color
    let why: String
    let state: PermState
    var note: String? = nil
    let numberedHint: [String]?
    let action: () -> Void
    let actionLabel: String

    private var granted: Bool { state == .granted }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 22))
                    .foregroundStyle(granted ? .green : tint)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(title).font(.headline)
                        TagPill(text: tag, required: tag == "Required")
                        Spacer(minLength: 0)
                        Image(systemName: state.symbol).foregroundStyle(state.color)
                        Text(state.label).font(.caption).foregroundStyle(state.color)
                    }
                    Text(why).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let note {
                        Text(note).font(.caption).foregroundStyle(state.color)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                if !granted {
                    Button(state == .notDetermined ? actionLabel : "Fix", action: action)
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                }
            }
            if !granted, let hint = numberedHint {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(hint.indices, id: \.self) { i in
                        Text("\(i + 1).  \(hint[i])")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 42)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8)
            .fill(granted ? Color.green.opacity(0.08) : Color.primary.opacity(0.04)))
    }
}

/// The same three permissions, compact, for the General page in Settings.
struct PermissionStatusList: View {
    @StateObject private var perms = PermissionsModel()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("PERMISSIONS").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            row("accessibility", "Accessibility", perms.accessibility, perms.accessibilityNote) { perms.requestAccessibility() }
            row("mic.fill", "Microphone", perms.microphone, perms.microphoneNote) { perms.requestMicrophone() }
            row("waveform", "Speech Recognition", perms.speech, perms.speechNote) { perms.requestSpeech() }
        }
        .onAppear { perms.startPolling() }
        .onDisappear { perms.stopPolling() }
    }

    private func row(_ symbol: String, _ title: String, _ state: PermState, _ note: String?,
                     action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(title).font(.callout)
                    Image(systemName: state.symbol).foregroundStyle(state.color).font(.caption)
                    Text(state.label).font(.caption).foregroundStyle(state.color)
                }
                if let note {
                    Text(note).font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            if state != .granted {
                Button(state == .notDetermined ? "Grant" : "Fix", action: action).controlSize(.small)
            }
        }
    }
}

private struct TagPill: View {
    let text: String; let required: Bool
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 9, weight: .bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(Capsule().fill((required ? Color.orange : Color.secondary).opacity(0.18)))
            .foregroundStyle(required ? Color.orange : Color.secondary)
    }
}

// MARK: - Engine chooser (recommended + hidden big models)

struct EngineChooser: View {
    @ObservedObject var store: DictationSettingsStore
    @Binding var showLarge: Bool

    var body: some View {
        VStack(spacing: 6) {
            ForEach(EngineCatalog.everyday, id: \.id) { row($0) }

            Button {
                withAnimation { showLarge.toggle() }
            } label: {
                HStack {
                    Image(systemName: showLarge ? "chevron.down" : "chevron.right")
                    Text(showLarge ? "Hide large models" : "Show large models (big downloads)")
                    Spacer()
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.vertical, 4)
            }
            .buttonStyle(.plain)

            if showLarge {
                ForEach(EngineCatalog.largeModels, id: \.id) { row($0) }
            }
        }
    }

    private func row(_ engine: EngineCatalog.Engine) -> some View {
        let selected = store.engine == engine.id
        return Button {
            store.engine = engine.id
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(engine.title).font(.callout.weight(.medium))
                        if engine.recommended { EngineBadge(text: "Recommended", tint: .green) }
                        if engine.large { EngineBadge(text: "Large", tint: .orange) }
                    }
                    if selected {
                        Text(engine.blurb).font(.caption2).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(selected ? Color.accentColor.opacity(0.12) : Color.primary.opacity(0.03)))
            .overlay(RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? Color.accentColor.opacity(0.5) : Color.clear, lineWidth: 1))
        }
        .buttonStyle(.plain)
    }
}

struct EngineBadge: View {
    let text: String; let tint: Color
    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 8, weight: .bold))
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Capsule().fill(tint.opacity(0.18)))
            .foregroundStyle(tint)
    }
}

// MARK: - Visual trigger-key keyboard

struct KeycapKeyboard: View {
    @ObservedObject var store: DictationSettingsStore
    var body: some View {
        VStack(spacing: 10) {
            // The Mac keys always stay as they are.
            HStack(spacing: 10) {
                Keycap(symbol: "🌐", name: "Fn", active: store.modFn) { store.modFn.toggle() }
                Keycap(symbol: "⌃", name: "Control", active: store.modControl) { store.modControl.toggle() }
                Keycap(symbol: "⌥", name: "Option", active: store.modOption) { store.modOption.toggle() }
                Keycap(symbol: "⌘", name: "Command", active: store.modCommand) { store.modCommand.toggle() }
            }
            CustomKeyRow(store: store)
            Toggle("I also use a Windows keyboard", isOn: $store.pcKeyboard).font(.callout)
            if store.pcKeyboard {
                // An extra row, not a relabel: Win is the same key as Command to macOS.
                HStack(spacing: 10) {
                    Keycap(symbol: "⊞", name: "Win", active: store.modCommand) { store.modCommand.toggle() }
                    Text("The Windows key. macOS treats it as ⌘ Command, so the two switch together. Alt is ⌥ Option and Ctrl is ⌃ Control. A Windows keyboard has no Fn trigger.")
                        .font(.caption2).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Record one extra trigger key of the user's own choosing.
struct CustomKeyRow: View {
    @ObservedObject var store: DictationSettingsStore
    @State private var recording = false
    @State private var monitor: Any?

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                if !store.customKeyName.isEmpty {
                    Text(store.customKeyName)
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 10).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(Color.accentColor))
                        .foregroundStyle(.white)
                    Button { stop(); store.setCustomKey(code: nil, name: "") } label: {
                        Image(systemName: "xmark.circle.fill")
                    }.buttonStyle(.plain).foregroundStyle(.secondary).help("Remove the custom key")
                }
                Button(recording ? "Press a key… (Esc to cancel)"
                                 : (store.customKeyName.isEmpty ? "Add a custom key…" : "Change")) {
                    recording ? stop() : start()
                }
            }
            if recording || !store.customKeyName.isEmpty {
                Text("Works like the keys above. A normal key such as F13 stops doing its usual job while it is your trigger.")
                    .font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onDisappear { stop() }
    }

    private func start() {
        recording = true
        CustomTriggerKey.shared.paused = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            let code = Int(event.keyCode)
            if event.type == .keyDown {
                if code == 53 { stop(); return nil }          // Esc cancels
                store.setCustomKey(code: code, name: CustomTriggerKey.displayName(
                    keyCode: code, characters: event.charactersIgnoringModifiers))
                stop()
                return nil
            }
            // A modifier: take it on the press, not the release.
            guard CustomTriggerKey.isModifier(code),
                  !event.modifierFlags.intersection([.command, .option, .control, .shift, .function, .capsLock]).isEmpty
            else { return event }
            store.setCustomKey(code: code, name: CustomTriggerKey.displayName(keyCode: code, characters: nil))
            stop()
            return event
        }
    }

    private func stop() {
        if let m = monitor { NSEvent.removeMonitor(m) }
        monitor = nil
        recording = false
        CustomTriggerKey.shared.paused = false
    }
}

private struct Keycap: View {
    let symbol: String
    let name: String
    let active: Bool
    var dimmed: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Text(symbol).font(.title3)
                Text(name).font(.system(size: 10, weight: .medium))
            }
            .frame(width: 74, height: 54)
            .background(RoundedRectangle(cornerRadius: 9)
                .fill(active ? Color.accentColor : Color.secondary.opacity(0.12)))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .stroke(Color.primary.opacity(active ? 0 : 0.12), lineWidth: 1))
            .foregroundStyle(active ? Color.white : .primary)
            .opacity(dimmed ? 0.5 : 1)
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Feature cards (last page)

private struct FeatureToggle: View {
    let icon: String; let tint: Color; let title: String; let desc: String
    @Binding var isOn: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(desc).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Toggle("", isOn: $isOn).labelsHidden()
        }
    }
}

private struct FeatureInfo: View {
    let icon: String; let tint: Color; let title: String; let desc: String
    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.callout.weight(.medium))
                Text(desc).font(.caption2).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
    }
}

/// Owns the single onboarding window instance.
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()
    private var window: NSWindow?
    private let perms = PermissionsModel()

    static let completedKey = "hasCompletedOnboarding"

    func showIfFirstRun() {
        guard !UserDefaults.standard.bool(forKey: Self.completedKey) else { return }
        show()
    }

    func show() {
        if window == nil {
            let view = OnboardingView(store: .shared, perms: perms, onFinish: { [weak self] in
                UserDefaults.standard.set(true, forKey: Self.completedKey)
                self?.window?.close()
                self?.window = nil
            })
            let host = NSHostingController(rootView: view)
            let win = NSWindow(contentViewController: host)
            win.title = "Welcome to SimpleDictation"
            win.styleMask = [.titled, .closable]
            win.isReleasedWhenClosed = false
            window = win
        }
        if let win = window { placeWindowOnActiveScreen(win, fallbackSize: NSSize(width: 560, height: 600)) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
