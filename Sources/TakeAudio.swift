import Foundation

/// Loudness facts about a finished 16 kHz mono take, from frame energy alone.
/// Costs well under a millisecond per second of audio.
///
/// It answers one narrow question, "is this stretch just the room?", and it
/// answers conservatively: anything more than 8 dB over the room counts as
/// possible speech. It is never used to cut audio by itself. Quiet word
/// endings sit only about 10 dB over a noisy room, and an energy threshold
/// tried as a trimmer cut eight real words off the end of a real take. Where
/// the speech ends is decided from the engine's own word timings
/// (the take finisher); this type only confirms that what gets dropped was silent.
struct TakeAudio {
    static let sampleRate = 16000
    private static let frameLength = 320          // 20 ms
    private static let frameSeconds = 0.02
    /// A stretch is "just the room" when its loudest 160 ms is under this many dB over the room.
    private static let roomMargin: Float = 8
    /// A take holds speech only if its loudest 160 ms is this far over the room.
    private static let speechMargin: Float = 12

    /// Level of each 20 ms frame, dB relative to full scale.
    let levels: [Float]
    /// The room: the quietest 100 ms of the take.
    let room: Float
    /// The loudest 160 ms of the take. One click cannot set it.
    let peak: Float
    let duration: Double

    init(_ samples: [Float]) {
        let count = samples.count / Self.frameLength
        var levels = [Float](repeating: -120, count: count)
        samples.withUnsafeBufferPointer { buf in
            for f in 0..<count {
                var sum: Float = 0
                let base = f * Self.frameLength
                for i in 0..<Self.frameLength { let x = buf[base + i]; sum += x * x }
                levels[f] = 10 * log10(sum / Float(Self.frameLength) + 1e-12)
            }
        }
        self.levels = levels
        self.duration = Double(samples.count) / Double(Self.sampleRate)
        let sorted = levels.sorted()
        self.room = sorted.isEmpty ? -120 : sorted[min(4, sorted.count - 1)]
        self.peak = sorted.isEmpty ? -120 : sorted[max(0, sorted.count - 8)]
    }

    /// False for digital silence, steady room noise, or a lone click.
    var hasSpeech: Bool { levels.count >= 8 && peak - room >= Self.speechMargin }

    /// True when the stretch from `start` to `end` seconds holds nothing louder than the room.
    func isRoomOnly(from start: Double, to end: Double) -> Bool {
        let a = max(0, Int(start / Self.frameSeconds))
        let b = min(levels.count, Int((end / Self.frameSeconds).rounded(.up)))
        guard b > a else { return true }
        let sorted = levels[a..<b].sorted()
        // The loudest 160 ms of the stretch, or its upper half when it is shorter than that.
        let loud = sorted[max(0, sorted.count - max(1, min(8, sorted.count / 2)))]
        return loud < room + Self.roomMargin
    }

    /// Seconds of room-only audio at the end of the take.
    var roomOnlyTail: Double {
        let threshold = room + Self.roomMargin
        var i = levels.count - 8
        while i >= 0 {
            if levels[i..<(i + 8)].lazy.filter({ $0 > threshold }).count >= 6 {
                return max(0, duration - Double(i + 8) * Self.frameSeconds)
            }
            i -= 1
        }
        return duration
    }
}
