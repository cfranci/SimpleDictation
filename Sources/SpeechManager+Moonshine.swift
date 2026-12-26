import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    // MARK: - Moonshine Recording

    func moonshineModel(for mode: String) -> MoonshineManager.Model {
        switch mode {
        case "moonshine-tiny": return .tiny
        default: return .tiny
        }
    }

    func preloadMoonshineModel() {
        guard #available(macOS 14, *) else { return }
        let model = moonshineModel(for: engineMode)
        NSLog("[SimpleDictation] Pre-loading Moonshine model: %@", model.rawValue)
        Task {
            let _ = await moonshineManager.loadModel(model)
        }
    }

    func startMoonshineRecording() {
        hasPasted = false
        recognizedText = ""
        recordingStartTime = Date()
        sampleQueue.sync { whisperSamples = [] }
        whisperPastedCharCount = 0; whisperPastedText = ""
        isIncrementalTranscribing = false
        whisperSessionID &+= 1

        stopMoonshineRecordingInternal()

        if selectedMicID != 0 {
            setInputDevice(selectedMicID)
        }

        let model = moonshineModel(for: engineMode)

        Task {
            let loaded = await moonshineManager.loadModel(model)
            guard loaded else {
                NSLog("[SimpleDictation] Failed to load Moonshine model")
                return
            }
            await MainActor.run {
                self.startMoonshineAudioCapture()
            }
        }
    }

    func startMoonshineAudioCapture() {
        let engine = AVAudioEngine()
        audioEngine = engine

        let inputNode = engine.inputNode
        let inputFormat = inputNode.outputFormat(forBus: 0)
        NSLog("[SimpleDictation] Moonshine input format: %@", inputFormat.description)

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

            if let channelData = buffer.floatChannelData?[0] {
                let frames = Int(buffer.frameLength)
                let rms = sqrt((0..<frames).reduce(Float(0)) { $0 + channelData[$1] * channelData[$1] } / Float(frames))
                let avgPower = 20 * log10(max(rms, 0.000001))
                let normalized = max(0.0, (avgPower + 50) / 50.0)
                DispatchQueue.main.async {
                    self.audioLevel = normalized
                }
            }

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
            NSLog("[SimpleDictation] Moonshine audio engine started")
        } catch {
            NSLog("[SimpleDictation] Moonshine engine start failed: %@", error.localizedDescription)
            audioEngine = nil
            return
        }

        isRecording = true

        // Stream live captions in parallel (Moonshine only produces text on stop).
        startCaptionRecognizer()

        // Incremental transcription every 5 seconds (only when incremental mode is on)
        if incrementalActive {
            whisperTimer = Timer.scheduledTimer(withTimeInterval: 5.0, repeats: true) { [weak self] _ in
                self?.performMoonshineIncrementalTranscription()
            }
        }
    }

    func performMoonshineIncrementalTranscription() {
        guard !isIncrementalTranscribing else { return }
        let samples = sampleQueue.sync { whisperSamples }
        guard samples.count > 16000 else { return }

        isIncrementalTranscribing = true
        let sessionID = whisperSessionID
        Task {
            let text = await moonshineManager.transcribe(samples: samples)

            await MainActor.run {
                self.isIncrementalTranscribing = false
                guard self.whisperSessionID == sessionID, self.isRecording, !text.isEmpty else { return }

                guard !self.isSilenceHallucination(text) else {
                    Log.text("Moonshine incremental: suppressed hallucination", text)
                    return
                }
                self.recognizedText = text
                Log.text("Moonshine incremental", text)
                self.deleteAndPaste(text)
            }
        }
    }

    func stopMoonshineRecording() {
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
            NSLog("[SimpleDictation] Moonshine: too few samples (%d) for transcription", samples.count)
            return
        }

        NSLog("[SimpleDictation] Moonshine final transcription: %d samples (%.1fs)", samples.count, Float(samples.count) / 16000.0)

        isProcessing = true
        let wasIncremental = incrementalActive
        let oldPastedCount = whisperPastedCharCount
        // These engines report no word timings, so the audio is only measured:
        // a take with no speech is dropped, and a sign-off is removed only when
        // the take really did end in silence.
        let audio = TakeAudio(samples)
        guard audio.hasSpeech else {
            slog("Moonshine: no speech in the audio, nothing transcribed")
            isProcessing = false
            return
        }
        let tailIsSilent = audio.roomOnlyTail > TakeFinisher.tailLimit
        Task {
            let heard = await moonshineManager.transcribe(samples: samples)
            let text = TranscriptRules.stripSilenceTrailer(heard, tailIsSilent: tailIsSilent)

            await MainActor.run {
                guard !text.isEmpty else {
                    self.isProcessing = false
                    return
                }

                if self.isSilenceHallucination(text) {
                    Log.text("Moonshine: suppressed silence hallucination", text)
                    self.isProcessing = false
                    return
                }

                self.recognizedText = text
                Log.text("Moonshine final", text)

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

    func stopMoonshineRecordingInternal() {
        whisperTimer?.invalidate()
        whisperTimer = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        isRecording = false
    }
}
