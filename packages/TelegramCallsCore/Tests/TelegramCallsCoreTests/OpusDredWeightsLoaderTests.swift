import XCTest
import SwiftSignalKit
import TelegramCore
@testable import TelegramCallsCore

final class OpusDredWeightsLoaderTests: XCTestCase {
    private var directory: URL!
    private let blob = Data((0 ..< 4096).map { UInt8(truncatingIfNeeded: $0 &* 31 &+ 7) })

    override func setUp() {
        super.setUp()
        self.directory = FileManager.default.temporaryDirectory.appendingPathComponent("dred-weights-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: self.directory)
        super.tearDown()
    }

    private var expected: OpusDredWeightsLoader.Expected {
        return OpusDredWeightsLoader.Expected(size: self.blob.count, sha256: OpusDredWeightsLoader.sha256Hex(self.blob))
    }

    private final class CallStart {
        private(set) var values: [Data?] = []
        private var disposable: Disposable?

        init(_ loader: OpusDredWeightsLoader, _ fetch: ManualFetch, _ deadline: Deadline) {
            self.disposable = loader.weightsForCallStart(deadline: deadline.signal, fetch: { fetch.signal() }).start(next: { [weak self] value in
                self?.values.append(value)
            })
        }

        var settled: Bool {
            return !self.values.isEmpty
        }

        var weights: Data? {
            return self.values.first ?? nil
        }

        func dispose() {
            self.disposable?.dispose()
        }
    }

    private func makeLoader() -> OpusDredWeightsLoader {
        return OpusDredWeightsLoader(directory: self.directory, expected: self.expected, runInBackground: { $0() })
    }

    private func start(_ loader: OpusDredWeightsLoader, _ fetch: ManualFetch, _ deadline: Deadline = Deadline()) -> CallStart {
        return CallStart(loader, fetch, deadline)
    }

    func testSha256Hex() {
        XCTAssertEqual(OpusDredWeightsLoader.sha256Hex(Data("abc".utf8)), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        XCTAssertEqual(OpusDredWeightsLoader.sha256Hex(Data()), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855")
    }

    func testADownloadBeforeTheDeadlineGivesTheWeightsAndKeepsThem() {
        let fetch = ManualFetch()
        let downloading = self.makeLoader()
        let call = self.start(downloading, fetch)
        XCTAssertFalse(call.settled)
        fetch.deliver(self.blob)
        XCTAssertEqual(call.values, [self.blob])
        XCTAssertEqual(fetch.calls, 1)

        let next = ManualFetch()
        let loader = self.makeLoader()
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(self.start(loader, next).values, [self.blob])
        XCTAssertEqual(next.calls, 0)
    }

    func testTheDeadlineStartsTheCallWithoutWeightsAndTheDownloadGoesOn() {
        let fetch = ManualFetch()
        let deadline = Deadline()
        let loader = self.makeLoader()
        let call = self.start(loader, fetch, deadline)
        deadline.fire()
        XCTAssertEqual(call.values, [nil])
        XCTAssertEqual(fetch.disposed, 0)

        fetch.deliver(self.blob)
        XCTAssertEqual(call.values, [nil])
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(self.start(loader, fetch).values, [self.blob])
        XCTAssertEqual(fetch.calls, 1)
    }

    func testAfterAWaitInVainLaterCallsDoNotWait() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let deadline = Deadline()
        let first = self.start(loader, fetch, deadline)
        deadline.fire()
        XCTAssertEqual(first.values, [nil])

        let second = self.start(loader, fetch)
        XCTAssertEqual(second.values, [nil])
        XCTAssertEqual(fetch.calls, 1)

        fetch.deliver(self.blob)
        XCTAssertEqual(self.start(loader, fetch).values, [self.blob])
    }

    func testAfterAWaitInVainAFailedDownloadIsRetriedWithoutWaiting() {
        let failing = ManualFetch()
        let loader = self.makeLoader()
        let deadline = Deadline()
        let first = self.start(loader, failing, deadline)
        deadline.fire()
        XCTAssertEqual(first.values, [nil])
        failing.deliver(nil)

        let retry = ManualFetch()
        XCTAssertEqual(self.start(loader, retry).values, [nil])
        XCTAssertEqual(retry.calls, 1)
    }

    func testAFailedDownloadSettlesTheCallAtOnceAndTheNextCallTriesAgain() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let deadline = Deadline()
        let first = self.start(loader, fetch, deadline)
        fetch.deliver(nil)
        XCTAssertEqual(first.values, [nil])
        deadline.fire()
        XCTAssertEqual(first.values, [nil])

        let second = self.start(loader, fetch)
        XCTAssertFalse(second.settled)
        XCTAssertEqual(fetch.calls, 2)
    }

    func testTwoCallsShareOneDownload() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let first = self.start(loader, fetch)
        let second = self.start(loader, fetch)
        fetch.deliver(self.blob)
        XCTAssertEqual(first.values, [self.blob])
        XCTAssertEqual(second.values, [self.blob])
        XCTAssertEqual(fetch.calls, 1)
    }

