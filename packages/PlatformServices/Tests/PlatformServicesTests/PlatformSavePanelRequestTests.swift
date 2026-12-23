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
        XCTAssertFalse(suggested("a//é").isEmpty)
        XCTAssertFalse(suggested("a///a//").isEmpty)
        XCTAssertEqual(suggested("a//é.mov"), "a//é.mov")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "clip").nameFieldStringValue, "clip")
    }
}
