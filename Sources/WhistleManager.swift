import Foundation

/// Drives the Cactus Whistle on-device speech-to-text model through the Needle
/// C engine (libneedle.a, bridged via needle.h). Whistle is a single ~17 MB
/// `.cact` file bundled in the app — CPU-only, no downloads, no GPU. The engine
/// keeps one process-global, non-thread-safe speech model, so every call is
/// serialized through a recursive lock.
final class WhistleManager {
    private(set) var isLoaded = false
    private let lock = NSRecursiveLock()

    private func log(_ msg: String) { Log.write("Whistle: \(msg)") }

    /// True once whistle.cact is in the app bundle (always, since it's a resource).
    var isModelLocal: Bool {
        Bundle.main.url(forResource: "whistle", withExtension: "cact") != nil
    }

    /// Load whistle.cact into the Needle engine. Idempotent; cheap after the first.
    @discardableResult
    func load() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if isLoaded { return true }
        guard let url = Bundle.main.url(forResource: "whistle", withExtension: "cact"),
              let data = try? Data(contentsOf: url) else {
            log("whistle.cact not found in bundle")
            return false
        }
        let rc = data.withUnsafeBytes { raw -> Int32 in
            guard let base = raw.bindMemory(to: UInt8.self).baseAddress else { return -1 }
            return needle_load(base, UInt64(data.count))
        }
        guard rc >= 0 else {
            log("needle_load failed: \(lastError())")
            return false
        }
        isLoaded = true
        log("model loaded (\(data.count) bytes)")
        return true
    }

    /// Transcribe 16 kHz mono float PCM in [-1, 1]. `language` is "en"/"de"/… or
    /// nil to auto-detect. Silence/steady noise returns an empty string.
    func transcribe(samples: [Float], language: String? = nil, keywords: String? = nil) -> String {
        guard let json = run(samples: samples, language: language, keywords: keywords, wordTimes: false) else { return "" }
        return Self.extractText(json)
    }

    /// Same transcription, plus when each word was spoken. TakeFinisher uses
    /// the timings to find where the speech really ends. The words are the
    /// same with or without timings (checked on 39 real takes).
    func transcribeTimed(samples: [Float], language: String? = nil, keywords: String? = nil) -> (text: String, words: [TakeFinisher.Word]) {
        guard let json = run(samples: samples, language: language, keywords: keywords, wordTimes: true),
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ("", []) }
        let words = ((obj["words"] as? [[String: Any]]) ?? []).compactMap { w -> TakeFinisher.Word? in
            guard let text = w["word"] as? String, let start = w["start"] as? Double, let end = w["end"] as? Double else { return nil }
            return TakeFinisher.Word(text: text, start: start, end: end)
        }
        return (((obj["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), words)
    }

    private func run(samples: [Float], language: String?, keywords: String?, wordTimes: Bool) -> String? {
        lock.lock(); defer { lock.unlock() }
        guard load() else { return nil }
        // Word timings add about 60 bytes a word; 512 KB covers well over an hour.
        var out = [CChar](repeating: 0, count: wordTimes ? 1 << 19 : 1 << 16)
        let n: Int32 = samples.withUnsafeBufferPointer { buf in
            withOptionalCString(language) { langPtr in
                withOptionalCString(keywords) { kwPtr in
                    needle_transcribe(buf.baseAddress, Int32(buf.count),
                                      langPtr, kwPtr, wordTimes ? 1 : 0, &out, Int32(out.count))
                }
            }
        }
        guard n >= 0 else {
            log("transcribe failed: \(lastError())")
            return nil
        }
        return String(cString: out)
    }

    private func lastError() -> String {
        guard let c = needle_last_error() else { return "unknown" }
        return String(cString: c)
    }

    /// Pull the "text" field out of Needle's JSON result.
    private static func extractText(_ json: String) -> String {
        guard let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = obj["text"] as? String else { return "" }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Call `body` with a C string for `s`, or NULL when `s` is nil.
private func withOptionalCString<R>(_ s: String?, _ body: (UnsafePointer<CChar>?) -> R) -> R {
    if let s = s { return s.withCString { body($0) } }
    return body(nil)
}
