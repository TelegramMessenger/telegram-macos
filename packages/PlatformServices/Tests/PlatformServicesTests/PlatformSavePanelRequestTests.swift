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
}
