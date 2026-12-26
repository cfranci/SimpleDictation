import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    func startAppleRecording() {
        guard isAuthorized else {
            NSLog("[SimpleDictation] Not authorized, requesting auth")
            checkAuthorization()
            return
        }

        // Cancel any pending delayed recognition start from a previous session
        pendingRecognitionStart?.cancel()
        pendingRecognitionStart = nil

        ensureRecognizer()
        hasPasted = false
        recognizedText = ""
        recordingStartTime = Date()
        appleUserRequestedStop = false
        appleAccumulatedText = ""

        stopAppleRecordingInternal()

        if selectedMicID != 0 {
            setInputDevice(selectedMicID)
        }

        guard let recognizer = speechRecognizer else {
            NSLog("[SimpleDictation] No speech recognizer")
            return
        }
        guard recognizer.isAvailable else {
            NSLog("[SimpleDictation] Speech recognizer not available")
            return
        }

        let engine = AVAudioEngine()
        audioEngine = engine

        let inputNode = engine.inputNode
        let recordingFormat = inputNode.outputFormat(forBus: 0)
        NSLog("[SimpleDictation] Audio format: %@", recordingFormat.description)

        recognitionRequest = SFSpeechAudioBufferRecognitionRequest()
        guard let recognitionRequest = recognitionRequest else {
            NSLog("[SimpleDictation] Failed to create recognition request")
            return
        }

        recognitionRequest.shouldReportPartialResults = true
        guard SpeechManager.keepOnDevice(recognitionRequest, recognizer: recognizer) else {
            slog("Apple Speech not started: no on-device model for \(currentLocale) and server speech is not allowed")
            audioEngine = nil
            self.recognitionRequest = nil
            onCaptionText?("This language needs Apple's servers. Allow that in Settings, or pick another engine.", true)
            return
        }
        recognitionRequest.contextualStrings = TextPolish.vocabulary
        if #available(macOS 13.0, *) {
            recognitionRequest.addsPunctuation = true
        }

        var bufferCount = 0
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: recordingFormat) { [weak self] buffer, _ in
            self?.recognitionRequest?.append(buffer)
            bufferCount += 1
            if bufferCount == 1 {
                NSLog("[SimpleDictation] First audio buffer received, frames: %d", buffer.frameLength)
            }

            guard let channelData = buffer.floatChannelData?[0] else { return }
            let frames = Int(buffer.frameLength)
            let rms = sqrt((0..<frames).reduce(Float(0)) { $0 + channelData[$1] * channelData[$1] } / Float(frames))
            let avgPower = 20 * log10(max(rms, 0.000001))
            let normalized = max(0.0, (avgPower + 50) / 50.0)
            DispatchQueue.main.async {
                self?.audioLevel = normalized
            }
        }

        do {
            engine.prepare()
            try engine.start()
            NSLog("[SimpleDictation] Engine started successfully")
        } catch {
            NSLog("[SimpleDictation] Engine start failed: %@", error.localizedDescription)
            audioEngine = nil
            self.recognitionRequest = nil
            return
        }

        isRecording = true

        NSLog("[SimpleDictation] Waiting for audio to flow before starting recognition...")
        let workItem = DispatchWorkItem { [weak self] in
            guard let self = self, self.isRecording, let recognitionRequest = self.recognitionRequest else { return }
            self.pendingRecognitionStart = nil
            NSLog("[SimpleDictation] Starting recognition task, supportsOnDevice: %d, buffers so far: %d", recognizer.supportsOnDeviceRecognition, bufferCount)

            self.recognitionTask = recognizer.recognitionTask(with: recognitionRequest) { [weak self] result, error in
                guard let self = self else { return }

                if let result = result {
                    Log.text("Got result (final=\(result.isFinal ? 1 : 0))", result.bestTranscription.formattedString)
                    self.recognizedText = result.bestTranscription.formattedString
                }

                if let error = error {
                    NSLog("[SimpleDictation] Recognition error: %@", error.localizedDescription)
                }

                let isFinal = result?.isFinal ?? false

                if error != nil || isFinal {
                    // Apple SR auto-finalized or errored — but user may still be holding the key
                    // Clean up old recognition task, keep the audio engine running
                    self.recognitionRequest?.endAudio()
                    self.recognitionRequest = nil
                    self.recognitionTask = nil

                    if self.appleUserRequestedStop {
                        // User explicitly released the key — stop everything and paste
                        self.audioEngine?.stop()
                        self.audioEngine?.inputNode.removeTap(onBus: 0)
                        self.audioEngine = nil
                        self.isRecording = false

                        if !self.recognizedText.isEmpty && !self.hasPasted {
                            if self.isSilenceHallucination(self.recognizedText) {
                                Log.text("Suppressed silence hallucination", self.recognizedText)
                            } else {
                                self.hasPasted = true
                                self.onTextRecognized?(self.recognizedText)
                            }
                        }
                    } else {
                        // Auto-finalized — save accumulated text and restart recognition
                        let accumulated = self.recognizedText
                        Log.text("Auto-finalized, restarting recognition. Accumulated", accumulated)
                        self.appleAccumulatedText = (self.appleAccumulatedText.isEmpty ? "" : self.appleAccumulatedText + " ") + accumulated
                        self.restartAppleRecognition()
                    }
                }
            }
        }
        pendingRecognitionStart = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    func stopAppleRecording() {
        appleUserRequestedStop = true
        pendingRecognitionStart?.cancel()
        pendingRecognitionStart = nil

        // Signal end of audio — this triggers the recognition callback with isFinal
        recognitionRequest?.endAudio()

        // If there's no active recognition task (e.g. between restarts), clean up directly
        if recognitionTask == nil {
            audioEngine?.stop()
            audioEngine?.inputNode.removeTap(onBus: 0)
            audioEngine = nil
            recognitionRequest = nil
            isRecording = false

            let fullText = appleAccumulatedText.isEmpty ? recognizedText :
                (recognizedText.isEmpty ? appleAccumulatedText : appleAccumulatedText + " " + recognizedText)
            if !fullText.isEmpty && !hasPasted {
                if isSilenceHallucination(fullText) {
                    Log.text("Suppressed silence hallucination", fullText)
                } else {
                    hasPasted = true
                    recognizedText = fullText
                    onTextRecognized?(fullText)
                }
            }
        }
        // Otherwise the recognition callback will handle cleanup since appleUserRequestedStop is true
    }

    func stopAppleRecordingInternal() {
        pendingRecognitionStart?.cancel()
        pendingRecognitionStart = nil
        audioEngine?.stop()
        audioEngine?.inputNode.removeTap(onBus: 0)
        audioEngine = nil
        recognitionRequest?.endAudio()
        recognitionRequest = nil
        recognitionTask?.cancel()
        recognitionTask = nil
        isRecording = false
    }

    /// Restart Apple recognition on the same audio engine after auto-finalization.
    /// Key fix: keep the existing audio tap running and just swap the recognition request.
    /// The tap always feeds `self.recognitionRequest?.append(buffer)`, so setting a new
    /// request before starting the task means no audio buffers are lost during the gap.
    func restartAppleRecognition() {
        guard isRecording, let engine = audioEngine, engine.isRunning else {
            NSLog("[SimpleDictation] Cannot restart recognition — engine not running")
            return
        }
        guard let recognizer = speechRecognizer, recognizer.isAvailable else {
            NSLog("[SimpleDictation] Cannot restart recognition — recognizer not available")
            return
        }

        recognizedText = ""

        // Create new request and set it BEFORE starting the task.
        // The existing tap closure already does `self?.recognitionRequest?.append(buffer)`,
        // so buffers immediately flow to the new request with no gap.
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        guard SpeechManager.keepOnDevice(request, recognizer: recognizer) else { return }
        request.contextualStrings = TextPolish.vocabulary
        if #available(macOS 13.0, *) {
            request.addsPunctuation = true
        }
        recognitionRequest = request

        recognitionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }

            if let result = result {
                self.recognizedText = result.bestTranscription.formattedString
            }
            if let error = error {
                NSLog("[SimpleDictation] Restart recognition error: %@", error.localizedDescription)
            }

            let isFinal = result?.isFinal ?? false
            if error != nil || isFinal {
                self.recognitionRequest?.endAudio()
                self.recognitionRequest = nil
                self.recognitionTask = nil

                if self.appleUserRequestedStop {
                    self.audioEngine?.stop()
                    self.audioEngine?.inputNode.removeTap(onBus: 0)
                    self.audioEngine = nil
                    self.isRecording = false

                    let fullText = self.appleAccumulatedText.isEmpty ? self.recognizedText :
                        (self.recognizedText.isEmpty ? self.appleAccumulatedText : self.appleAccumulatedText + " " + self.recognizedText)
                    if !fullText.isEmpty && !self.hasPasted {
                        if self.isSilenceHallucination(fullText) {
                            Log.text("Suppressed silence hallucination", fullText)
                        } else {
                            self.hasPasted = true
                            self.recognizedText = fullText
                            self.onTextRecognized?(fullText)
                        }
                    }
                } else {
                    let accumulated = self.recognizedText
                    Log.text("Auto-finalized again, restarting. Accumulated", accumulated)
                    self.appleAccumulatedText = (self.appleAccumulatedText.isEmpty ? "" : self.appleAccumulatedText + " ") + accumulated
                    self.restartAppleRecognition()
                }
            }
        }

        NSLog("[SimpleDictation] Recognition restarted seamlessly (tap kept running)")
    }
}
