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
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "clip").nameFieldStringValue, "clip")
    }

    func testSuggestedVideoNameHandlesRepeatedSlashesAndUnicode() {
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "a//é", fallbackFileExtension: "mp4").nameFieldStringValue, "a//é.mp4")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "a///a//", fallbackFileExtension: "mp4").nameFieldStringValue, "a///a.mp4")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "a//é.MOV", fallbackFileExtension: "mp4").nameFieldStringValue, "a//é.MOV")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "foo.txt/", fallbackFileExtension: "mp4").nameFieldStringValue, "foo.txt/")
        XCTAssertEqual(PlatformSavePanelRequest(nameFieldStringValue: "///", fallbackFileExtension: "mp4").nameFieldStringValue, "///")
    }
}
