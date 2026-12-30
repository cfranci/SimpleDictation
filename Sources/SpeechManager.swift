import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

class SpeechManager: NSObject, ObservableObject, SFSpeechRecognizerDelegate {
    @Published var recognizedText: String = ""
    @Published var audioLevel: Float = 0.0
    @Published var isRecording: Bool = false {
        didSet { onRecordingStateChanged?(isRecording) }
    }
    @Published var isProcessing: Bool = false {
        didSet { onProcessingStateChanged?(isProcessing) }
    }
    @Published var isAuthorized: Bool = false
    /// Set once the denied-permission Settings nudge has opened this launch.
    static var permissionNudgeShown = false
    /// True while a mic/speech requestAccess callback is outstanding.
    var authRequestInFlight = false
    @Published var availableMics: [AudioDeviceInfo] = []
    @Published var selectedMicID: AudioDeviceID = 0
    @Published var currentLocale: String = "en-US"
    @Published var engineMode: String = "apple" // "apple", "whisper-tiny", "whisper-base", "whisper-small", "whisper-medium", "distil-large-v3", "distil-large-v3-turbo", "whisper-large-v3-turbo", "whisper-large-v3-turbo-632", "moonshine-tiny"

    static let supportedLocales: [(id: String, name: String)] = [
        ("en-US", "English (US)"),
        ("en-GB", "English (UK)"),
        ("en-AU", "English (Australia)"),
        ("es-ES", "Spanish"),
        ("es-MX", "Spanish (Mexico)"),
        ("fr-FR", "French"),
        ("de-DE", "German"),
        ("it-IT", "Italian"),
        ("pt-BR", "Portuguese (Brazil)"),
        ("zh-Hans", "Chinese (Simplified)"),
        ("zh-Hant", "Chinese (Traditional)"),
        ("ja-JP", "Japanese"),
        ("ko-KR", "Korean"),
        ("hi-IN", "Hindi"),
        ("ar-SA", "Arabic"),
        ("ru-RU", "Russian"),
    ]

    var onTextRecognized: ((String) -> Void)?
    var onFallbackToApple: ((String) -> Void)?
    var onRecordingStateChanged: ((Bool) -> Void)?
    var onProcessingStateChanged: ((Bool) -> Void)?
    var incrementalMode: Bool = false  // Off by default: accumulate all, paste on stop

    /// Paste-as-you-speak. Now works in BOTH trigger modes: the incremental typer
    /// uses TextInjector (CGEventKeyboardSetUnicodeString from a private event source
    /// with empty flags), which the injection test proved types correctly even while
    /// the trigger key is physically held — so hold-to-talk no longer corrupts it.
    var incrementalActive: Bool { incrementalMode }

    /// Timestamp when recording actually started (used for short-recording guard)
    var recordingStartTime: Date?

    /// Known silence hallucinations that speech engines produce when no one speaks
    static let silenceHallucinations: Set<String> = [
        "thank you", "thanks", "thanks.", "thank you.", "thanks for watching",
        "thank you for watching", "bye", "bye.", "you", "you.", ".",
    ]

    /// Returns true if the transcript looks like a silence hallucination and should be suppressed
    func isSilenceHallucination(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Empty/whitespace only
        if trimmed.isEmpty { return true }
        // Known hallucination phrases
        if SpeechManager.silenceHallucinations.contains(trimmed.lowercased()) { return true }
        // Recording was too short (< 400ms of actual speech)
        if let start = recordingStartTime, Date().timeIntervalSince(start) < 0.4 { return true }
        return false
    }

    var hasPasted: Bool = false
    var speechRecognizer: SFSpeechRecognizer?
    var recognitionRequest: SFSpeechAudioBufferRecognitionRequest?
    var recognitionTask: SFSpeechRecognitionTask?
    var audioEngine: AVAudioEngine?
    /// Latest text from the parallel Apple caption recognizer for this take.
    var lastCaptionText = ""

    // Parallel Apple recognizer used ONLY to drive the live caption overlay when
    // the paste engine is Whisper/Moonshine (which don't stream word-by-word).
    // It reads the same mic buffers; it never types or pastes anything.
    var captionRecognizer: SFSpeechRecognizer?
    var captionRequest: SFSpeechAudioBufferRecognitionRequest?
    var captionTask: SFSpeechRecognitionTask?
    /// (text, isFinal) streamed live for captions.
    var onCaptionText: ((String, Bool) -> Void)?
    var captionsEnabled: Bool {
        UserDefaults.standard.object(forKey: "captionEnabled") as? Bool ?? true
    }

    // Whisper state — only available on macOS 14+
    var _whisperManager: AnyObject?
    var _moonshineManager: AnyObject?

    @available(macOS 14, *)
    var whisperManager: WhisperManager {
        if _whisperManager == nil { _whisperManager = WhisperManager() }
        return _whisperManager as! WhisperManager
    }

    /// Cactus Whistle on-device engine (bundled .cact, CPU-only).
    let whistleManager = WhistleManager()
    var isWhistleEngine: Bool { engineMode == "whistle" }

    @available(macOS 14, *)
    var moonshineManager: MoonshineManager {
        if _moonshineManager == nil { _moonshineManager = MoonshineManager() }
        return _moonshineManager as! MoonshineManager
    }

