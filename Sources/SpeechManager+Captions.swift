import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    // MARK: - Live caption recognizer (parallel, non-Apple engines)

    /// Start a lightweight Apple recognizer purely to stream live caption text
    /// while Whisper/Moonshine capture audio for the actual transcription.
    func startCaptionRecognizer() {
        guard captionsEnabled, isAuthorized else {
            slog("Caption recognizer skipped (captionsEnabled=\(captionsEnabled) authorized=\(isAuthorized))")
            return
        }
        stopCaptionRecognizer()

        let recognizer = SFSpeechRecognizer(locale: Locale(identifier: currentLocale))
        guard let recognizer = recognizer, recognizer.isAvailable else {
            slog("Caption recognizer unavailable")
            return
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        // Captions are a convenience, so with no on-device model for this
        // language they are simply skipped rather than sent to Apple.
        guard SpeechManager.keepOnDevice(request, recognizer: recognizer) else {
            slog("Caption recognizer skipped (no on-device model for \(currentLocale), server speech not allowed)")
            return
        }
        request.contextualStrings = TextPolish.vocabulary
        request.addsPunctuation = true
        captionRecognizer = recognizer
        captionRequest = request
        slog("Caption recognizer started (onDevice=\(request.requiresOnDeviceRecognition ? 1 : 0), punctuation on)")
        captionTask = recognizer.recognitionTask(with: request) { [weak self] result, error in
            guard let self = self else { return }
            if let result = result {
                let text = result.bestTranscription.formattedString
                if !text.isEmpty {
                    Log.text("CaptionLive(final=\(result.isFinal ? 1 : 0))", text)
                    self.lastCaptionText = text
                    self.onCaptionText?(text, result.isFinal)
                }
            }
            if let error = error {
                self.slog("CaptionLive error: \(error.localizedDescription)")
            }
            if error != nil || (result?.isFinal ?? false) {
                // Task finished; buffers are no longer needed.
            }
        }
        NSLog("[SimpleDictation] Caption recognizer started (onDevice=%d)", recognizer.supportsOnDeviceRecognition)
    }

    /// Append a raw mic buffer to the caption recognizer (called from the tap).
    func feedCaptionBuffer(_ buffer: AVAudioPCMBuffer) {
        captionRequest?.append(buffer)
    }

    func stopCaptionRecognizer() {
        captionRequest?.endAudio()
        captionTask?.cancel()
        captionTask = nil
        captionRequest = nil
        captionRecognizer = nil
    }
}
