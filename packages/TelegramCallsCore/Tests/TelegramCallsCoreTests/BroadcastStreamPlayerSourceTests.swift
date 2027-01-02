import MediaPlayerCore
import TelegramCore
import XCTest
@testable import TelegramCallsCore

final class BroadcastStreamPlayerSourceTests: XCTestCase {
    override class func setUp() {
        EngineTempBox.initializeShared(basePath: NSTemporaryDirectory() + UUID().uuidString, processType: "tests", launchSpecificId: 0)
    }

    private func file() -> EngineTempBoxFile { EngineTempBox.shared.tempFile(fileName: "part.mp4") }

    func testFilmsAreShownAsTheRulesListThem() {
        var shown: [[MediaPart]] = []
        let source = BroadcastStreamPlayerSource(show: { shown.append($0) })
        let first = file(), second = file()
        source.add((first, 1.02, "h264"), id: 1)
        source.add((second, nil, nil), id: 2)
        XCTAssertTrue(shown.isEmpty)
        source.publish([(1, 5, 6, 5), (2, 6, 7, 6.02)])
        XCTAssertEqual(shown.last?.map(\.startTime), [5, 6])
        XCTAssertEqual(shown.last?.map(\.endTime), [6, 7])
        XCTAssertEqual(shown.last?.map(\.offsetTime), [5, 6.02])
        XCTAssertEqual(shown.last?.map(\.codecName), ["h264", nil])
        XCTAssertEqual(shown.last?.map(\.file.path), [first.path, second.path])
    }

    func testAFilmThatLeavesTakesItsFileAlong() {
        func isThere(_ file: EngineTempBoxFile) -> Bool { FileManager.default.fileExists(atPath: (file.path as NSString).deletingLastPathComponent) }
        func isDeletedInTheBackground(_ file: EngineTempBoxFile) -> Bool {
            let end = Date(timeIntervalSinceNow: 30)
            while isThere(file), Date() < end { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.02)) }
            return !isThere(file)
        }
        var source: BroadcastStreamPlayerSource? = BroadcastStreamPlayerSource(show: { _ in })
        let first = file(), second = file()
        source?.add((first, 1, nil), id: 1)
        source?.add((second, 1, nil), id: 2)
        source?.remove(1)
        source?.remove(1)
        XCTAssertTrue(isThere(first))
        XCTAssertTrue(isDeletedInTheBackground(first))
        XCTAssertTrue(isThere(second))
        source = nil
        XCTAssertTrue(isDeletedInTheBackground(second))
    }
}
