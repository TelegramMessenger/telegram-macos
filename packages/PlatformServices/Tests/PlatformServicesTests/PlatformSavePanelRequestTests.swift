import PlatformServices
import XCTest

final class PlatformSavePanelRequestTests: XCTestCase {
    func testSuggestedVideoNameUsesExtensionOnlyWhenMissing() {
        func suggested(_ name: String) -> String {
            PlatformSavePanelRequest(nameFieldStringValue: name, fallbackFileExtension: "mp4").nameFieldStringValue
        }
        XCTAssertEqual(suggested("clip"), "clip.mp4")
        XCTAssertEqual(suggested("clip.MOV"), "clip.MOV")
        XCTAssertEqual(suggested(""), "")
        XCTAssertEqual(suggested("a//é"), "a/é.mp4")
        XCTAssertEqual(suggested("//////é"), "/é.mp4")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "clip").nameFieldStringValue, "clip")
    }

    func testOnlyBidiControlsAreReplaced() {
        let controls: [Unicode.Scalar] = ["\u{61C}", "\u{200E}", "\u{200F}", "\u{202A}", "\u{202B}", "\u{202C}", "\u{202D}", "\u{202E}", "\u{2066}", "\u{2067}", "\u{2068}", "\u{2069}"]
        for control in controls {
            let request = PlatformSavePanelRequest(nameFieldStringValue: "a\(control)b.exe")
            XCTAssertEqual(request.withoutBidiControls.nameFieldStringValue, "a_b.exe")
            XCTAssertEqual(request.nameFieldStringValue, "a\(control)b.exe")
        }
        for name in ["", "שלום.pdf", "می\u{200C}خواهم.docx", "👨\u{200D}👩\u{200D}👧.png", "e\u{301}te\u{301}.txt"] {
            XCTAssertEqual(Array(PlatformSavePanelRequest(nameFieldStringValue: name).withoutBidiControls.nameFieldStringValue.unicodeScalars), Array(name.unicodeScalars))
        }
    }
}
