import LoomCore
import XCTest

final class EmojiSkinToneTests: XCTestCase {
    func testThePanelOffersEverySkinToneOfUnicode() throws {
        let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../Strings/Tests/StringsTests/Fixtures/skin-tones.txt")
        let runtime = LoomRustSession(document: try PickerDocument.compiled("emoji.glyphs", adding: """

            state wrong = ["not run"]
            on compare(reference) {
                wrong = reduce(skinTones(), [], (all, tone) => all + filter(splitWhitespace(replace(reference, "🏻", tone)), emoji =>
                    !contains(map(skinVariants(emoji), "emoji"), emoji)))
            }
            Text("")
            """), libraries: .standard, trust: .app)
        XCTAssertTrue(runtime.handle("compare", [.string(try String(contentsOf: fixture, encoding: .utf8))]))
        XCTAssertEqual(runtime.value(of: "wrong"), .list([]))
    }
}
