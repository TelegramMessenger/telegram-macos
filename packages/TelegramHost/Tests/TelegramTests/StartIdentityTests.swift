@testable import TelegramStart
import XCTest

final class StartIdentityTests: XCTestCase {
    func testTheProgramIsNotLoomDesktopAndKnowsItsEarlierId() {
        XCTAssertEqual(StartIdentity.name, "Telegram")
        XCTAssertNotEqual(StartIdentity.id, StartIdentity.earlierID)
        XCTAssertEqual(StartIdentity.earlierID, "org.telegram.loom.desktop", "the id of LoomDesktop, under which an existing profile keeps its key")
    }

    func testTheIdIsAValidAppUserModelId() {
        XCTAssertLessThanOrEqual(StartIdentity.id.count, 128)
        XCTAssertFalse(StartIdentity.id.contains(" "))
        XCTAssertTrue(StartIdentity.id.contains("."))
    }
}