    func testACallThatGoesAwayLeavesTheDownloadRunning() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        self.start(loader, fetch).dispose()
        XCTAssertEqual(fetch.disposed, 0)
        fetch.deliver(self.blob)
        XCTAssertEqual(loader.cachedWeights(), self.blob)
    }

    func testWrongBytesAreRefusedAndNotKept() {
        var wrong = self.blob
        wrong[100] ^= 0xFF
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let call = self.start(loader, fetch)
        fetch.deliver(wrong)
        XCTAssertEqual(call.values, [nil])
        XCTAssertNil(loader.cachedWeights())
        XCTAssertNil(self.makeLoader().cachedWeights())
        let _ = self.start(loader, fetch)
        XCTAssertEqual(fetch.calls, 2)
    }

    func testAWrongSizeIsRefused() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let call = self.start(loader, fetch)
        fetch.deliver(self.blob + Data([0]))
        XCTAssertEqual(call.values, [nil])
        XCTAssertNil(loader.cachedWeights())
        XCTAssertNil(self.makeLoader().cachedWeights())
    }

    func testADamagedFileIsCheckedOnceAndReplacedByTheNextDownload() {
        let first = ManualFetch()
        let downloading = self.makeLoader()
        let _ = self.start(downloading, first)
        first.deliver(self.blob)
        let files = (try? FileManager.default.contentsOfDirectory(at: self.directory, includingPropertiesForKeys: nil)) ?? []
        XCTAssertEqual(files.count, 1)
        guard let file = files.first else {
            return
        }
        var damaged = self.blob
        damaged[0] ^= 0xFF
        try? damaged.write(to: file)

        let loader = self.makeLoader()
        XCTAssertNil(loader.cachedWeights())
        try? self.blob.write(to: file)
        XCTAssertNil(loader.cachedWeights())
        XCTAssertEqual(self.makeLoader().cachedWeights(), self.blob)

        try? damaged.write(to: file)
        let second = ManualFetch()
        let call = self.start(loader, second)
        XCTAssertEqual(second.calls, 1)
        second.deliver(self.blob)
        XCTAssertEqual(call.values, [self.blob])
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(self.makeLoader().cachedWeights(), self.blob)
    }

    func testAFinishedDownloadReleasesItsFetch() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let _ = self.start(loader, fetch)
        fetch.deliver(self.blob)
        XCTAssertEqual(fetch.disposed, 1)

        let failing = ManualFetch()
        let other = OpusDredWeightsLoader(directory: self.directory.appendingPathComponent("other"), expected: self.expected, runInBackground: { $0() })
        other.prefetch(fetch: { failing.signal() })
        failing.deliver(nil)
        XCTAssertEqual(failing.disposed, 1)
    }

    func testPrefetchStartsOneDownloadAndKeepsTheWeights() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        loader.prefetch(fetch: { fetch.signal() })
        loader.prefetch(fetch: { fetch.signal() })
        XCTAssertEqual(fetch.calls, 1)
        XCTAssertNil(loader.inMemoryWeights())
        fetch.deliver(self.blob)
        XCTAssertEqual(loader.inMemoryWeights(), self.blob)
        XCTAssertEqual(self.makeLoader().cachedWeights(), self.blob)
        loader.prefetch(fetch: { fetch.signal() })
        XCTAssertEqual(fetch.calls, 1)
    }

    func testPrefetchWithCachedWeightsDoesNothing() {
        let first = ManualFetch()
        let downloading = self.makeLoader()
        let _ = self.start(downloading, first)
        first.deliver(self.blob)
        let fetch = ManualFetch()
        self.makeLoader().prefetch(fetch: { fetch.signal() })
        XCTAssertEqual(fetch.calls, 0)
    }

    func testInMemoryWeightsNeverReadTheDisk() {
        let first = ManualFetch()
        let downloading = self.makeLoader()
        let _ = self.start(downloading, first)
        first.deliver(self.blob)
        let loader = self.makeLoader()
        XCTAssertNil(loader.inMemoryWeights())
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(loader.inMemoryWeights(), self.blob)
    }

    func testPrefetchNeverChecksTheDiskOnTheCallingThread() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let blob = self.blob
        let loader = OpusDredWeightsLoader(directory: self.directory, expected: self.expected, readFile: { _ in
            entered.signal()
            release.wait()
            return blob
        })
        let fetch = ManualFetch()
        loader.prefetch(fetch: { fetch.signal() })
        XCTAssertNil(loader.inMemoryWeights())
        XCTAssertEqual(entered.wait(timeout: .now() + 2.0), .success)
        release.signal()
        let landed = expectation(description: "disk check landed")
        func poll() {
            if loader.inMemoryWeights() != nil {
                landed.fulfill()
            } else {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.01, execute: poll)
            }
        }
        poll()
        wait(for: [landed], timeout: 2.0)
        XCTAssertEqual(loader.inMemoryWeights(), blob)
        XCTAssertEqual(fetch.calls, 0)
    }

    func testInMemoryWeightsDoNotWaitForADiskCheck() {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let blob = self.blob
        let loader = OpusDredWeightsLoader(directory: self.directory, expected: self.expected, readFile: { _ in
            entered.signal()
            release.wait()
            return blob
        })
        let checked = expectation(description: "disk check")
        var checkedWeights: Data?
        DispatchQueue.global().async {
            checkedWeights = loader.cachedWeights()
            checked.fulfill()
        }
        entered.wait()
        let answered = expectation(description: "in memory")
        var inMemory: Data?? = .none
        DispatchQueue.global().async {
            inMemory = .some(loader.inMemoryWeights())
            answered.fulfill()
        }
        wait(for: [answered], timeout: 2.0)
        release.signal()
        wait(for: [checked], timeout: 2.0)
        XCTAssertEqual(inMemory, .some(nil))
        XCTAssertEqual(checkedWeights, blob)
        XCTAssertEqual(loader.inMemoryWeights(), blob)
    }

    func testAFailedDiskCheckIsNotRepeatedUntilADownload() {
        var reads = 0
        var damaged = self.blob
        damaged[7] ^= 0xFF
        let onDisk = damaged
        let loader = OpusDredWeightsLoader(directory: self.directory, expected: self.expected, readFile: { _ in
            reads += 1
            return onDisk
        })
        XCTAssertNil(loader.cachedWeights())
        XCTAssertNil(loader.cachedWeights())
        XCTAssertEqual(reads, 1)
        let fetch = ManualFetch()
        let call = self.start(loader, fetch)
        XCTAssertEqual(reads, 1)
        fetch.deliver(self.blob)
        XCTAssertEqual(call.values, [self.blob])
        XCTAssertEqual(loader.cachedWeights(), self.blob)
        XCTAssertEqual(reads, 1)
    }

    func testTheTimeoutVariantGivesUpAfterItsTimeout() {
        let fetch = ManualFetch()
        let loader = self.makeLoader()
        let settled = expectation(description: "settled")
        var value: Data?? = .none
        let disposable = loader.weightsForCallStart(timeout: 0.05, fetch: { fetch.signal() }).start(next: { weights in
            value = .some(weights)
            settled.fulfill()
        })
        wait(for: [settled], timeout: 5.0)
        disposable.dispose()
        XCTAssertEqual(value, .some(nil))
    }

    private func model(id: Int64, size: Int64?, version: Int32 = 1) -> TelegramEngine.Calls.VoipModel {
        let resource = CloudDocumentMediaResource(datacenterId: 2, fileId: id, accessHash: 1, size: size, fileReference: Data([1]), fileName: "weights_blob.bin")
        let file = TelegramMediaFile(fileId: EngineMedia.Id(namespace: Namespaces.Media.CloudFile, id: id), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/octet-stream", size: size, attributes: [], alternativeRepresentations: [])
        return TelegramEngine.Calls.VoipModel(document: file, version: version)
    }

    func testTheWeightsAreTheRecordOfThePinnedSize() {
        let expected = OpusDredWeightsLoader.Expected.opus161
        let models = [self.model(id: 1, size: 512), self.model(id: 2, size: nil), self.model(id: 3, size: 1998208, version: 2), self.model(id: 4, size: 1998208)]
        XCTAssertEqual(OpusDredWeightsLoader.weightsDocument(in: models, expected: expected)?.fileId.id, 3)
        XCTAssertNil(OpusDredWeightsLoader.weightsDocument(in: [self.model(id: 1, size: 512), self.model(id: 2, size: nil)], expected: expected))
        XCTAssertNil(OpusDredWeightsLoader.weightsDocument(in: [], expected: expected))
    }
}
