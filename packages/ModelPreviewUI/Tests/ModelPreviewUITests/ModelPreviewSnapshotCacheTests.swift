import XCTest
import Cocoa
import SceneKit
import Metal
@testable import ModelPreviewCore
@testable import ModelPreviewUI

final class ModelPreviewSnapshotCacheTests: XCTestCase {
    private func makeStore(snapshotCostLimit: Int = 24 << 20) -> ModelPreviewStore {
        return ModelPreviewStore(remote: ModelPreviewRemote(serviceName: "preview-snapshot-test"), snapshotCostLimit: snapshotCostLimit)
    }

    private func source(_ index: Int) -> ModelPreviewSource {
        return ModelPreviewSource(path: "/tmp/model-\(index).obj", fileName: "model-\(index).obj", mimeType: nil)
    }

    private func snapshot(pixelsWide: Int, pixelsHigh: Int, scale: CGFloat) -> NSImage {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: pixelsWide, pixelsHigh: pixelsHigh, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        memset(rep.bitmapData!, 0x7f, rep.bytesPerRow * rep.pixelsHigh)
        let image = NSImage(size: NSSize(width: CGFloat(pixelsWide) / scale, height: CGFloat(pixelsHigh) / scale))
        image.addRepresentation(rep)
        return image
    }

    private func footprint() -> Int {
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        var words = [integer_t](repeating: 0, count: Int(count))
        let result = task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), &words, &count)
        guard result == KERN_SUCCESS, let offset = MemoryLayout<task_vm_info_data_t>.offset(of: \.phys_footprint) else { return 0 }
        let index = offset / MemoryLayout<integer_t>.size
        guard index + 1 < Int(count) else { return 0 }
        return Int(UInt64(UInt32(bitPattern: words[index + 1])) << 32 | UInt64(UInt32(bitPattern: words[index])))
    }

    func testSnapshotCostCountsBackingPixelsNotPoints() {
        let image = snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2)
        XCTAssertEqual(image.size, NSSize(width: 320, height: 240))
        XCTAssertEqual(ModelPreviewStore.snapshotCost(image), 640 * 480 * 4)
        XCTAssertEqual(ModelPreviewStore.snapshotCost(NSImage(size: NSSize(width: 10, height: 5))), 10 * 5 * 4)
    }

    func testRenderedSnapshotCostMatchesItsPixels() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { return }
        let payload = ModelPreviewPayload(meshes: [ModelPreviewPayload.Mesh(positions: [0, 0, 0, 1, 0, 0, 0, 1, 0], normals: [], texcoords: [], indices: [0, 1, 2], material: -1)], materials: [], textures: [])
        let model = try ModelPreviewModel(payload: payload)
        let renderer = SCNRenderer(device: device, options: nil)
        let image = try XCTUnwrap(ModelPreviewStage.renderSnapshot(model: model, size: CGSize(width: 300, height: 200), scale: 2, isDark: false, renderer: renderer))
        XCTAssertEqual(image.size, NSSize(width: 300, height: 200))
        XCTAssertEqual(ModelPreviewStore.snapshotCost(image), 600 * 400 * 4)
    }

    func testSnapshotCacheStaysWithinItsByteBudget() {
        let store = makeStore()
        let size = NSSize(width: 320, height: 240)
        for index in 0 ..< 48 {
            store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(index), size: size, isDark: false)
        }
        let kept = (0 ..< 48).filter { store.cachedSnapshot(for: source($0), size: size, isDark: false) != nil }
        XCTAssertLessThanOrEqual(kept.count * 640 * 480 * 4, 24 << 20)
        XCTAssertGreaterThanOrEqual(kept.count, 10)
    }

    func testSmallSnapshotsAreStillBoundedByCount() {
        let store = makeStore()
        let size = NSSize(width: 16, height: 16)
        for index in 0 ..< 60 {
            store.storeSnapshot(snapshot(pixelsWide: 32, pixelsHigh: 32, scale: 2), for: source(index), size: size, isDark: false)
        }
        let kept = (0 ..< 60).filter { store.cachedSnapshot(for: source($0), size: size, isDark: false) != nil }
        XCTAssertLessThanOrEqual(kept.count, 48)
    }

    func testPurgeDropsSnapshotsAndModelsButNotWhatViewsHold() throws {
        let store = makeStore()
        let size = NSSize(width: 320, height: 240)
        let held = snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2)
        store.storeSnapshot(held, for: source(0), size: size, isDark: false)
        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(1), size: size, isDark: true)
        weak var dropped: NSImage?
        autoreleasepool {
            dropped = store.cachedSnapshot(for: source(1), size: size, isDark: true)
        }
        XCTAssertNotNil(dropped)
        store.purge()
        XCTAssertNil(store.cachedSnapshot(for: source(0), size: size, isDark: false))
        XCTAssertNil(store.cachedSnapshot(for: source(1), size: size, isDark: true))
        XCTAssertNil(dropped)
        XCTAssertEqual(held.representations.first?.pixelsWide, 640)
    }

    func testFootprintOfFortyEightBubbleSnapshots() {
        let size = NSSize(width: 320, height: 240)
        func fill(limit: Int) -> Int {
            var delta = 0
            autoreleasepool {
                let store = makeStore(snapshotCostLimit: limit)
                let before = footprint()
                for index in 0 ..< 48 {
                    autoreleasepool {
                        store.storeSnapshot(snapshot(pixelsWide: 640, pixelsHigh: 480, scale: 2), for: source(index), size: size, isDark: false)
                    }
                }
                delta = footprint() - before
                store.purge()
            }
            return delta
        }
        let unbounded = fill(limit: 0)
        let bounded = fill(limit: 24 << 20)
        print("ModelPreview snapshot footprint: count-only \(unbounded >> 10) KB, 24 MB budget \(bounded >> 10) KB")
        XCTAssertLessThan(bounded, 26 << 20)
        XCTAssertGreaterThan(unbounded, 50 << 20)
    }
}
