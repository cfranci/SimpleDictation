// Runs the app's own take handling (Sources/TakeFinisher.swift, TakeAudio.swift,
// TranscriptRules.swift, LicenseRules.swift) outside the app: fixed rule tests
// first, then every archived take replayed through the Whistle engine with and
// without it. Build and run with ../evaluate.sh.
//
// Reads ~/Library/Application Support/SimpleDictation/takes. Writes nothing and
// nothing leaves this Mac. If refs.json exists in that folder
// ({"<take name>": "what was actually said"}), word error rates are reported.
// KEYWORDS="Umair,Claude" ./evaluate.sh shows what a custom dictionary changes.
import Foundation

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    if !ok { failures += 1 }
    print((ok ? "  pass  " : "  FAIL  ") + name + (detail.isEmpty ? "" : "  [\(detail)]"))
}
let verbose = CommandLine.arguments.contains("-v")

// MARK: Engine

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : ".")
func loadEngine() -> Bool {
    guard let data = try? Data(contentsOf: root.appendingPathComponent("Resources/whistle.cact")) else { return false }
    return data.withUnsafeBytes { raw in
        needle_load(raw.bindMemory(to: UInt8.self).baseAddress, UInt64(data.count)) >= 0
    }
}
var engineCalls = 0
/// KEYWORDS="Umair,Claude" ./evaluate.sh measures what a custom dictionary does.
let keywords = ProcessInfo.processInfo.environment["KEYWORDS"]?.replacingOccurrences(of: ",", with: "\n")
func engine(_ samples: [Float]) -> (text: String, words: [TakeFinisher.Word]) {
    engineCalls += 1
    var out = [CChar](repeating: 0, count: 1 << 18)
    let n = samples.withUnsafeBufferPointer { buf in
        if let k = keywords { return k.withCString { needle_transcribe(buf.baseAddress, Int32(buf.count), "en", $0, 1, &out, Int32(out.count)) } }
        return needle_transcribe(buf.baseAddress, Int32(buf.count), "en", nil, 1, &out, Int32(out.count))
    }
    guard n >= 0, let data = String(cString: out).data(using: .utf8),
          let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ("", []) }
    let words = ((obj["words"] as? [[String: Any]]) ?? []).compactMap { w -> TakeFinisher.Word? in
        guard let t = w["word"] as? String, let s = w["start"] as? Double, let e = w["end"] as? Double else { return nil }
        return TakeFinisher.Word(text: t, start: s, end: e)
    }
    return (((obj["text"] as? String) ?? "").trimmingCharacters(in: .whitespacesAndNewlines), words)
}
/// What the app delivered before the fixes: one pass over everything recorded.
func before(_ samples: [Float]) -> String { engine(samples).text }
/// What the app delivers now.
func after(_ samples: [Float]) -> String { TakeFinisher.finish(samples: samples, engine: engine).text }

// MARK: Helpers

func readWav16(_ url: URL) -> [Float] {
    guard let d = try? Data(contentsOf: url), d.count > 44 else { return [] }
    return d.withUnsafeBytes { raw in
        let p = raw.baseAddress!.advanced(by: 44).assumingMemoryBound(to: Int16.self)
        return (0..<((d.count - 44) / 2)).map { Float(Int16(littleEndian: p[$0])) / 32768 }
    }
}
struct Rng { var s: UInt64; mutating func next() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 33) / Double(1 << 31) } }
func words(_ s: String) -> [String] { TranscriptRules.normalized(s).split(separator: " ").map(String.init) }
func wordErrors(_ ref: [String], _ hyp: [String]) -> Int {
    var d = Array(0...hyp.count)
    for i in 0..<ref.count {
        let prev = d
        d[0] = i + 1
        for j in 0..<hyp.count {
            d[j + 1] = min(prev[j + 1] + 1, d[j] + 1, prev[j] + (ref[i] == hyp[j] ? 0 : 1))
        }
    }
    return d[hyp.count]
}
/// A transcript "holds" when it is the clean one give or take the engine's own
/// run-to-run wobble (a word or two), with nothing extra tacked on.
func holds(_ clean: String, _ other: String) -> Bool {
    let c = words(clean), o = words(other)
    return abs(c.count - o.count) <= 1 && wordErrors(c, o) <= 2
}

// MARK: 1. Rules that need no audio

