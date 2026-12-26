import PlatformServices
import XCTest

final class DesktopFileRulesTests: XCTestCase {
    func testOnlyBidiControlsAreReplacedInASuggestedName() {
        for rules in [DesktopFileRules.linux, .windows] {
            func suggestion(_ name: String, _ extensions: [String]? = nil) -> String? {
                rules.suggestedName(for: PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: extensions))
            }
            for control in ["\u{61C}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"] {
                XCTAssertEqual(suggestion("photo_\(control)gnp.js"), "photo__gnp.js")
            }
            for name in ["تقرير.pdf", "מסמך.pdf", "می\u{200C}خواهم.txt", "👨‍👩‍👧‍👦.png", "e\u{301}te\u{301}.txt"] {
                XCTAssertEqual(suggestion(name).map { Array($0.utf8) }, Array(name.utf8))
            }
            XCTAssertEqual(suggestion("photo\u{202E}gnp", ["sh"]), "photo_gnp.sh")
            XCTAssertEqual(suggestion("photo.png\u{202E}", ["png"]), "photo.png_.png")
            XCTAssertEqual(suggestion("photo", ["\u{202E}gnp"]), "photo")
            XCTAssertNil(rules.filter(["\u{202E}gnp"]))
            XCTAssertEqual(suggestion(String(repeating: "a", count: 260) + "\u{202E}gnp.js"), String(repeating: "a", count: 252) + ".js")
            XCTAssertEqual(suggestion("." + String(repeating: "a", count: 260)), "." + String(repeating: "a", count: 254))
        }
    }

    func testAnExtensionCountsOnceInEveryCaseTheSystemIgnores() {
        let offered = [".PNG", "png", "é", "É", "e\u{301}", "tar.gz", "a b", "a\u{7F}", "a\u{85}"]
        XCTAssertEqual(DesktopFileRules.linux.filter(offered)?.extensions, ["PNG", "é", "É", "é", "tar.gz"])
        XCTAssertEqual(DesktopFileRules.windows.filter(offered)?.extensions, ["PNG", "é", "tar.gz"])
        for name in ["note.É", "note.e\u{301}"] {
            let request = PlatformSavePanelRequest(nameFieldStringValue: name, allowedFileExtensions: ["é"])
            XCTAssertEqual(DesktopFileRules.linux.suggestedName(for: request), name + ".é")
            XCTAssertEqual(DesktopFileRules.windows.suggestedName(for: request), name)
        }
    }
}
