@testable import DocumentImportCore
import XCTest

final class DocumentRecognitionProgressTests: XCTestCase {
    func testProgressCoalescingFramerateInvalidFilterAndCancellation() {
        var burst: [Double] = []
        let burstProgress = DocumentRecognitionProgress(now: { 0 }) { burst.append($0) }
        for step in 0 ... 1000 { burstProgress.update(Double(step) / 1000) }
        XCTAssertEqual(burst, [0, 1])

        var now: UInt64 = 0, framed: [Double] = []
        let framedProgress = DocumentRecognitionProgress(now: { now }) { framed.append($0) }
        framedProgress.update(0.1)
        now = 16_666_666; framedProgress.update(0.2); XCTAssertEqual(framed, [0.1])
        now = 16_666_667; framedProgress.update(0.3); XCTAssertEqual(framed, [0.1, 0.3])
        now = 16_666_668; framedProgress.update(1); XCTAssertEqual(framed, [0.1, 0.3, 1])

        var terminalNow: UInt64 = 0, terminal: [Double] = []
        let terminalProgress = DocumentRecognitionProgress(now: { terminalNow }) { terminal.append($0) }
        for _ in 0 ..< 100 { terminalProgress.update(1); terminalNow += 20_000_000 }
        XCTAssertEqual(terminal, [1])

        var filtered: [Double] = []
        let filterProgress = DocumentRecognitionProgress(now: { 0 }) { filtered.append($0) }
        for fraction in [Double.nan, .infinity, -.infinity, -0.1, 1.1] { filterProgress.update(fraction) }
        XCTAssertTrue(filtered.isEmpty)
        filterProgress.update(0.5); filterProgress.update(1); XCTAssertEqual(filtered, [0.5, 1])

        var active = true, cancelNow: UInt64 = 0, cancelled: [Double] = []
        let cancelProgress = DocumentRecognitionProgress(now: { cancelNow }) { if active { cancelled.append($0) } }
        cancelProgress.update(0.1); active = false; cancelNow = 50_000_000
        cancelProgress.update(0.5); cancelProgress.update(1); XCTAssertEqual(cancelled, [0.1])
    }

}
