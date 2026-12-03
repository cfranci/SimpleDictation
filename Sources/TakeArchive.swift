import Foundation
import AppKit

/// Opt-in archive of dictation takes for accuracy work: the audio plus what
/// each recognizer made of it. OFF unless the `archiveTakes` default is set
/// (`defaults write com.simpledictation.app archiveTakes -bool true`), so a
/// normal install never keeps anyone's voice. Everything stays on this Mac in
/// Application Support/SimpleDictation/takes, owner-readable only, and is
/// pruned by age and total size on every save.
enum TakeArchive {
    static var enabled: Bool { UserDefaults.standard.bool(forKey: "archiveTakes") }

    /// Size cap in megabytes (default 300) and age cap in days (default 14).
    private static var maxBytes: Int {
        let mb = UserDefaults.standard.integer(forKey: "archiveTakesMaxMB")
        return (mb > 0 ? mb : 300) * 1_048_576
    }
    private static var maxAge: TimeInterval {
        let days = UserDefaults.standard.integer(forKey: "archiveTakesMaxDays")
        return Double(days > 0 ? days : 14) * 86_400
    }

    static var directory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("SimpleDictation/takes", isDirectory: true)
    }

    private static let queue = DispatchQueue(label: "com.simpledictation.takearchive", qos: .utility)

    static func save(samples: [Float], engine: String, raw: String, delivered: String,
                     caption: String, mic: String, keywords: [String], note: String = "") {
        let now = Date()
        let frontApp = NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""
        queue.async {
            let fm = FileManager.default
            let dir = directory
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                    attributes: [.posixPermissions: 0o700])
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.timeZone = TimeZone(identifier: "UTC")
            fmt.dateFormat = "yyyyMMdd-HHmmss-SSS"
            let base = dir.appendingPathComponent(fmt.string(from: now))

            // 16-bit PCM: half the size of the float take, no audible loss for speech.
            var pcm = Data(capacity: samples.count * 2)
            for s in samples {
                let v = Int16(max(-1, min(1, s)) * 32767)
                withUnsafeBytes(of: v.littleEndian) { pcm.append(contentsOf: $0) }
            }
            var wav = Data()
            func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
            wav.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + pcm.count))
            wav.append(contentsOf: Array("WAVEfmt ".utf8)); le(UInt32(16))
            le(UInt16(1)); le(UInt16(1)); le(UInt32(16000)); le(UInt32(32000)); le(UInt16(2)); le(UInt16(16))
            wav.append(contentsOf: Array("data".utf8)); le(UInt32(pcm.count))
            wav.append(pcm)

            let meta: [String: Any] = [
                "time": ISO8601DateFormatter().string(from: now),
                "seconds": Double(samples.count) / 16000,
                "engine": engine,
                "raw": raw,
                "delivered": delivered,
                "appleCaption": caption,
                "mic": mic,
                "keywords": keywords,
                "note": note,
                "frontApp": frontApp,
                "appVersion": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            ]
            let wavURL = base.appendingPathExtension("wav")
            let jsonURL = base.appendingPathExtension("json")
            try? wav.write(to: wavURL, options: .atomic)
            if let json = try? JSONSerialization.data(withJSONObject: meta, options: [.prettyPrinted, .sortedKeys]) {
                try? json.write(to: jsonURL, options: .atomic)
            }
            for url in [wavURL, jsonURL] {
                try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            }
            prune(now: now)
        }
    }

    /// Drop takes older than the age cap, then the oldest until under the size cap.
    private static func prune(now: Date) {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: directory,
                includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        // File names sort by time, so a take's wav and json stay together.
        let takes = files.filter { ["wav", "json"].contains($0.pathExtension) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        var kept: [(url: URL, size: Int)] = []
        for url in takes {
            let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            let age = now.timeIntervalSince(v?.contentModificationDate ?? now)
            if age > maxAge { try? fm.removeItem(at: url) } else { kept.append((url, v?.fileSize ?? 0)) }
        }
        var total = kept.reduce(0) { $0 + $1.size }
        var i = 0
        while total > maxBytes, i < kept.count {
            try? fm.removeItem(at: kept[i].url)
            total -= kept[i].size
            i += 1
        }
    }
}
