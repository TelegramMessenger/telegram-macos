import Foundation
import PlatformServices
import XCTest

final class PlatformFileLockTests: XCTestCase {
    private let file = FileManager.default.temporaryDirectory.appendingPathComponent("lock-" + UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: file) }

    func testOnlyOneHoldsTheLockUntilItLetsGo() throws {
        var first = try PlatformFileLock.hold(file.path)
        XCTAssertNotNil(first)
        XCTAssertNil(try PlatformFileLock.hold(file.path))
        first = nil
        XCTAssertNotNil(try PlatformFileLock.hold(file.path))
    }

    func testAMissingFolderIsNotTakenForAHeldLock() {
        XCTAssertThrowsError(try PlatformFileLock.hold(file.appendingPathComponent("lock").path)) { XCTAssertTrue($0 is PlatformFileLock.Unavailable) }
    }
}
