import Foundation
import MediaDecodeValidation
import XCTest

private let mebibyte = 1024 * 1024

final class MediaDecodeResourcesTests: XCTestCase {
    private static let hardwareWorking720 = 1280 * 768 * 4 + 2 * mebibyte
    private static let surface720 = 1280 * 768 * 3 / 2 + 16384

    func testEveryAdmittedStreamReceivesItsOutputHeadroom() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 432 * mebibyte, maximumSurfaceBytes: 128 * mebibyte, maximumResidentBytes: 448 * mebibyte, residentBytes: { 30 * mebibyte })
        var owners: [UUID] = []
        while owners.count < 64 {
            let owner = UUID()
            guard budget.reserveWorking(owner: owner, bytes: 4 * mebibyte) else { break }
            guard budget.resizeWorking(owner: owner, bytes: Self.hardwareWorking720, outputHeadroom: 6 * Self.surface720) else { budget.releaseWorking(owner: owner); break }
            budget.materializeWorking(owner: owner)
            owners.append(owner)
        }
        XCTAssertGreaterThan(owners.count, 13)
        var surface: UInt32 = 1, starved = 0
        for owner in owners {
            var granted = 0
            for _ in 0 ..< 5 { if budget.reserve(owner: owner, surface: surface, bytes: Self.surface720) { granted += 1 }; surface += 1 }
            if granted < 5 { starved += 1 }
        }
        XCTAssertEqual(starved, 0)
    }

    func testSurfaceHeadroomPendingAllocationsAndWorkingResize() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        let first = UUID(), second = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: first, bytes: 10, outputHeadroom: 20)); XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserve(owner: first, surface: 1, bytes: 10)); XCTAssertTrue(budget.reserve(owner: first, surface: 2, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 30)
        XCTAssertTrue(budget.reserveWorking(owner: second, bytes: 60)); XCTAssertTrue(budget.reserve(owner: first, surface: 3, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 100)
        XCTAssertFalse(budget.reserve(owner: first, surface: 4, bytes: 10))
        budget.release(owner: first, surface: 3); XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first, surface: 2); XCTAssertEqual(budget.reservedBytes, 90)
        XCTAssertTrue(budget.reserve(owner: first, surface: 5, bytes: 10)); XCTAssertEqual(budget.reservedBytes, 90)
        budget.release(owner: first); XCTAssertEqual(budget.reservedBytes, 90)
        budget.releaseWorking(owner: first); XCTAssertEqual(budget.reservedBytes, 60)
        budget.releaseWorking(owner: second); XCTAssertEqual(budget.reservedBytes, 0)

        let pending = MediaDecodeSurfaceBudget(maximumBytes: 40, maximumSurfaceBytes: 40)
        let owner = UUID()
        XCTAssertTrue(pending.reserveWorking(owner: owner, bytes: 10, outputHeadroom: 30))
        XCTAssertTrue(pending.reserveAllocation(owner: owner, bytes: 12)); XCTAssertEqual(pending.reservedBytes, 40)
        XCTAssertTrue(pending.reserve(owner: owner, surface: 9, bytes: 12)); XCTAssertEqual(pending.reservedBytes, 40)
        XCTAssertTrue(pending.reserveAllocation(owner: owner, bytes: 12)); pending.releaseAllocation(owner: owner); XCTAssertEqual(pending.reservedBytes, 40)
        pending.release(owner: owner); pending.releaseWorking(owner: owner); XCTAssertEqual(pending.reservedBytes, 0)

        let resize = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        XCTAssertTrue(resize.reserveWorking(owner: first, bytes: 4))
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10))
        XCTAssertFalse(resize.reserveWorking(owner: second, bytes: 40))
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 20, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 30)
        XCTAssertTrue(resize.reserveWorking(owner: second, bytes: 40))
        XCTAssertFalse(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 70)
        resize.releaseWorking(owner: second)
        XCTAssertTrue(resize.resizeWorking(owner: first, bytes: 60, outputHeadroom: 10)); XCTAssertEqual(resize.reservedBytes, 70)
    }

    func testStreamAndClientAdmissionReserveAudioSlotsAndEnforceLimits() {
        let budget = MediaDecodeStreamBudget(maximum: 8, reservedForAudio: 2)
        var video = 0
        while budget.reserve(audio: false) { video += 1 }
        XCTAssertEqual(video, 6)
        XCTAssertTrue(budget.reserve(audio: true)); XCTAssertTrue(budget.reserve(audio: true)); XCTAssertFalse(budget.reserve(audio: true))
        budget.release(audio: true); XCTAssertFalse(budget.reserve(audio: false)); XCTAssertTrue(budget.reserve(audio: true))
        budget.release(audio: false); XCTAssertTrue(budget.reserve(audio: false))

        let maximum = MediaDecodeLimits.maximumStreams, reserved = MediaDecodeLimits.audioReservedStreams
        XCTAssertGreaterThan(reserved, 0)
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved - 1, audioStreams: 0))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: true, streams: maximum - reserved, audioStreams: 0))
        XCTAssertTrue(MediaDecodeLimits.admits(audio: false, streams: maximum - reserved, audioStreams: 1))
        XCTAssertFalse(MediaDecodeLimits.admits(audio: true, streams: maximum, audioStreams: reserved))

        let global = MediaDecodeStreamBudget(maximum: 3), lock = NSLock()
        var admitted = 0
        DispatchQueue.concurrentPerform(iterations: 64) { _ in if global.reserve() { lock.lock(); admitted += 1; lock.unlock() } }
        XCTAssertEqual(admitted, 3); XCTAssertFalse(global.reserve())
        global.release(); XCTAssertTrue(global.reserve())
    }

    func testSurfaceBudgetConcurrencyRecyclingLeasesOwnershipAndAudioFormatGuards() {
        let concurrent = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 10)
        DispatchQueue.concurrentPerform(iterations: 64) { _ = concurrent.reserve(owner: UUID(), surface: UInt32($0 + 1), bytes: 10) }
        XCTAssertEqual(concurrent.reservedBytes, 100)

        let owner = UUID()
        let recycled = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100, maximumSurfacesPerOwner: 8)
        for _ in 0 ..< 21 { XCTAssertTrue(recycled.reserve(owner: owner, surface: 4, bytes: 100)) }
        XCTAssertEqual(recycled.reservedBytes, 100); XCTAssertFalse(recycled.reserve(owner: owner, surface: 5, bytes: 1))
        recycled.release(owner: owner); XCTAssertEqual(recycled.reservedBytes, 0); XCTAssertTrue(recycled.reserve(owner: UUID(), surface: 5, bytes: 100))

        let historical = MediaDecodeSurfaceBudget(maximumBytes: 1000, maximumSurfaceBytes: 1000, maximumSurfacesPerOwner: 8)
        for surface in UInt32(1) ... 100 {
            XCTAssertTrue(historical.reserve(owner: owner, surface: surface, bytes: Int(surface)))
            historical.release(owner: owner, surface: surface); XCTAssertEqual(historical.reservedBytes, 0)
        }

        let shared = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 100)
        XCTAssertTrue(shared.reserve(owner: owner, surface: 1, bytes: 100)); XCTAssertTrue(shared.reserve(owner: owner, surface: 1, bytes: 100))
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 100)
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 0)
        shared.release(owner: owner, surface: 1); XCTAssertEqual(shared.reservedBytes, 0)

        let owned = MediaDecodeSurfaceBudget(maximumBytes: 100, maximumSurfaceBytes: 50, maximumSurfacesPerOwner: 2)
        let first = UUID(), second = UUID()
        for size in [0, -1, 51, Int.max] { XCTAssertFalse(owned.reserve(owner: first, surface: 1, bytes: size)) }
        XCTAssertFalse(owned.reserve(owner: first, surface: 0, bytes: 10))
        XCTAssertTrue(owned.reserve(owner: first, surface: 1, bytes: 20)); XCTAssertFalse(owned.reserve(owner: first, surface: 1, bytes: 21))
        XCTAssertTrue(owned.reserve(owner: first, surface: 2, bytes: 20)); XCTAssertFalse(owned.reserve(owner: first, surface: 3, bytes: 1))
        XCTAssertTrue(owned.reserve(owner: second, surface: 1, bytes: 50)); XCTAssertEqual(owned.reservedBytes, 90)
        owned.release(owner: first); owned.release(owner: first); XCTAssertEqual(owned.reservedBytes, 50)
        owned.release(owner: second); XCTAssertEqual(owned.reservedBytes, 0)

        XCTAssertTrue(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 44100, channels: 1, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 2, expectedRate: 48000, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 0, channels: 1, expectedRate: 0, expectedChannels: 1))
        XCTAssertFalse(MediaDecodeAudioFormat.accepts(sampleRate: 48000, channels: 3, expectedRate: 48000, expectedChannels: 3))
    }

    func testAudioReservationNeverExceedsTheTotal() {
        let budget = MediaDecodeStreamBudget(maximum: 3, reservedForAudio: 1)
        XCTAssertTrue(budget.reserve(audio: true)); XCTAssertTrue(budget.reserve(audio: true)); XCTAssertTrue(budget.reserve())
        XCTAssertFalse(budget.reserve()); XCTAssertFalse(budget.reserve(audio: true))
        budget.release(audio: true); XCTAssertTrue(budget.reserve())
        XCTAssertFalse(budget.reserve(audio: true))
        XCTAssertFalse(MediaDecodeStreamBudget(maximum: 0).reserve(audio: true))
    }

    func testResidentMemoryLimitCountsPendingBytesUntilTheyMaterialize() {
        var resident = 20
        let budget = MediaDecodeSurfaceBudget(maximumBytes: 1000, maximumSurfaceBytes: 1000, maximumResidentBytes: 100, residentBytes: { resident })
        let first = UUID(), second = UUID()
        XCTAssertFalse(budget.reserveWorking(owner: first, bytes: 81)); XCTAssertEqual(budget.reservedBytes, 0)
        XCTAssertTrue(budget.reserveWorking(owner: first, bytes: 50))
        XCTAssertFalse(budget.reserveWorking(owner: second, bytes: 31))
        resident = 70
        XCTAssertFalse(budget.reserve(owner: second, surface: 1, bytes: 30))
        budget.materializeWorking(owner: first)
        XCTAssertTrue(budget.reserve(owner: second, surface: 1, bytes: 30)); XCTAssertEqual(budget.reservedBytes, 80)
        budget.release(owner: second); resident = 95
        XCTAssertFalse(budget.reserveAllocation(owner: second, bytes: 6)); XCTAssertTrue(budget.reserveAllocation(owner: second, bytes: 5))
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

    func testUnknownOwnersAndRejectedSizesLeaveTheBudgetUnchanged() {
        let budget = MediaDecodeSurfaceBudget(maximumBytes: Int.max, maximumSurfaceBytes: Int.max)
        let owner = UUID(), unknown = UUID()
        XCTAssertTrue(budget.reserveWorking(owner: owner, bytes: Int.max - 10))
        XCTAssertFalse(budget.reserveWorking(owner: owner, bytes: 1)); XCTAssertFalse(budget.reserveWorking(owner: unknown, bytes: 1, outputHeadroom: -1))
        XCTAssertFalse(budget.reserveWorking(owner: unknown, bytes: 11)); XCTAssertFalse(budget.reserve(owner: unknown, surface: 1, bytes: Int.max))
        XCTAssertFalse(budget.reserveAllocation(owner: unknown, bytes: Int.max)); XCTAssertFalse(budget.resizeWorking(owner: unknown, bytes: 1))
        XCTAssertFalse(budget.resizeWorking(owner: owner, bytes: 0)); XCTAssertFalse(budget.resizeWorking(owner: owner, bytes: 1, outputHeadroom: -1))
        budget.release(owner: unknown); budget.release(owner: unknown, surface: 1); budget.releaseWorking(owner: unknown)
        budget.releaseAllocation(owner: unknown); budget.materializeWorking(owner: unknown)
        XCTAssertEqual(budget.reservedBytes, Int.max - 10)
        XCTAssertTrue(budget.reserve(owner: unknown, surface: 1, bytes: 10)); XCTAssertEqual(budget.reservedBytes, Int.max)
    }
}
