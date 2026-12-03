import XCTest
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReviewRegressionTests: XCTestCase {
    func testColdRecognitionCanCompleteAfterMeasuredInitialization() {
        var time: TimeInterval = 0
        var terminations = 0
        let watchdog = DocumentWatchdog(limit: DocumentLimits.watchdog, clock: { time }, terminate: { terminations += 1 })
        watchdog.guarded(marker: nil) {
            time = 39.513
            watchdog.check()
            XCTAssertEqual(terminations, 0)
        }
        XCTAssertEqual(terminations, 0)
    }

    func testSixKDisplayedImageRetainsFullResolutionRecognition() {
        XCTAssertTrue(DocumentLimits.validPixels(width: 6000, height: 3375, bytesPerRow: 24000))
        XCTAssertGreaterThanOrEqual(DocumentLimits.maximumPendingBytes, 6000 * 3375 * 4)
    }

    func testInvalidPageCannotPoisonValidPageRequest() {
        let data = Data("same valid single-page PDF".utf8)
        XCTAssertNotEqual(DocumentClient.pdfDigest(data: data, page: 1, width: 300, height: 200), DocumentClient.pdfDigest(data: data, page: 0, width: 300, height: 200))
        XCTAssertNotEqual(DocumentClient.pdfDigest(data: data, page: 0, width: 300, height: 200), DocumentClient.pdfDigest(data: data, page: 0, width: 200, height: 300))
    }

    func testPoisonSurvivesOverflowAndRestartWithoutBlockingHealthyInput() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let file = directory.appendingPathComponent("poison.bin")
        defer { try? FileManager.default.removeItem(at: directory) }
        var policy = DocumentFailurePolicy(file: file)
        let first = Data(repeating: 0, count: 32)
        for value in 0 ... DocumentFailurePolicy.maximumEntries {
            var key = Data(repeating: 0, count: 32)
            withUnsafeBytes(of: value) { key.replaceSubrange(0 ..< $0.count, with: $0) }
            policy.record(key)
        }
        XCTAssertTrue(policy.contains(first))
        let reloaded = DocumentFailurePolicy(file: file)
        XCTAssertTrue(reloaded.contains(first))
        XCTAssertFalse(reloaded.contains(Data(repeating: 255, count: 32)))
    }
}
