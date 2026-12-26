import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    // MARK: - Whistle (Cactus Needle on-device engine)

    func startWhistleRecording() {
        hasPasted = false
        lastCaptionText = ""
        recognizedText = ""
        recordingStartTime = Date()
        sampleQueue.sync { whisperSamples = [] }
        whisperPastedCharCount = 0; whisperPastedText = ""
        isIncrementalTranscribing = false
        whisperSessionID &+= 1
        stopWhisperRecordingInternal()
        if selectedMicID != 0 { setInputDevice(selectedMicID) }
        // Load whistle.cact (idempotent) off-main, then start the shared 16 kHz capture.
        DispatchQueue.global(qos: .userInitiated).async {
            let ok = self.whistleManager.load()
            DispatchQueue.main.async {
                guard ok else { NSLog("[SimpleDictation] Failed to load Whistle model"); return }
                self.startWhisperAudioCapture()
            }
        }
    }

    func stopWhistleRecording() {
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
            NSLog("[SimpleDictation] Whistle: too few samples (%d)", samples.count)
            return
        }

        // If incremental mode already pasted partial text during recording, the
        // final paste must REPLACE it (delete + paste), not append a duplicate.
        let wasIncremental = incrementalActive
        let oldPastedCount = whisperPastedCharCount

        isProcessing = true
        DispatchQueue.global(qos: .userInteractive).async { [weak self] in
            guard let self = self else { return }
            let language = self.whistleLanguageCode
            let keywords = SpeechManager.whistleKeywords
            // Drops takes with no speech and cuts a silent tail before the
            // final transcription, so the engine has nothing to invent words for.
            let outcome = TakeFinisher.finish(samples: samples) { audio in
                self.whistleManager.transcribeTimed(samples: audio, language: language, keywords: keywords)
            }
            let text = outcome.text
            // Keep the most recent take (this Mac only, overwritten each time)
            // so a garbled transcript can be replayed against the engine.
            SpeechManager.saveLastTake(samples)
            if TakeArchive.enabled {
                let mic = self.availableMics.first { $0.id == self.selectedMicID }?.name ?? "system default"
                TakeArchive.save(samples: samples, engine: self.engineMode, raw: text,
                                 delivered: SpeechManager.cleanTranscript(text),
                                 caption: self.lastCaptionText, mic: mic,
                                 keywords: TextPolish.vocabulary, note: outcome.note)
            }
            self.slog("Whistle take: \(String(format: "%.1f", Double(samples.count) / 16000))s -> \(text.count) chars (\(outcome.note))")
            DispatchQueue.main.async {
                guard !text.isEmpty else {
                    self.isProcessing = false
                    return
                }
                self.recognizedText = text
                Log.text("Whistle final", text)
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
                    DispatchQueue.main.async { self.isProcessing = false }
                }
            }
        }
    }
}