    var canUseWhisper: Bool {
        if #available(macOS 14, *) { return true }
        return false
    }
    var whisperSamples: [Float] = []
    /// Serial queue guarding whisperSamples. The audio tap appends on a background
    /// thread; stop reads a snapshot via sync so the final buffers can't land after
    /// the read (which dropped the tail of short utterances — "typed nothing").
    let sampleQueue = DispatchQueue(label: "com.simpledictation.samples")
    var whisperPastedCharCount: Int = 0  // chars currently on screen (including trailing space)
    var whisperPastedText: String = ""   // the exact incremental text currently on screen (for diff replace)
    var isIncrementalTranscribing = false
    var whisperTimer: Timer?
    var whisperSessionID: UInt64 = 0  // incremented each recording to discard stale results

    // Guard against overlapping Apple recognition starts
    var pendingRecognitionStart: DispatchWorkItem?
    var appleUserRequestedStop: Bool = false
    var appleAccumulatedText: String = ""
    var usingAppleFallback: Bool = false

    struct AudioDeviceInfo: Identifiable {
        let id: AudioDeviceID
        let name: String
    }

    override init() {
        super.init()
        refreshMicList()
    }

    func setLocale(_ localeID: String) {
        currentLocale = localeID
        speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: localeID))
        speechRecognizer?.delegate = self
    }

    func ensureRecognizer() {
        if speechRecognizer == nil {
            speechRecognizer = SFSpeechRecognizer(locale: Locale(identifier: currentLocale))
            speechRecognizer?.delegate = self
        }
    }

    // MARK: - Apple speech stays on this Mac

    /// Off unless the user turns it on (Settings, or
    /// `defaults write com.simpledictation.app allowServerSpeech -bool YES`).
    static let allowServerSpeechKey = "allowServerSpeech"
    static var allowServerSpeech: Bool { UserDefaults.standard.bool(forKey: allowServerSpeechKey) }

    /// Keeps Apple's recognizer on-device. The site promises "your voice never
    /// leaves your Mac"; these requests used to set
    /// `requiresOnDeviceRecognition = false`, which lets macOS send the audio
    /// to Apple whenever it prefers to. Returns false when this language has
    /// no on-device model and the user has not allowed Apple's servers, in
    /// which case the caller must not start the request.
    static func keepOnDevice(_ request: SFSpeechRecognitionRequest, recognizer: SFSpeechRecognizer) -> Bool {
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
            return true
        }
        guard allowServerSpeech else { return false }
        request.requiresOnDeviceRecognition = false
        return true
    }

    var isMoonshineEngine: Bool {
        engineMode.hasPrefix("moonshine-")
    }

    func slog(_ msg: String) { Log.write(msg) }

    // MARK: - Engine readiness

    /// Pick an engine that's ready to go at launch: keep the requested one if its
    /// model is already downloaded; otherwise fall back to any downloaded Whisper
    /// model, and finally Apple Speech (always built into macOS). The app never
    /// boots into a model that isn't on disk.
    func readyEngine(preferred: String) -> String {
        if preferred == "apple" { return "apple" }
        if preferred == "whistle" { return "whistle" }  // bundled .cact, always available
        guard #available(macOS 14, *) else { return "apple" }
        if preferred.hasPrefix("moonshine-") { return preferred }  // bundled, always available
        let model = whisperModel(for: preferred)
        if whisperManager.isModelLocal(model) { return preferred }
        if let firstLocal = whisperManager.localModels().first {
            slog("Saved engine '\(preferred)' isn't downloaded — defaulting to \(firstLocal.rawValue)")
            return firstLocal.rawValue
        }
        slog("No Whisper model downloaded — defaulting to Apple Speech")
        return "apple"
    }

    /// Delete every downloaded model except the currently-selected one.
    @available(macOS 14, *)
    func pruneModelsKeepingCurrent() {
        guard engineMode != "apple", !isMoonshineEngine else { return }
        whisperManager.pruneOtherModels(keeping: whisperModel(for: engineMode))
    }

    // MARK: - Recording Dispatch

    func startRecording() {
        slog("startRecording: engineMode=\(engineMode)")
        if isWhistleEngine { startWhistleRecording(); return }
        if #available(macOS 14, *) {
            if isMoonshineEngine {
                startMoonshineRecording()
                return
            }
            if engineMode != "apple" {
                let model = whisperModel(for: engineMode)
                if whisperManager.isModelLocal(model) || whisperManager.loadedModel == model {
                    startWhisperRecording()
                    return
                }
                // Model not ready, fall back to Apple while downloading
                slog("Whisper model \(model.rawValue) not ready, using Apple Speech as fallback")
                usingAppleFallback = true
                onFallbackToApple?(model.displayName)
                Task { let _ = await whisperManager.loadModel(model) }
                startAppleRecording()
                return
            }
        } else if engineMode != "apple" {
            slog("Whisper/Moonshine not available on this macOS, using Apple Speech")
            engineMode = "apple"
        }
        startAppleRecording()
    }

    func stopRecording() {
        // Tear down the parallel caption recognizer for every engine path.
        stopCaptionRecognizer()
        if isWhistleEngine { stopWhistleRecording(); return }
        if #available(macOS 14, *) {
            if isMoonshineEngine {
                stopMoonshineRecording()
                return
            }
            if engineMode != "apple" {
                if usingAppleFallback {
                    usingAppleFallback = false
                    stopAppleRecording()
                    return
                }
                stopWhisperRecording()
                return
            }
        }
        stopAppleRecording()
    }

    // "Send" gesture support: Return must land after the dictated text, which
    // is typed asynchronously once transcription finishes.
    var enterArmedUntil: Date?
    let enterLock = NSLock()
}
