import AppKit
import InputView

enum ChatComposerSendBench {
    static func run() -> Bool {
        _ = NSApplication.shared
        let fixtures: [(String, String, [ChatTextInputAttribute], Int)] = [
            ("short", "See you at the station!", [], 0),
            ("paragraph", String(repeating: "Meet me at the station after work. ", count: 8), [], 0),
            ("unicode", String(repeating: "До встречи в метро 👋🏽 ", count: 8), [], 0),
            ("styled", "Read the link and the code", [.url(9 ..< 13, "https://example.org"), .code(22 ..< 26)], 2),
            ("formatted", "See **platform two** at `16:30`, or ||later||.", [], 1),
            ("fenced", "Code: ```swift\nlet station = \"🚉\"\n```.", [], 1),
            ("mixed", String(repeating: "Text **bold**. __italic__. ~~del~~. ||hidden||. `code`. ", count: 32), [], 32),
        ]
        for (name, text, attributes, literalCount) in fixtures {
            let range = NSRange(location: 0, length: text.utf16.count)
            let draft = ChatTextInputState(inputText: text, selectionRange: 0 ..< 0, attributes: attributes)
            guard draft.literalRanges.count == literalCount else { return false }
            let expected = draft.subInputState(from: range)
            let expectedCount = expected.inputText.utf16.count + expected.attributes.count + literalCount
            let iterations = max(12, 4000 / range.length)
            var count = 0
            let start = Measure.counters().instructions
            for _ in 0 ..< iterations {
                count += autoreleasepool {
                    let literals = draft.literalRanges
                    let result = draft.subInputState(from: range)
                    return literals.count + result.inputText.utf16.count + result.attributes.count
                }
            }
            let instructions = (Measure.counters().instructions - start) / Double(iterations)
            guard count == iterations * expectedCount, instructions > 0 else { return false }
            print("\(name) mainMInstr=\(instructions) literalRanges=\(literalCount)")
        }
        return true
    }
}
