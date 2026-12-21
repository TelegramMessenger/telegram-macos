import LoomCore
import LoomTelegram
import XCTest
@testable import InputDataUI

final class LoomDocumentMenuLevelTests: XCTestCase {
    private func items(_ readers: [String]) -> [LoomMenuItem] {
        UITestBootstrap.install()
        return LoomMenuItem.parse(.list([
            .record(["title": .string("Reply"), "id": .string("reply")]),
            .record(["title": .string("Seen"), "id": .string("read"), "items": .list(readers.map { .record(["title": .string($0), "id": .string($0)]) })]),
        ]))
    }

    func testSubmenusKeepTheirLevelAcrossUpdatesSoAnOpenSubmenuTakesTheNewRows() {
        let session = LoomDocumentMenuSession(view: nil, leaves: [], sliderLine: "")
        let first = LoomMenuDocument.entries(items(["Ann"]), hasIcon: { _ in false }, sliderLine: "", level: session.level).entries
        let second = LoomMenuDocument.entries(items(["Ann", "Bob"]), hasIcon: { _ in false }, sliderLine: "", level: session.level).entries
        XCTAssertNil(first[0].source)
        XCTAssertNotNil(first[1].source)
        XCTAssertTrue(first[1].source === second[1].source)
        XCTAssertEqual(second[1].submenu.map(\.title), ["Ann", "Bob"])
        XCTAssertEqual(session.levelId(second[1].source), .string("read"))
        XCTAssertEqual(session.levelId(session), .null)
    }

    func testPublicEntriesLeaveSubmenusWithoutALevel() {
        let entries = LoomMenuDocument.entries(items(["Ann"]), hasIcon: { _ in false }).entries
        XCTAssertNil(entries[1].source)
    }

    func testMenuOptionsNameTheLoadMoreHandler() {
        let events = LoomMenuEvents(.record(["more": .string("readersMore"), "open": .string("opened")]))
        XCTAssertEqual(events.more, "readersMore")
        XCTAssertEqual(events.open, "opened")
        XCTAssertNil(LoomMenuEvents(.null).more)
    }
}
