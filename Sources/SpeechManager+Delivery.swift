import Foundation
import Speech
import AVFoundation
import Cocoa
import CoreAudio

extension SpeechManager {

    // MARK: - Keypress Helpers


    /// Press Return once the dictation now finishing has been typed. If nothing
    /// gets typed within `seconds`, nothing is pressed.
    func pressEnterAfterDelivery(within seconds: TimeInterval = 10) {
        enterLock.lock(); enterArmedUntil = Date().addingTimeInterval(seconds); enterLock.unlock()
    }

    func cancelPendingEnter() {
        enterLock.lock(); enterArmedUntil = nil; enterLock.unlock()
    }

    /// Return now, or after the text if a transcription is still in flight.
    func sendReturn() {
        if isProcessing { pressEnterAfterDelivery() } else { pressEnter() }
    }

    func fireEnterIfArmed() {
        enterLock.lock()
        let armed = enterArmedUntil.map { $0 > Date() } ?? false
        enterArmedUntil = nil
        enterLock.unlock()
        guard armed else { return }
        // Give the app a beat to take in the typed characters first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.pressEnter() }
    }

    func pressEnter() {
        // Use privateState so modifiers (fn/option) held by the user
        // don't turn this into Option+Return (newline) instead of Return (submit)
        let src = CGEventSource(stateID: .privateState)
        let down = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: true)
        down?.flags = []  // Clear all modifier flags
        down?.post(tap: .cghidEventTap)
        let up = CGEvent(keyboardEventSource: src, virtualKey: 36, keyDown: false)
        up?.flags = []
        up?.post(tap: .cghidEventTap)
    }

    /// Writes the take as a 16 kHz mono float WAV, owner-readable only.
    static func saveLastTake(_ samples: [Float]) {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SimpleDictation", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("last-take.wav")
        let dataBytes = UInt32(samples.count * 4)
        var header = Data()
        func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { header.append(contentsOf: $0) } }
        header.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36) + dataBytes)
        header.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16))
        le(UInt16(3)); le(UInt16(1)); le(UInt32(16000)); le(UInt32(64000)); le(UInt16(4)); le(UInt16(32))
        header.append(contentsOf: Array("data".utf8)); le(dataBytes)
        var data = header
        samples.withUnsafeBufferPointer { data.append(UnsafeBufferPointer(start: $0.baseAddress, count: $0.count)) }
        try? data.write(to: url, options: .atomic)
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Custom-dictionary words as Whistle expects them: newline-separated, or nil.
    static var whistleKeywords: String? {
        let words = TextPolish.vocabulary
        return words.isEmpty ? nil : words.joined(separator: "\n")
    }

    // MARK: - Paste

    /// Strip non-speech annotation tokens that Whisper/Apple emit as literal text
    /// — e.g. "[BLANK_AUDIO]", "[coughing]", "(upbeat music)", "♪", arrows — so
    /// they never get pasted or shown. Returns the cleaned, whitespace-collapsed
    /// string; empty means "nothing worth pasting." Idempotent.
    static func cleanTranscript(_ text: String) -> String {
        var s = text
        // Anything wrapped in [ ], ( ), or < > is a sound/scene annotation.
        for pattern in ["\\[[^\\]]*\\]", "\\([^\\)]*\\)", "<[^>]*>"] {
            s = s.replacingOccurrences(of: pattern, with: " ", options: .regularExpression)
        }
        // Musical-note and arrow glyphs that captioning models sprinkle in.
        s = s.replacingOccurrences(of: "[♪♫♬➤➜→⟶►◄«»]", with: " ", options: .regularExpression)
        // Collapse the whitespace the removals leave behind.
        s = s.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        // A sign-off invented for a silent tail ("Thank you.") is not removed
        // here: this function cannot see the audio, and guessing from the words
        // alone deleted real endings. See TakeFinisher and
        // TranscriptRules.stripSilenceTrailer.
        // Filler removal and the user's custom dictionary (both on-device rules).
        return TextPolish.apply(s)
    }

    func pasteText(_ text: String) {
        let cleaned = SpeechManager.cleanTranscript(text)
        guard !cleaned.isEmpty else {
            Log.text("pasteText: nothing to paste after stripping annotations from", text)
            return
        }
        // Optional on-device language-model pass (Apple Intelligence). Only for a
        // finished transcript: paste-as-you-speak has already typed the words.
        if AIPolish.enabled, !incrementalActive, AIPolish.isAvailable {
            Task { [weak self] in
                let polished = await AIPolish.polish(cleaned) ?? cleaned
                // The model re-punctuates freely, so the user's character rules
                // and dictionary get the last word.
                let final = TextPolish.applyDictionary(
                    TextPolish.applyCharacters(polished, rules: TextPolish.characterRules),
                    entries: TextPolish.entries)
                await MainActor.run { self?.deliver(final) }
            }
            return
        }
        deliver(cleaned)
    }

    func deliver(_ cleaned: String) {
        // Type the text directly via CGEventKeyboardSetUnicodeString instead of a
        // synthetic Cmd+V. Verified (injection test) to be reliable even while a
        // trigger key is physically held, and it doesn't drop in Chrome/Electron the
        // way paste does. Keep the transcript on the clipboard too for manual re-paste.
        TextInjector.typeUnicode(cleaned + " ", pid: nil)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(cleaned, forType: .string)
        fireEnterIfArmed()
    }
}
