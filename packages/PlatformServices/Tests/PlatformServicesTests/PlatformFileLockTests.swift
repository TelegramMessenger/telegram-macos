import Foundation
import PlatformServices
import PlatformTestSupport
import XCTest

final class PlatformFileLockTests: XCTestCase {
    private lazy var file = temporaryFolder().appendingPathComponent("lock")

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