print("\n== Cleanup rule that deleted real sentence endings ==")
// The rule as it shipped before the fix, to show what it destroyed.
func oldTrailerStrip(_ s: String) -> String {
    let trailer = "[,\\.\\s]+(thank you(\\s+for\\s+watching| very much)?|thanks(\\s+for\\s+watching)?|bye(\\s+bye)?|you)[\\.\\!\\s]*$"
    guard let re = try? NSRegularExpression(pattern: trailer, options: [.caseInsensitive]),
          let m = re.firstMatch(in: s, options: [], range: NSRange(s.startIndex..<s.endIndex, in: s)),
          let r = Range(m.range, in: s) else { return s }
    let before = String(s[s.startIndex..<r.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
    return before.count >= 12 ? before : s
}
let realEndings = [
    "Send that over when you can. Thank you.",
    "I will come by and see you",
    "Great work on this one, thanks",
    "Tell her I said bye",
    "That is really up to you.",
    "Let me know what works for you",
]
var oldDamaged = 0
for s in realEndings {
    if oldTrailerStrip(s) != s { oldDamaged += 1 }
    check("keeps: \(s)", TranscriptRules.stripSilenceTrailer(s, tailIsSilent: false) == s, "old rule gave: \(oldTrailerStrip(s))")
}
print("  (the old rule damaged \(oldDamaged) of \(realEndings.count) of these)")
check("still drops an invented sign-off when the audio ended in silence",
      TranscriptRules.stripSilenceTrailer("Push it to dev. Thank you.", tailIsSilent: true) == "Push it to dev.")
check("even then, never cuts into a real sentence",
      TranscriptRules.stripSilenceTrailer("I will come by and see you", tailIsSilent: true) == "I will come by and see you")
check("a message that is only a thank-you survives",
      TranscriptRules.stripSilenceTrailer("Thank you.", tailIsSilent: true) == "Thank you.")
check("silence phrase: Yeah.", TranscriptRules.isSilencePhrase(" Yeah. "))
check("not a silence phrase: Yeah, do that", !TranscriptRules.isSilencePhrase("Yeah, do that"))

print("\n== Licence that unlocked itself ==")
let usedSettings: [String: Any] = ["enabledModifiers": ["fn"], "floatingMicSize": 24]
check("1.x user on first 2.0 launch is grandfathered",
      LicenseRules.isReturningV1User(persisted: usedSettings, alreadyChecked: false, hasTrialStart: false, hasToken: false))
check("fresh install is not grandfathered",
      !LicenseRules.isReturningV1User(persisted: [:], alreadyChecked: false, hasTrialStart: false, hasToken: false))
check("trial user who changed a setting is NOT grandfathered on the next launch (the bug)",
      !LicenseRules.isReturningV1User(persisted: usedSettings, alreadyChecked: true, hasTrialStart: true, hasToken: false))
check("a trial start alone blocks it, even if the checked flag was lost",
      !LicenseRules.isReturningV1User(persisted: usedSettings, alreadyChecked: false, hasTrialStart: true, hasToken: false))

print("\n== Audio with no speech ==")
var rng = Rng(s: 7)
let roomNoise = (0..<16000 * 3).map { _ in Float((rng.next() - 0.5) * 0.004) }
var click = roomNoise; for i in 8000..<8400 { click[i] = Float((rng.next() - 0.5) * 1.6) }
check("digital silence has no speech", !TakeAudio([Float](repeating: 0, count: 48000)).hasSpeech)
check("steady room noise has no speech", !TakeAudio(roomNoise).hasSpeech)
check("a 25 ms click in room noise has no speech", !TakeAudio(click).hasSpeech)
check("100 ms of audio has no speech", !TakeAudio([Float](repeating: 0.1, count: 1600)).hasSpeech)

// MARK: 2. Archived takes

let takesDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
    .appendingPathComponent("SimpleDictation/takes")
let names = ((try? FileManager.default.contentsOfDirectory(atPath: takesDir.path)) ?? [])
    .filter { $0.hasSuffix(".wav") }.map { String($0.dropLast(4)) }.sorted()
guard !names.isEmpty, loadEngine() else {
    print("\nNo archived takes (or no engine); audio replay skipped.")
    print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED"); exit(failures == 0 ? 0 : 1)
}
let takes: [(String, [Float])] = names.map { ($0, readWav16(takesDir.appendingPathComponent($0 + ".wav"))) }.filter { $0.1.count > 8000 }
let refs = (try? JSONSerialization.jsonObject(with: Data(contentsOf: takesDir.appendingPathComponent("refs.json"))) as? [String: String]) ?? [:]

/// A take's own room noise: its quietest half second, if that half second is steady.
func ownNoise(_ s: [Float]) -> [Float]? {
    let lv = TakeAudio(s).levels; let win = 25
    guard lv.count > win else { return nil }
    var best = 0; var bestSum = Float.greatestFiniteMagnitude; var sum = lv[0..<win].reduce(0, +)
    for i in 0...(lv.count - win) {
        if i > 0 { sum += lv[i + win - 1] - lv[i - 1] }
        if sum < bestSum { bestSum = sum; best = i }
    }
    let w = lv[best..<(best + win)]
    guard (w.max() ?? 0) - (w.min() ?? 0) < 8 else { return nil }   // speech or breath in it: not usable
    return Array(s[(best * 320)..<((best + win) * 320)])
}
func tile(_ noise: [Float], seconds: Double, after s: [Float] = []) -> [Float] {
    var out = s; var need = Int(seconds * 16000)
    while need > 0 { let k = min(need, noise.count); out.append(contentsOf: noise[0..<k]); need -= k }
    return out
}
let quiet: [(String, [Float], [Float])] = takes.compactMap { t in ownNoise(t.1).map { (t.0, t.1, $0) } }

print("\n== Replay of \(takes.count) archived takes ==")
var cleanBefore: [String: String] = [:], cleanAfter: [String: String] = [:]
var unchanged = 0, baseErr = 0, fixErr = 0, refWords = 0, audioSeconds = 0.0
var t0 = Date()
for (name, s) in takes { cleanBefore[name] = before(s); audioSeconds += Double(s.count) / 16000 }
let secondsBefore = Date().timeIntervalSince(t0)
t0 = Date(); engineCalls = 0
for (name, s) in takes { cleanAfter[name] = after(s) }
let secondsAfter = Date().timeIntervalSince(t0); let callsAfter = engineCalls
for (name, _) in takes {
    let b = cleanBefore[name]!, f = cleanAfter[name]!
    if words(b) == words(f) { unchanged += 1 } else if verbose { print("  changed \(name)\n     was: \(b)\n     now: \(f)") }
    if let r = refs[name] { let rw = words(r); refWords += rw.count; baseErr += wordErrors(rw, words(b)); fixErr += wordErrors(rw, words(f)) }
}
print("  the new handling leaves \(unchanged) of \(takes.count) real takes word-for-word the same")
print(String(format: "  speed over %.0f s of audio: %.2f s before, %.2f s after (%d engine passes for %d takes)",
             audioSeconds, secondsBefore, secondsAfter, callsAfter, takes.count))
check("no real take loses words", takes.allSatisfy { words(cleanAfter[$0.0]!).count >= words(cleanBefore[$0.0]!).count - 1 })
if refWords > 0 {
    print(String(format: "  word errors against refs.json: before %d/%d (%.1f%%), after %d/%d (%.1f%%)",
                 baseErr, refWords, 100 * Double(baseErr) / Double(refWords), fixErr, refWords, 100 * Double(fixErr) / Double(refWords)))
    check("word error rate is where it was (within 3 words)", fixErr <= baseErr + 3)
}

print("\n== Bug: a silent tail makes the engine invent or rewrite words ==")
print("  (\(quiet.count) of \(takes.count) takes have a steady half second of their own room noise to extend them with)")
for tail in [3.0, 6.0, 10.0, 20.0] {
    var broke = 0, stillBroke = 0; var example = ""
    for (name, s, noise) in quiet {
        let padded = tile(noise, seconds: tail, after: s)
        let b = before(padded)
        if !holds(cleanBefore[name]!, b) { broke += 1; if example.isEmpty { example = "…" + String(b.suffix(46)) } }
        let a = after(padded)
        if !holds(cleanAfter[name]!, a) {
            stillBroke += 1
            if verbose { print("    not healed \(name)\n       clean: \(cleanAfter[name]!)\n       fixed: \(a)") }
        }
    }
    print("  +\(Int(tail)) s tail: corrupted before \(broke)/\(quiet.count)\(example.isEmpty ? "" : " (\(example))"), after \(stillBroke)/\(quiet.count)")
    check("a \(Int(tail)) s tail corrupts at most one take, and fewer than before", stillBroke <= 1 && stillBroke <= broke)
}

print("\n== Bug: a take with no speech in it still produces text ==")
for seconds in [1.0, 3.0, 10.0] {
    var b = 0, a = 0; var example = ""
    for (_, _, noise) in quiet {
        let noiseOnly = tile(noise, seconds: seconds)
        let t = before(noiseOnly)
        if !t.isEmpty { b += 1; if example.isEmpty { example = t } }
        if !after(noiseOnly).isEmpty { a += 1 }
    }
    print("  \(Int(seconds)) s of room noise: text came back before in \(b)/\(quiet.count)\(example.isEmpty ? "" : " (\"\(example)\")"), after in \(a)/\(quiet.count)")
    check("\(Int(seconds)) s of room noise delivers nothing", a == 0)
}

print("\n== Short takes with real speech are kept ==")
var rng2 = Rng(s: 11)
for len in [0.6, 0.9] {
    var heard = 0, kept = 0
    for (_, s, noise) in quiet where s.count > 16000 * 4 {
        for _ in 0..<2 {
            let start = Int(rng2.next() * Double(s.count - Int(len * 16000) - 16000)) + 8000
            let slice = Array(s[start..<(start + Int(len * 16000))])
            guard TakeAudio(slice).hasSpeech else { continue }
            let sliver = Array(noise.prefix(4800)) + slice
            guard !before(sliver).isEmpty else { continue }
            heard += 1
            if !after(sliver).isEmpty { kept += 1 }
            else if verbose {
                let a = TakeAudio(sliver); let e = engine(sliver)
                print("    dropped: \"\(e.text)\" [\(TakeFinisher.finish(samples: sliver, engine: engine).note)] room \(Int(a.room)) peak \(Int(a.peak)) words \(e.words.map { String(format: "%@ %.2f-%.2f", $0.text, $0.start, $0.end) })")
            }
        }
    }
    print("  \(len) s slices of real speech: \(kept) of \(heard) still delivered")
    check("\(len) s takes with speech are not thrown away", kept == heard)
}
print(failures == 0 ? "\nALL PASSED" : "\n\(failures) FAILED")
exit(failures == 0 ? 0 : 1)
