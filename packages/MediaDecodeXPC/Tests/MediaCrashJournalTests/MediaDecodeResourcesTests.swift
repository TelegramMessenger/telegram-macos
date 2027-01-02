import Foundation
import MediaDecodeValidation
import XCTest

final class MediaDecodeResourcesTests: XCTestCase {
    func testSurfaceBudgetConcurrencyAndAudioFormatGuards() {
        let concurrent = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 10)
        DispatchQueue.concurrentPerform(iterations: 64) { _ = concurrent.reserve(owner: UUID(), surface: UInt32($0 + 1), bytes: 10) }
        XCTAssertEqual(concurrent.reservedBytes, 100)

        XCTAssertTrue(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 44100, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 2, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 0, channels: 1, expectedRate: 0, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 3, expectedRate: 48000, expectedChannels: 3))
    }

    func testWaitingForWorkingMemoryTimesOutCancelsAndResumes() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        let first = UUID(), second = UUID()
        for bytes in [0, -1, 101, Int.max] { XCTAssertFalse(budget.waitForWorking(owner: first, bytes: bytes, cancelled: { false })) }
        XCTAssertTrue(budget.waitForWorking(owner: first, bytes: 80, cancelled: { false }))
        XCTAssertTrue(budget.waitForWorking(owner: first, bytes: 60, cancelled: { false })); XCTAssertEqual(budget.reservedBytes, 60)
        XCTAssertFalse(budget.waitForWorking(owner: second, bytes: 10, cancelled: { true }))
        XCTAssertFalse(budget.waitForWorking(owner: second, bytes: 41, cancelled: { false })); XCTAssertEqual(budget.reservedBytes, 60)
        let waiting = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        var admitted = false
        DispatchQueue.global().async {
            while !admitted { admitted = budget.waitForWorking(owner: second, bytes: 100, cancelled: { waiting.signal(); return false }) }
            finished.signal()
        }
        XCTAssertEqual(waiting.wait(timeout: .now() + 5), .success); budget.releaseWorking(owner: first)
        XCTAssertEqual(finished.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(admitted); XCTAssertEqual(budget.reservedBytes, 100)
    }
}
