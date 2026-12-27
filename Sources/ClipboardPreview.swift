import Foundation

/// One-line label for a clipboard entry: collapses whitespace, keeps the head and the last two words.
enum ClipboardPreview {
    static func format(_ text: String, length: Int) -> String {
        let oneLine = text.components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }.joined(separator: " ")
        if oneLine.count <= length { return oneLine }
        var tail = oneLine.split(separator: " ").suffix(2).joined(separator: " ")
        // One very long last "word" (a URL, a path) must not eat the whole label.
        let maxTail = max(8, length / 2)
        if tail.count > maxTail { tail = String(tail.suffix(maxTail)) }
        let headLength = max(8, length - tail.count)
        let head = String(oneLine.prefix(headLength)).trimmingCharacters(in: .whitespaces)
        return head + " ... " + tail
    }
}
