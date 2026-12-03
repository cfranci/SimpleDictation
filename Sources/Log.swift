import Foundation

/// The app's one diagnostic log.
///
/// Rules it enforces:
/// - What the user said, typed or copied is never written unless they turn on
///   `debugLogTranscripts` themselves. Without it a transcript is logged as its
///   length only.
/// - The file lives in the user's own Library/Logs, readable by them alone.
///   It used to be /tmp/simpledictation.log, which every account and every
///   process on the Mac could read, and it held every caption word.
/// - It cannot grow without bound: at 1 MB it rolls over to one ".1" file.
///
/// To capture transcripts while chasing a bug:
///   defaults write com.simpledictation.app debugLogTranscripts -bool YES
enum Log {
    static let transcriptsKey = "debugLogTranscripts"
    private static let maxBytes: UInt64 = 1_000_000
    private static let queue = DispatchQueue(label: "com.simpledictation.log")
    private static let legacyPath = "/tmp/simpledictation.log"

    static var directory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/SimpleDictation", isDirectory: true)
    }
    static var url: URL { directory.appendingPathComponent("simpledictation.log") }

    static var includesTranscripts: Bool { UserDefaults.standard.bool(forKey: transcriptsKey) }

    /// A line with no user content in it.
    static func write(_ message: String) {
        NSLog("[SimpleDictation] %@", message)
        append(message)
    }

    /// A line about something the user said, typed or copied. The words are
    /// kept only when the user has opted in.
    static func text(_ label: String, _ content: String) {
        write("\(label): \(redacted(content))")
    }

    static func redacted(_ content: String) -> String {
        includesTranscripts ? content : "<\(content.count) chars>"
    }

    /// Delete the old world-readable log. Called once at launch.
    static func removeLegacyLog() {
        queue.async { try? FileManager.default.removeItem(atPath: legacyPath) }
    }

    private static func append(_ message: String) {
        let line = "\(Date()): \(message)\n"
        queue.async {
            let fm = FileManager.default
            let path = url.path
            if !fm.fileExists(atPath: path) {
                try? fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                        attributes: [.posixPermissions: 0o700])
                fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
            } else if let size = (try? fm.attributesOfItem(atPath: path))?[.size] as? UInt64, size > maxBytes {
                let old = path + ".1"
                try? fm.removeItem(atPath: old)
                try? fm.moveItem(atPath: path, toPath: old)
                fm.createFile(atPath: path, contents: nil, attributes: [.posixPermissions: 0o600])
            }
            guard let handle = FileHandle(forWritingAtPath: path), let data = line.data(using: .utf8) else { return }
            handle.seekToEndOfFile()
            handle.write(data)
            handle.closeFile()
        }
    }
}
