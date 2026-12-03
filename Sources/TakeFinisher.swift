import Foundation

/// Turns a finished take into the text to deliver. Pure: the engine is passed
/// in, so tools/takes/evaluate.sh runs exactly this code over archived takes.
///
/// What it fixes, each reproduced on real recordings before it was written:
///
/// - No speech at all. One second of room noise came back as "Thank you." on
///   38 of 38 takes. The take is now dropped before the engine runs.
/// - A silent tail. Holding the key a while after the last word made the
///   engine add "Thank you." or "Yeah.", or rewrite the last real words
///   (12 of 31 takes with a 20 second tail). The engine reports when each
///   word was spoken, so the take is cut 0.4 s after the last real word and
///   transcribed once more. That second pass only happens when there is a
///   tail to cut, and costs about 10 ms per second of audio.
///
/// What it deliberately does not do:
///
/// - Drop short takes. A sub-second take is usually one real word finishing
///   a sentence; discarding it deletes that word.
/// - Close up pauses inside a take. Measured, that raised word errors from
///   4.7% to about 6.5%.
enum TakeFinisher {
    struct Word: Equatable {
        let text: String
        let start: Double
        let end: Double
    }

    struct Outcome: Equatable {
        /// Empty means deliver nothing.
        let text: String
        /// What happened, for the log. Never contains the words themselves.
        let note: String
    }

    /// Engine call: samples in, transcript and word timings out.
    typealias Engine = ([Float]) -> (text: String, words: [Word])

    /// A silent tail longer than this is cut before the final transcription.
    static let tailLimit = 1.5
    /// Audio kept after the last word so its final consonant survives.
    static let tailPad = 0.4
    /// Word timings are loose for an invented phrase (often zero length), so
    /// the audio is checked this far either side of them. It also means a
    /// phrase that follows real speech without a pause is never peeled.
    static let timingSlack = 0.25

    static func finish(samples: [Float], engine: Engine) -> Outcome {
        let audio = TakeAudio(samples)
        guard audio.hasSpeech else { return Outcome(text: "", note: "dropped: no speech in the audio") }

        let first = engine(samples)
        guard !first.words.isEmpty else {
            // An engine without word timings: fall back to the word-level rule.
            let text = TranscriptRules.stripSilenceTrailer(first.text, tailIsSilent: audio.roomOnlyTail > tailLimit)
            return Outcome(text: text, note: text == first.text ? "one pass" : "one pass, silence phrase removed")
        }

        // Peel sentences off the end while they are a known silence phrase
        // sitting on audio that holds nothing but the room.
        var sentences = splitSentences(first.words)
        var peeled = 0
        while sentences.count > 1, let last = sentences.last,
              TranscriptRules.isSilencePhrase(last.map(\.text).joined(separator: " ")),
              audio.isRoomOnly(from: last[0].start - timingSlack, to: last[last.count - 1].end + timingSlack) {
            sentences.removeLast()
            peeled += 1
        }
        let kept = sentences.flatMap { $0 }
        guard let lastWord = kept.last else { return Outcome(text: "", note: "dropped: no words") }
        let tail = audio.duration - lastWord.end
        guard peeled > 0 || tail > tailLimit else { return Outcome(text: first.text, note: "one pass") }

        let keptText = kept.map(\.text).joined(separator: " ")
        let cut = min(samples.count, Int((lastWord.end + tailPad) * Double(TakeAudio.sampleRate)))
        guard cut < samples.count else { return Outcome(text: keptText, note: "silence phrase removed") }
        let second = engine(Array(samples[0..<cut]))
        // The second pass must still hold what the first one heard. If it came
        // back much shorter, keep the first pass minus the peeled phrases.
        let firstCount = TranscriptRules.normalized(keptText).split(separator: " ").count
        let secondCount = TranscriptRules.normalized(second.text).split(separator: " ").count
        guard Double(secondCount) >= Double(firstCount) * 0.8 else {
            return Outcome(text: keptText, note: String(format: "tail of %.1f s ignored (second pass came back short)", tail))
        }
        return Outcome(text: second.text, note: String(format: "silent tail of %.1f s cut, second pass", tail))
    }

    static func splitSentences(_ words: [Word]) -> [[Word]] {
        var out: [[Word]] = []
        var current: [Word] = []
        for word in words {
            current.append(word)
            if let last = word.text.last, ".!?".contains(last) { out.append(current); current = [] }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}
