import Testing

/// Characterizes the menu label for a clipboard entry (behavior moved out of the
/// menu-bar controller in Round 3 without change).
struct ClipboardPreviewTests {
    @Test("REQ-015#1c07 short entries only have whitespace collapsed")
    func shortEntryIsCollapsed() {
        #expect(ClipboardPreview.format("  hello \n  world \t", length: 58) == "hello world")
    }

    @Test("REQ-015#1c07 long entries keep the head and the last two words")
    func longEntryKeepsHeadAndTail() {
        let text = "one two three four five six seven eight nine ten"
        #expect(ClipboardPreview.format(text, length: 30) == "one two three four fiv ... nine ten")
    }

    @Test("REQ-015#1c07 an over-long last word is truncated so it cannot eat the label")
    func longLastWordIsTruncated() {
        let text = "aaa bbb " + String(repeating: "x", count: 40)
        #expect(ClipboardPreview.format(text, length: 20) == "aaa bbb xx ... xxxxxxxxxx")
    }
}
