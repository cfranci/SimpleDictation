import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    // MARK: - Whisper Recording

    func whisperModel(for mode: String) -> WhisperManager.Model {
        switch mode {
        case "whisper-tiny": return .tiny
        case "whisper-base": return .base
        case "whisper-small": return .small
        case "whisper-medium": return .medium
        case "distil-large-v3": return .distilLargeV3
        case "distil-large-v3-turbo": return .distilLargeV3Turbo
        case "whisper-large-v3-turbo": return .largev3Turbo
        case "whisper-large-v3-turbo-632": return .largev3TurboCompressed
        default: return .base
        }
    }

    var whisperLanguageCode: String {
        return String(currentLocale.prefix(2))
    }

    /// Whistle only knows these languages; anything else must be auto-detected.
    var whistleLanguageCode: String? {
        let code = whisperLanguageCode
        return ["en", "de", "fr", "es", "it", "nl", "pl"].contains(code) ? code : nil
    }

    func preloadWhisperModel() {
        guard #available(macOS 14, *) else { return }
        // Only a Whisper engine needs a Whisper model. Whistle is bundled, and
        // Apple Speech has none, so neither should fetch or load Whisper Base.
        guard engineMode != "apple", !isWhistleEngine, !isMoonshineEngine else { return }
        let model = whisperModel(for: engineMode)
        NSLog("[SimpleDictation] Pre-loading whisper model: %@", model.rawValue)
        Task {
            let _ = await whisperManager.loadModel(model)
        }
    }

    func startWhisperRecording() {
        hasPasted = false
        recognizedText = ""
        recordingStartTime = Date()
        sampleQueue.sync { whisperSamples = [] }
        whisperPastedCharCount = 0; whisperPastedText = ""
        isIncrementalTranscribing = false
        whisperSessionID &+= 1

        stopWhisperRecordingInternal()

        if selectedMicID != 0 {
            setInputDevice(selectedMicID)
        }

        let model = whisperModel(for: engineMode)

        // Always go through loadModel — it's a no-op if already loaded with the right model
        Task {
            let loaded = await whisperManager.loadModel(model)
            guard loaded else {
                NSLog("[SimpleDictation] Failed to load whisper model")
                return
            }
            await MainActor.run {
                self.startWhisperAudioCapture()
            }
        }
    }

    func startWhisperAudioCapture() {
        let engine = AVAudioEngine()
        audioEngine = engine

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        NSLog("[SimpleDictation] Whisper input format: %@", inputFormat.description)

        guard let targetFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 16000, channels: 1, interleaved: false) else {
            NSLog("[SimpleDictation] Failed to create 16kHz format")
            return
        }

        guard let converter = AVAudioConverter(from: inputFormat, to: targetFormat) else {
            NSLog("[SimpleDictation] Failed to create audio converter")
            return
        }

        inputNode.installTap(onBus: 0, bufferSize: 4096, format: inputFormat) { [weak self] buffer, _ in
            guard let self = self else { return }

            // Feed the parallel live-caption recognizer with the raw mic buffer.
            self.feedCaptionBuffer(buffer)

            // Audio level
            if let channelData = buffer.floatChannelData?[0] {
                let frames = Int(buffer.frameLength)
                let rms = sqrt((0..<frames).reduce(Float(0)) { $0 + channelData[$1] * channelData[$1] } / Float(frames))
                let avgPower = 20 * log10(max(rms, 0.000001))
                let normalized = max(0.0, (avgPower + 50) / 50.0)
                DispatchQueue.main.async {
                    self.audioLevel = normalized
                }
            }

            // Convert to 16kHz mono
            let ratio = targetFormat.sampleRate / inputFormat.sampleRate
            let outputFrameCount = AVAudioFrameCount(Double(buffer.frameLength) * ratio)
            guard let outputBuffer = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: outputFrameCount) else { return }

            var error: NSError?
            let status = converter.convert(to: outputBuffer, error: &error) { inNumPackets, outStatus in
                outStatus.pointee = .haveData
                return buffer
            }

            guard status != .error, error == nil else {
                NSLog("[SimpleDictation] Audio conversion error: %@", error?.localizedDescription ?? "unknown")
                return
            }

            if let floatData = outputBuffer.floatChannelData?[0] {
                let count = Int(outputBuffer.frameLength)
                let samples = Array(UnsafeBufferPointer(start: floatData, count: count))
                self.sampleQueue.async {
                    self.whisperSamples.append(contentsOf: samples)
                }
            }
        }

        do {
            engine.prepare()
            try engine.start()
            NSLog("[SimpleDictation] Whisper audio engine started")
        } catch {
            NSLog("[SimpleDictation] Whisper engine start failed: %@", error.localizedDescription)
            audioEngine = nil
            return
        }

        isRecording = true

        // Stream live captions in parallel (Whisper itself only produces text on stop).
        startCaptionRecognizer()

        // Incremental transcription every 5 seconds (only when incremental mode is on)
        if incrementalActive {
            whisperTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.performIncrementalTranscription()
            }
        }
    }

    func performIncrementalTranscription() {
        guard !isIncrementalTranscribing else { return }
        let samples = sampleQueue.sync { whisperSamples }
        guard samples.count > 16000 else { return } // Need at least 1s

        isIncrementalTranscribing = true
        let sessionID = whisperSessionID

        // Whistle is a synchronous, bundled CPU engine — transcribe off-main and
        // route the delta through the same delete-and-replace paste path. Without
        // this branch, incremental would (wrongly) run through WhisperKit, which
        // produces nothing when no Whisper model is downloaded.
        if isWhistleEngine {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                guard let self = self else { return }
                let text = self.whistleManager.transcribe(samples: samples, language: self.whistleLanguageCode, keywords: SpeechManager.whistleKeywords)
                DispatchQueue.main.async {
                    self.isIncrementalTranscribing = false
                    guard self.whisperSessionID == sessionID, self.isRecording, !text.isEmpty else { return }
                    guard !self.isSilenceHallucination(text) else {
                        Log.text("Whistle incremental: suppressed hallucination", text)
                        return
                    }
                    self.recognizedText = text
                    Log.text("Whistle incremental", text)
                    self.deleteAndPaste(text)
                }
            }
            return
        }

        let langCode = whisperLanguageCode
        Task {
            let text = await whisperManager.transcribe(samples: samples, language: langCode)

            await MainActor.run {
                self.isIncrementalTranscribing = false
                // Discard if this is from a stale session
                guard self.whisperSessionID == sessionID, self.isRecording, !text.isEmpty else { return }

                guard !self.isSilenceHallucination(text) else {
                    Log.text("Whisper incremental: suppressed hallucination", text)
                    return
                }
                self.recognizedText = text
                Log.text("Whisper incremental", text)

                // Delete old text and replace with full new transcription
                self.deleteAndPaste(text)
            }
        }
    }

    /// Reconcile what's on screen with the new transcript using a DIFF: delete only
    /// the diverging tail, type only the new words (append-only when the transcript
    /// just grows). Fast, and it minimises backspaces — fixing both the "takes
    /// forever" slowdown and the "last segment repastes" duplication.
    func deleteAndPaste(_ newText: String) {
        let cleaned = SpeechManager.cleanTranscript(newText)
        let target = cleaned.isEmpty ? "" : cleaned + " "
        whisperPastedText = TextInjector.replaceTyped(old: whisperPastedText, new: target)
        whisperPastedCharCount = whisperPastedText.count
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cleaned, forType: .string)
        fireEnterIfArmed()
    }

    func stopWhisperRecording() {
        whisperTimer?.invalidate()
        whisperTimer = nil

        let hadEngine = audioEngine != nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        isRecording = false

        guard hadEngine else { return }

        let samples = sampleQueue.sync { whisperSamples }
        guard samples.count > 8000 else {
            NSLog("[SimpleDictation] Whisper: too few samples (%d) for transcription", samples.count)
            return
        }

        NSLog("[SimpleDictation] Whisper final transcription: %d samples (%.1fs)", samples.count, Float(samples.count) / 16000.0)

        isProcessing = true
        let langCode = whisperLanguageCode
        let wasIncremental = incrementalActive
        let oldPastedCount = whisperPastedCharCount
        // These engines report no word timings, so the audio is only measured:
        // a take with no speech is dropped, and a sign-off is removed only when
        // the take really did end in silence.
        let audio = TakeAudio(samples)
        guard audio.hasSpeech else {
            slog("Whisper: no speech in the audio, nothing transcribed")
            isProcessing = false
            return
        }
        let tailIsSilent = audio.roomOnlyTail > TakeFinisher.tailLimit
        Task {
            let heard = await whisperManager.transcribe(samples: samples, language: langCode)
            let text = TranscriptRules.stripSilenceTrailer(heard, tailIsSilent: tailIsSilent)

            await MainActor.run {
                guard !text.isEmpty else {
                    self.isProcessing = false
                    return
                }

                if self.isSilenceHallucination(text) {
                    Log.text("Whisper: suppressed silence hallucination", text)
                    self.isProcessing = false
                    return
                }

                self.recognizedText = text
                Log.text("Whisper final", text)

                // Paste off main thread so the spinner animation stays smooth
                DispatchQueue.global(qos: .userInteractive).async {
                    if wasIncremental && oldPastedCount > 0 {
                        self.deleteAndPaste(text)
                    } else {
                        self.pasteText(text)
                    }

                    usleep(100000)
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(SpeechManager.cleanTranscript(text), forType: .string)
                    NSLog("[SimpleDictation] Full transcript placed in clipboard (%d chars)", text.count)

                    DispatchQueue.main.async {
                        self.isProcessing = false
                    }
                }
            }
        }
    }

    func stopWhisperRecordingInternal() {
        whisperTimer?.invalidate()
        whisperTimer = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        isRecording = false
    }
}
