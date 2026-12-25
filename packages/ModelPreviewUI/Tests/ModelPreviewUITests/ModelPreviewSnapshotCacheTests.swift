import XCTest
import Foundation
import PlatformServices
@testable import ModelPreviewCore
@testable import ModelPreviewUI

final class ModelPreviewSnapshotCacheTests: XCTestCase {
    private func makeStore(snapshotCostLimit: Int = 24 << 20) -> ModelPreviewStore {
        return ModelPreviewStore(remote: ModelPreviewRemote(), snapshotCostLimit: snapshotCostLimit)
    }

    private func source(_ index: Int) -> ModelPreviewSource {
        return ModelPreviewSource(path: "/tmp/model-\(index).obj", fileName: "model-\(index).obj", mimeType: nil)
    }

    private final class SnapshotPayload {
        private static let lock = NSLock()
        private static var liveBytes = 0
        static var retainedBytes: Int { lock.lock(); defer { lock.unlock() }; return liveBytes }
        let bytes: Data

        init(pixelsWide: Int, pixelsHigh: Int) {
            let count = max(0, pixelsWide * pixelsHigh * 4)
            bytes = Data(repeating: 0x7f, count: count)
            Self.lock.lock(); Self.liveBytes += count; Self.lock.unlock()
        }

        deinit { Self.lock.lock(); Self.liveBytes -= bytes.count; Self.lock.unlock() }
    }

    private func snapshot(pixelsWide: Int, pixelsHigh: Int, scale: CGFloat) -> ModelPreviewSnapshot {
        let size = CGSize(width: CGFloat(pixelsWide) / scale, height: CGFloat(pixelsHigh) / scale)
        return ModelPreviewSnapshot(image: SnapshotPayload(pixelsWide: pixelsWide, pixelsHigh: pixelsHigh), size: size, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh)
    }

    func testSnapshotCostCountsBackingPixelsNotPoints() {
        let image = snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2)
        XCTAssertEqual(image.size, CGSize(width: 320, height: 240))
        XCTAssertEqual(ModelPreviewStore.snapshotCost(image), 640 * 480 * 4)
        XCTAssertEqual(ModelPreviewStore.snapshotCost(ModelPreviewSnapshot(image: SnapshotPayload(pixelsWide: 0, pixelsHigh: 0), size: CGSize(width: 10, height: 5))), 10 * 5 * 4)
    }

    func testSnapshotCacheStaysWithinItsByteBudget() {
        let store = makeStore()
        let size = CGSize(width: 320, height: 240)
        for index in 0 ..< 48 {
            store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(index), size: size, isDark: false)
        }
        let kept = (0 ..< 48).filter { store.cachedSnapshot(for: source($0), size: size, isDark: false) != nil }
        XCTAssertLessThanOrEqual(kept.count * 640 * 480 * 4, 24 << 20)
        XCTAssertGreaterThanOrEqual(kept.count, 10)
        XCTAssertNotNil(store.cachedSnapshot(for: source(47), size: size, isDark: false))
    }

    func testSnapshotCacheEvictsLeastRecentlyUsedEntries() {
        let store = makeStore(snapshotCostLimit: 2 * 640 * 480 * 4)
        let size = CGSize(width: 320, height: 240)
        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(0), size: size, isDark: false)
        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(1), size: size, isDark: false)
        XCTAssertNotNil(store.cachedSnapshot(for: source(0), size: size, isDark: false))
        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(2), size: size, isDark: false)
        XCTAssertNotNil(store.cachedSnapshot(for: source(0), size: size, isDark: false))
        XCTAssertNil(store.cachedSnapshot(for: source(1), size: size, isDark: false))
        XCTAssertNotNil(store.cachedSnapshot(for: source(2), size: size, isDark: false))
    }

    func testSmallSnapshotsAreStillBoundedByCount() {
        let store = makeStore()
        let size = CGSize(width: 16, height: 16)
        for index in 0 ..< 60 {
            store.storeSnapshot(snapshot(pixelsWide: 32, pixelsHigh: 32, scale: 2), for: source(index), size: size, isDark: false)
        }
        let kept = (0 ..< 60).filter { store.cachedSnapshot(for: source($0), size: size, isDark: false) != nil }
        XCTAssertLessThanOrEqual(kept.count, 48)
    }

    func testPurgeDropsSnapshotsAndModelsButNotWhatViewsHold() throws {
        let store = makeStore()
        let size = CGSize(width: 320, height: 240)
        let held = snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2)
        store.storeSnapshot(held, for: source(0), size: size, isDark: false)
        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(1), size: size, isDark: true)
        weak var dropped: ModelPreviewSnapshot?
        autoreleasepool { dropped = store.cachedSnapshot(for: source(1), size: size, isDark: true) }
        XCTAssertNotNil(dropped)
        store.purge()
        XCTAssertNil(store.cachedSnapshot(for: source(0), size: size, isDark: false))
        XCTAssertNil(store.cachedSnapshot(for: source(1), size: size, isDark: true))
        XCTAssertNil(dropped)
        XCTAssertEqual(held.pixelsWide, 640)
    }

    func testFootprintOfFortyEightBubbleSnapshots() {
        let size = CGSize(width: 320, height: 240)
        func fill(limit: Int) -> (retained: Int, processDelta: Int?) {
            var retained = 0, processDelta: Int?
            autoreleasepool {
                let store = makeStore(snapshotCostLimit: limit)
                let baseRetained = SnapshotPayload.retainedBytes, before = Platform.current.processUsage.memoryBytes
                for index in 0 ..< 48 { autoreleasepool { store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(index), size: size, isDark: false) } }
                retained = SnapshotPayload.retainedBytes - baseRetained
                if let before, let after = Platform.current.processUsage.memoryBytes { processDelta = after - before }
                store.purge()
            }
            XCTAssertEqual(SnapshotPayload.retainedBytes, 0)
            return (retained, processDelta)
        }
        let unbounded = fill(limit: 0), bounded = fill(limit: 24 << 20)
        print("ModelPreview snapshot footprint: retained count-only \(unbounded.retained >> 10) KB, 24 MB budget \(bounded.retained >> 10) KB, phys_footprint delta \(unbounded.processDelta.map { "\($0 >> 10) KB" } ?? "n/a") / \(bounded.processDelta.map { "\($0 >> 10) KB" } ?? "n/a")")
        XCTAssertGreaterThan(unbounded.retained, 50 << 20)
        XCTAssertLessThanOrEqual(bounded.retained, 24 << 20)
        if let unboundedFootprint = unbounded.processDelta, let boundedFootprint = bounded.processDelta {
            XCTAssertGreaterThan(unboundedFootprint, 50 << 20)
            XCTAssertLessThan(boundedFootprint, 26 << 20)
        }
    }
}
