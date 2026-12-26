import Foundation

/// Per-word rules applied to an engine's transcript. Pure, so
/// tools/takes/evaluate.sh can run them outside the app.
enum TranscriptRules {
    /// Phrases the Whisper-family engines produce for audio with no speech in it.
    static let silencePhrases: Set<String> = [
        "thank you", "thanks", "thanks for watching", "thank you for watching",
        "thank you very much", "bye", "bye bye", "you", "yeah", "okay", "ok", "so", "oh",
    ]

    /// Lowercased words only, so "Thank you." and "thank you" compare equal.
    static func normalized(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "'")).inverted)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
    }

    static func isSilencePhrase(_ text: String) -> Bool {
        let n = normalized(text)
        return n.isEmpty || silencePhrases.contains(n)
    }

    /// For engines that do not report word timings: drop one silence phrase
    /// standing alone as the last sentence, but only when the audio itself
    /// ended in silence. Engines with timings go through the take finisher instead.
    ///
    /// The rule this replaces ran on every transcript with no look at the
    /// audio, and it also took the bare word "you". It ate real endings:
    /// "Send that over. Thank you." lost its thanks and "I will come by and
    /// see you" became "I will come by and see".
    static func stripSilenceTrailer(_ text: String, tailIsSilent: Bool) -> String {
        guard tailIsSilent else { return text }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let cut = trimmed.dropLast().lastIndex(where: { ".!?".contains($0) }) else { return text }
        let lastSentence = String(trimmed[trimmed.index(after: cut)...])
        guard isSilencePhrase(lastSentence), !normalized(lastSentence).isEmpty else { return text }
        return String(trimmed[...cut])
    }
}
