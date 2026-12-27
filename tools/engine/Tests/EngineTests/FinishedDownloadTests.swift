import Foundation
import SwiftSignalKit
@testable import Postbox
import XCTest

private final class PictureResource: MediaResource {
    let id: MediaResourceId
    let size: Int64? = 3000
    init(_ id: String) { self.id = MediaResourceId(id) }
    func isEqual(to other: MediaResource) -> Bool { id == other.id }
}

final class FinishedDownloadTests: XCTestCase {
    private let picture = Data((0 ..< 3000).map { UInt8($0 % 251) })
    private let released = DispatchSemaphore(value: 0), reached = DispatchSemaphore(value: 0), asked = Atomic<Int>(value: 0)
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("finished-" + UUID().uuidString)
    private var box: MediaBox!

    override func setUp() {
        TempBox.initializeShared(basePath: root.path + "-tempbox", processType: "tests", launchSpecificId: 1)
        box = MediaBox(basePath: root.path, isMainProcess: true)
        let data = picture, asked = self.asked
        box.fetchResource = { _, _, _ in
            Signal { subscriber in
                _ = asked.modify { $0 + 1 }
                subscriber.putNext(.dataPart(resourceOffset: 0, data: data, range: 0 ..< Int64(data.count), complete: true))
                subscriber.putCompletion()
                return EmptyDisposable
            }
        }
    }

    override func tearDown() {
        MediaBoxFlusher.shared.beforeFlush = nil
        box.dataQueue.sync {}
        for storageBox in [box.storageBox, box.cacheStorageBox] { _ = awaited(storageBox.totalSize()) }
        box = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func fetch(_ resources: [PictureResource], holding held: Int) -> [Disposable] {
        let seen = Atomic<Int>(value: 0), reached = self.reached, released = self.released
        MediaBoxFlusher.shared.beforeFlush = { _ in
            if seen.modify({ $0 + 1 }) <= held {
                reached.signal()
                released.wait()
            }
        }
        let running = resources.map { box.fetchedResource($0, parameters: nil).start() }
        for _ in 0 ..< held { XCTAssertEqual(reached.wait(timeout: .now() + 30), .success) }
        box.dataQueue.sync {}
        return running
    }

    private func named(_ resource: PictureResource) -> Data? { FileManager.default.contents(atPath: box.storePathsForId(resource.id).complete) }

    func testAFinishedDownloadHasNoNameAndNoNoticeUntilItIsOnTheDisk() {
        let resource = PictureResource("held"), done = expectation(description: "shown"), ended = expectation(description: "every range is there"), statuses = Atomic<[MediaResourceStatus]>(value: [])
        let running = fetch([resource], holding: 1) + [box.resourceData(resource).start(next: { if $0.complete { done.fulfill() } }), box.resourceRangesStatus(resource).start(completed: { ended.fulfill() }), box.resourceStatus(resource).start(next: { status in _ = statuses.modify { $0 + [status] } })]
        for _ in 0 ..< 300 where statuses.with({ $0.isEmpty }) { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(named(resource) == nil && statuses.with { $0 } == [.Fetching(isActive: true, progress: 1)], "\(statuses.with { $0 })")
        released.signal()
        wait(for: [done, ended], timeout: 30)
        XCTAssertEqual(named(resource), picture)
        running.forEach { $0.dispose() }
    }

    func testThirtyDownloadsFlushAtTheSameTime() {
        let resources = (0 ..< 30).map { PictureResource("many-\($0)") }
        let running = fetch(resources, holding: 8)
        XCTAssertTrue(resources.allSatisfy { named($0) == nil })
        for _ in 0 ..< 8 { released.signal() }
        for resource in resources { for _ in 0 ..< 300 where named(resource) == nil { Thread.sleep(forTimeInterval: 0.1) } }
        XCTAssertTrue(resources.allSatisfy { named($0) == picture })
        running.forEach { $0.dispose() }
    }

    func testADownloadDeletedWhileItFlushesGetsNoName() throws {
        let resource = PictureResource("deleted"), running = fetch([resource], holding: 1)
        try FileManager.default.removeItem(atPath: box.storePathsForId(resource.id).partial)
        released.signal()
        Thread.sleep(forTimeInterval: 0.2)
        box.dataQueue.sync {}
        XCTAssertNil(named(resource))
        running.forEach { $0.dispose() }
    }

    func testAFullDownloadThatIsAskedForAgainWhileItFlushesIsNotFetchedTwice() {
        for watched in [false, true] {
            let resource = PictureResource("released-\(watched)"), watching = watched ? box.resourceData(resource).start() : nil, first = fetch([resource], holding: 1)
            first.forEach { $0.dispose() }
            box.dataQueue.sync {}
            let again = box.fetchedResource(resource, parameters: nil).start()
            box.dataQueue.sync {}
            released.signal()
            for _ in 0 ..< 300 where named(resource) == nil { Thread.sleep(forTimeInterval: 0.1) }
            XCTAssertEqual(named(resource), picture)
            again.dispose()
            watching?.dispose()
        }
        XCTAssertEqual(asked.with { $0 }, 2)
    }
}
