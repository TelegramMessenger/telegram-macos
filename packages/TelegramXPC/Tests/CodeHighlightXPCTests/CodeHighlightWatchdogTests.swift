import IOSurface
import XCTest
@testable import CodeHighlightServer
import CodeHighlightXPC

final class CodeHighlightWatchdogTests: XCTestCase {
    private func requestMarker() throws -> CodeHighlightLimits.Marker {
        try XCTUnwrap(CodeHighlightLimits.marker(try XCTUnwrap(CodeHighlightLimits.makeBoard()), slot: 0))
    }

    func testWatchdogBudgetExpiryIndependentFireAndIdleQuiet() throws {
        var time: TimeInterval = 0, terminations = 0
        let marker = try requestMarker()
        let wd = CodeHighlightWatchdog(limit: 0.2, clock: { time }, terminate: { terminations += 1 })
        wd.guarded(marker: marker) {
            XCTAssertEqual(marker.value, CodeHighlightLimits.boardSlotBusy)
            time = 0.199; wd.check(); XCTAssertEqual(terminations, 0)
            time = 0.2; wd.check(); XCTAssertEqual(terminations, 1); XCTAssertEqual(marker.value, CodeHighlightLimits.boardSlotCulprit)
            wd.check(); XCTAssertEqual(terminations, 1)
        }
        XCTAssertEqual(marker.value, CodeHighlightLimits.boardSlotCulprit)
        time = 10; wd.check(); XCTAssertEqual(terminations, 1)

        var t2: TimeInterval = 0, term2 = 0
        let clean = CodeHighlightWatchdog(limit: 0.2, clock: { t2 }, terminate: { term2 += 1 }), cm = try requestMarker()
        clean.guarded(marker: cm) { XCTAssertEqual(cm.value, 1); t2 = 0.1 }; XCTAssertEqual(cm.value, 0)
        t2 = 0.25; clean.guarded(marker: nil) { clean.check(); t2 = 0.4; clean.check() }; t2 = 1; clean.check(); XCTAssertEqual(term2, 0)

        let expired = expectation(description: "watchdog"), done = DispatchSemaphore(value: 0), started = DispatchTime.now().uptimeNanoseconds
        let live = CodeHighlightWatchdog(limit: 0.2, terminate: {
            let ms = Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000
            XCTAssertGreaterThanOrEqual(ms, 195); XCTAssertLessThan(ms, 500); expired.fulfill(); done.signal()
        })
        live.start()
        DispatchQueue.global().async { live.guarded(marker: nil) { XCTAssertEqual(done.wait(timeout: .now() + 1), .success) } }
        wait(for: [expired], timeout: 1)

        let idle = CodeHighlightWatchdog(limit: 0.05, terminate: { XCTFail("idle must not terminate") })
        idle.start(); Thread.sleep(forTimeInterval: 0.08); XCTAssertEqual(idle.timerFireCount, 0)
        idle.guarded(marker: nil) {}; Thread.sleep(forTimeInterval: 0.08); XCTAssertEqual(idle.timerFireCount, 0)
    }

    func testCrashMarkerNestingAndBoardSizeRejection() throws {
        CodeHighlightCrashMarker.install(); XCTAssertTrue(CodeHighlightCrashMarker.installed)
        let outer = try requestMarker(), inner = try requestMarker()
        CodeHighlightCrashMarker.withMarker(outer) {
            CrashSignalProbe.markCurrentAsCulprit(); XCTAssertEqual(outer.value, 2); XCTAssertEqual(inner.value, 0)
            CodeHighlightCrashMarker.withMarker(inner) { CrashSignalProbe.markCurrentAsCulprit(); XCTAssertEqual(inner.value, 2) }
            outer.value = 0; CrashSignalProbe.markCurrentAsCulprit(); XCTAssertEqual(outer.value, 2)
            outer.value = 0; CodeHighlightCrashMarker.withMarker(nil) { CrashSignalProbe.markCurrentAsCulprit() }; XCTAssertEqual(outer.value, 0)
        }
        outer.value = 0; CrashSignalProbe.markCurrentAsCulprit(); XCTAssertEqual(outer.value, 0)

        let small = try XCTUnwrap(IOSurface(properties: [.width: 16, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64]))
        XCTAssertNil(CodeHighlightLimits.marker(small, slot: 0))
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data(count: 12), board: small), -1)
        XCTAssertNil(CodeHighlightLimits.readReply(1, board: small))
        let board = try XCTUnwrap(CodeHighlightLimits.makeBoard())
        XCTAssertNil(CodeHighlightLimits.marker(board, slot: 1))
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data(count: 11), board: board), -1)
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data(count: CodeHighlightLimits.maximumReplyBytes + 12), board: board), -1)
        XCTAssertEqual(CodeHighlightLimits.writeReply(Data(), board: board), 0)
        XCTAssertEqual(CodeHighlightLimits.readReply(0, board: board), Data())
        XCTAssertNil(CodeHighlightLimits.readReply(-1, board: board))
        XCTAssertNil(CodeHighlightLimits.readReply(Int32(CodeHighlightLimits.maximumSpans + 1), board: board))
        XCTAssertEqual(CodeHighlightLimits.readReply(Int32(CodeHighlightLimits.maximumSpans), board: board)?.count, CodeHighlightLimits.maximumReplyBytes)
    }
}
