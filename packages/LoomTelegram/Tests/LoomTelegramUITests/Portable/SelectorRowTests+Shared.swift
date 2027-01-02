import XCTest
@testable import LoomCompiler
@testable import LoomCore
@testable import LoomUI
@testable import LoomTools
import LoomTelegram

final class SelectorRowTests: WindowTestCase {
    func makeView(_ source: String) throws -> any LoomPageView {
        try mountTestView(testView(source), windows: &windows)
    }

    func testTapOnPressSurvivesTheBinaryRoundTrip() throws {
        let doc = try LoomCompiler.compile("Text(\"x\").tapOnPress().onTap { emit(\"a\") }")
        XCTAssertTrue(doc.uses(.tapOnPress))
        let decoded = try Document(data: doc.encoded())
        XCTAssertEqual(decoded, doc)
        let runtime = LoomRustSession(document: decoded)
        var flagged = false
        runtime.root.forEachDescendant { if $0.style.tapOnPress { flagged = true } }
        XCTAssertTrue(flagged || runtime.root.style.tapOnPress)
    }
}
