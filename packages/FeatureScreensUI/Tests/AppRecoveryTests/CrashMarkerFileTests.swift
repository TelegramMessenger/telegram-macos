import AppRecovery
import Foundation
import XCTest

final class CrashMarkerFileTests: XCTestCase {
    private let folder = NSTemporaryDirectory() + "CrashMarkerFileTests-" + UUID().uuidString

    override func setUpWithError() throws { try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true) }
    override func tearDown() { try? FileManager.default.removeItem(atPath: folder) }

    private func read(_ contents: String) throws -> CrashMarker? {
        try contents.write(toFile: folder + "/crashhandler-signal", atomically: true, encoding: .utf8)
        return readCrashMarker(folder: folder)
    }

    func testTheMarkerOfTheLastRunIsReadAndCleared() throws {
        XCTAssertNil(readCrashMarker(folder: folder))
        let marker = try XCTUnwrap(read("11 3\nbundle 283288\nqueue org.telegram.work\nthread mtproto-1\n"))
        XCTAssertEqual([marker.bundleVersion, marker.queueLabel, marker.threadName], ["283288", "org.telegram.work", "mtproto-1"])
        XCTAssertTrue(marker.signal == 11 && marker.elapsed == 3 && marker.isInstantCrash)
        XCTAssertNotNil(marker.crashedRun(onThread: { $0 == "mtproto-1" }, orQueue: { _ in false }))
        XCTAssertNil(marker.crashedRun(onThread: { _ in false }, orQueue: { _ in false }))
        clearCrashMarker(folder: folder)
        XCTAssertNil(readCrashMarker(folder: folder))
    }

    func testAnOldOrBrokenMarkerNamesNoRun() throws {
        let old = try XCTUnwrap(read("6 15"))
        XCTAssertFalse(old.isInstantCrash)
        XCTAssertNil(old.crashedRun(onThread: { _ in true }, orQueue: { _ in true }))
        for contents in ["", "6", "x 1\nbundle 1\n"] { XCTAssertNil(try read(contents)) }
    }
}
