import XCTest
@testable import DocumentServer

final class DocumentRecognitionProgressTransportTests: XCTestCase {
    func testProgressIsCoalescedBeforeCrossingXPC() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Sources/DocumentServer/DocumentService.swift")
        let text = try String(contentsOf: source)
        let start = try XCTUnwrap(text.range(of: "func recognize(_ surface:"))
        let end = try XCTUnwrap(text.range(of: "public enum DocumentSandbox", range: start.upperBound ..< text.endIndex))
        let route = String(text[start.lowerBound ..< end.lowerBound])
        XCTAssertTrue(route.contains("reportProgress ? DocumentRecognitionProgress"))
        XCTAssertTrue(route.contains("transport.update(fraction)"))
    }

    func testBurstKeepsFirstAndFinalWithoutSendingIntermediateFractions() {
        var sent: [Double] = []
        let progress = DocumentRecognitionProgress(now: { 0 }) { sent.append($0) }
        for step in 0 ... 1000 { progress.update(Double(step) / 1000) }
        XCTAssertEqual(sent.count, 2)
        XCTAssertEqual(sent.first, 0)
        XCTAssertEqual(sent.last, 1)
    }

    func testIntermediateProgressIsSentAtMostOncePerDisplayFrame() {
        var now: UInt64 = 0
        var sent: [Double] = []
        let progress = DocumentRecognitionProgress(now: { now }) { sent.append($0) }
        progress.update(0.1)
        now = 16_666_666
        progress.update(0.2)
        XCTAssertEqual(sent, [0.1])
        now = 16_666_667
        progress.update(0.3)
        XCTAssertEqual(sent, [0.1, 0.3])
        now = 16_666_668
        progress.update(1)
        XCTAssertEqual(sent, [0.1, 0.3, 1])
    }

    func testDuplicateTerminalFractionsDoNotFloodTransport() {
        var now: UInt64 = 0
        var sent: [Double] = []
        let progress = DocumentRecognitionProgress(now: { now }) { sent.append($0) }
        for _ in 0 ..< 100 {
            progress.update(1)
            now += 20_000_000
        }
        XCTAssertEqual(sent, [1])
    }

    func testInvalidFractionsNeverReachTransport() {
        var sent: [Double] = []
        let progress = DocumentRecognitionProgress(now: { 0 }) { sent.append($0) }
        for fraction in [Double.nan, .infinity, -.infinity, -0.1, 1.1] { progress.update(fraction) }
        XCTAssertTrue(sent.isEmpty)
        progress.update(0.5)
        progress.update(1)
        XCTAssertEqual(sent, [0.5, 1])
    }

    func testCancellationAndCompletedRequestCanSuppressTheFinalTransportUpdate() {
        var active = true
        var now: UInt64 = 0
        var sent: [Double] = []
        let progress = DocumentRecognitionProgress(now: { now }) { if active { sent.append($0) } }
        progress.update(0.1)
        active = false
        now = 50_000_000
        progress.update(0.5)
        progress.update(1)
        XCTAssertEqual(sent, [0.1])
    }
}
