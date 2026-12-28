import Foundation
import PortableFoundation
import SwiftSignalKit
@testable import Postbox
import XCTest

private struct Small: CachedMediaResourceRepresentation { let uniqueId = "small", keepDuration = CachedMediaRepresentationKeepDuration.general; func isEqual(to: CachedMediaResourceRepresentation) -> Bool { to is Small } }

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
        box.fetchCachedResourceRepresentation = { resource, _ in
            let path = NSTemporaryDirectory() + UUID().uuidString + "\(asked.modify { $0 + 1 })"
            FileManager.default.createFile(atPath: path, contents: data)
            return .single(.temporaryPath(path))
        }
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
        holding(held) { resources.map { box.fetchedResource($0, parameters: nil).start() } }
    }

    private func holding(_ held: Int, _ start: () -> [Disposable]) -> [Disposable] {
        let seen = Atomic<Int>(value: 0), reached = self.reached, released = self.released
        MediaBoxFlusher.shared.beforeFlush = { _ in
            if seen.modify({ $0 + 1 }) <= held {
                reached.signal()
                released.wait()
            }
        }
        let running = start()
        for _ in 0 ..< held { XCTAssertEqual(reached.wait(timeout: .now() + 30), .success) }
        box.dataQueue.sync {}
        return running
    }

    private func named(_ resource: PictureResource) -> Data? { FileManager.default.contents(atPath: box.storePathsForId(resource.id).complete) }

    private func ask(_ resource: PictureResource, _ shown: @escaping (MediaResourceData) -> Void = { _ in }) -> Disposable { box.cachedResourceRepresentation(resource, representation: Small(), complete: true).start(next: { if $0.complete { shown($0) } }) }

    private func encrypt() { (box.encryption.keyProvider, box.encryption.encryptsWrites) = ({ MediaBoxEncryptionKey(id: 1, key: Data(repeating: 7, count: 32)) }, true) }

    private func smallFiles(_ resource: PictureResource) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: box.basePath + "/cache")) ?? []).filter { $0.hasPrefix(resource.id.stringRepresentation + String(mediaBoxRepresentationSeparator)) } }

    func testThirtySmallerPicturesFlushTogetherAndOneAskedAgainIsMadeOnce() {
        let resources = (0 ..< 30).map { PictureResource("small-\($0)") }, shown = expectation(description: "shown")
        shown.expectedFulfillmentCount = 31
        encrypt()
        var running = holding(8) { resources.map { ask($0) { _ in shown.fulfill() } } }
        XCTAssertFalse(resources.contains { smallFiles($0).contains { $0.hasSuffix("small") } })
        XCTAssertEqual(awaited(box.cacheStorageBox.totalSize()), 0)
        running.append(ask(resources[0]) { _ in shown.fulfill() })
        box.dataQueue.sync {}
        for _ in 0 ..< 8 { released.signal() }
        wait(for: [shown], timeout: 30)
        XCTAssertEqual(asked.with { $0 }, 30)
        XCTAssertTrue(resources.allSatisfy { smallFiles($0).count == 1 })
        XCTAssertGreaterThan(awaited(box.cacheStorageBox.totalSize()) ?? 0, 0)
        running.forEach { $0.dispose() }
    }

    func testASmallerPictureClosedOrDeletedWhileItFlushes() {
        encrypt()
        for (index, name) in ["closed", "deleted"].enumerated() {
            let resource = PictureResource(name), first = holding(1) { [ask(resource)] }
            first.forEach { $0.dispose() }
            box.dataQueue.sync {}
            let again = index == 0 ? ask(resource) : nil
            if index == 1 { box.purgeResourceStorage([resource.id]) }
            box.dataQueue.sync {}
            released.signal()
            for _ in 0 ..< 20 { Thread.sleep(forTimeInterval: 0.01); box.dataQueue.sync {} }
            XCTAssertEqual(smallFiles(resource).map { $0.hasSuffix("small") }, index == 0 ? [true] : [])
            again?.dispose()
        }
        XCTAssertEqual(asked.with { $0 }, 2)
    }

    func testASmallerPictureWhoseFlushFailsStillArrives() {
        encrypt()
        let resource = PictureResource("unflushed"), shown = expectation(description: "shown"), gate = DispatchSemaphore(value: 0)
        let running = holding(1) { [ask(resource) { _ in shown.fulfill() }] }
        let allow = { (mode: Int) in self.smallFiles(resource).forEach { try? FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: self.box.basePath + "/cache/" + $0) } }
        allow(0)
        box.dataQueue.async { gate.wait() }
        released.signal()
        Thread.sleep(forTimeInterval: 0.5)
        allow(0o600)
        gate.signal()
        wait(for: [shown], timeout: 10)
        running.forEach { $0.dispose() }
    }

    func testAHalfWrittenSmallerPictureLeftByAPowerCutIsNeverShownAndIsMadeAgain() throws {
        encrypt()
        let resource = PictureResource("cut"), after = URL(fileURLWithPath: root.path + "-after")
        let running = holding(1) { [ask(resource)] }
        defer { try? FileManager.default.removeItem(at: after) }
        try FileManager.default.copyItem(at: root, to: after)
        for name in smallFiles(resource) { _ = posix_truncate(after.path + "/cache/" + name, 1000) }
        let held = box
        box = MediaBox(basePath: after.path, isMainProcess: true)
        encrypt()
        box.fetchCachedResourceRepresentation = held!.fetchCachedResourceRepresentation
        let shown = expectation(description: "made again"), data = Atomic<MediaResourceData?>(value: nil)
        let second = ask(resource) { _ = data.swap($0); shown.fulfill() }
        wait(for: [shown], timeout: 30)
        guard case let .reader(reader) = box.contentReader(path: try XCTUnwrap(data.with { $0 }).path) else { return XCTFail("no picture") }
        XCTAssertEqual(reader.readAll(), picture)
        XCTAssertEqual(asked.with { $0 }, 2)
        released.signal()
        (running + [second]).forEach { $0.dispose() }
        box.dataQueue.sync {}
        for storageBox in [box.storageBox, box.cacheStorageBox] { _ = awaited(storageBox.totalSize()) }
        box = held
    }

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
