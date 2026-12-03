import XCTest
import CoreMedia
import CoreVideo
@testable import MediaDecodeXPC
import SwiftSignalKit
@testable import MediaInput

final class InputTests: XCTestCase {
    func resource(_ postbox: Postbox, size: Int64 = 16) -> IsolatedMediaResourceInput {
        IsolatedMediaResourceInput(postbox: postbox, reference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "test"))), size: size, location: .other, contentType: .other, fetchAutomatically: false)
    }

    func testMalformedRemoteRangesNeverSubscribe() {
        let postbox = Postbox()
        postbox.mediaBox.requested = { _, _ in XCTFail("malformed request subscribed") }
        let input = resource(postbox)
        for (offset, count): (Int64, Int32) in [(-1, 1), (17, 1), (Int64.max, 1), (0, 0), (0, -1), (0, 524289), (0, Int32.max)] {
            var replied = false
            input.read(offset, count: count) { data in XCTAssertNil(data); replied = true }
            XCTAssertTrue(replied)
        }
    }

    func testEOFReturnsEmptyWithoutSubscription() {
        let postbox = Postbox()
        postbox.mediaBox.requested = { _, _ in XCTFail("EOF subscribed") }
        let input = resource(postbox)
        let done = expectation(description: "EOF")
        input.read(16, count: 64) { data in XCTAssertEqual(data, Data()); done.fulfill() }
        wait(for: [done], timeout: 1)
    }

    func testPartialEndRangeIsBoundedAndCompletesOnce() {
        let postbox = Postbox()
        postbox.mediaBox.requested = { range, send in
            XCTAssertEqual(range, 12 ..< 16)
            send((Data(repeating: 1, count: 4), true))
            send((Data(repeating: 2, count: 4), true))
        }
        let disposed = expectation(description: "disposed")
        postbox.mediaBox.disposed = { disposed.fulfill() }
        let done = expectation(description: "one response")
        let input = resource(postbox)
        input.read(12, count: 64) { data in XCTAssertEqual(data, Data(repeating: 1, count: 4)); done.fulfill() }
        wait(for: [done, disposed], timeout: 1)
    }

    func testReleasedProviderCancelsRequestAndResourcePin() {
        let postbox = Postbox()
        let subscribed = expectation(description: "subscribed")
        postbox.mediaBox.requested = { _, _ in subscribed.fulfill() }
        let disposed = expectation(description: "disposed")
        postbox.mediaBox.disposed = { disposed.fulfill() }
        let released = expectation(description: "pin released")
        postbox.mediaBox.released = { released.fulfill() }
        var input: IsolatedMediaResourceInput? = resource(postbox)
        weak var weakInput = input
        let done = expectation(description: "request cancelled")
        input?.read(0, count: 4) { data in XCTAssertNil(data); done.fulfill() }
        wait(for: [subscribed], timeout: 1)
        input = nil
        wait(for: [done, disposed, released], timeout: 1)
        XCTAssertNil(weakInput)
    }

    func testExplicitCancellationFinishesPendingRangesWhileProviderIsRetained() {
        let postbox = Postbox()
        let subscribed = expectation(description: "pending range")
        let sender = Atomic<(((Data, Bool)) -> Void)?>(value: nil)
        postbox.mediaBox.requested = { _, send in
            _ = sender.swap(send)
            subscribed.fulfill()
        }
        let disposed = expectation(description: "subscription cancelled")
        postbox.mediaBox.disposed = { disposed.fulfill() }
        let released = expectation(description: "resource pin released")
        postbox.mediaBox.released = { released.fulfill() }
        let input = resource(postbox)
        let done = expectation(description: "cancelled response")
        input.read(0, count: 4) { XCTAssertNil($0); done.fulfill() }
        wait(for: [subscribed], timeout: 1)
        input.cancel()
        wait(for: [done, disposed, released], timeout: 1)
        sender.with { $0?((Data([1, 2, 3, 4]), true)) }
        postbox.mediaBox.requested = { _, _ in XCTFail("cancelled provider subscribed again") }
        let rejected = expectation(description: "rejected after cancellation")
        input.read(0, count: 4) { XCTAssertNil($0); rejected.fulfill() }
        wait(for: [rejected], timeout: 1)
        input.cancel()
    }

    func testChangedFileWithRestoredModificationTimeHasNewIdentity() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data(repeating: 1, count: 16384).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try XCTUnwrap(IsolatedMediaFileInput(path: url.path))
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let file = try FileHandle(forUpdating: url)
        var byte: UInt8 = 2
        XCTAssertEqual(pwrite(file.fileDescriptor, &byte, 1, 8192), 1)
        try FileManager.default.setAttributes([.modificationDate: attributes[.modificationDate]!], ofItemAtPath: url.path)
        let changed = try XCTUnwrap(IsolatedMediaFileInput(path: url.path))
        XCTAssertNotEqual(changed.identity, original.identity)
    }

    func testFileQuarantineSurvivesCacheTouchAndRedownload() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("encrypted-sticker")
        let data = Data(repeating: 17, count: 600_000)
        try data.write(to: url)
        let original = try XCTUnwrap(IsolatedMediaFileInput(path: url.path))
        func key(_ input: IsolatedMediaFileInput) -> String { MediaDecodeInput.digest(Data(("resource:" + input.identity).utf8)) }
        let journal = directory.appendingPathComponent("poison")
        var policy = MediaDecodeFailurePolicy(poisonFile: journal)
        policy.record(key: key(original), marker: 2)
        policy = MediaDecodeFailurePolicy(poisonFile: journal)
        XCTAssertTrue(policy.contains(key(original)))
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 123)], ofItemAtPath: url.path)
        XCTAssertTrue(policy.contains(key(try XCTUnwrap(IsolatedMediaFileInput(path: url.path)))))
        try FileManager.default.removeItem(at: url)
        try data.write(to: url)
        XCTAssertTrue(policy.contains(key(try XCTUnwrap(IsolatedMediaFileInput(path: url.path)))))
        let copy = directory.appendingPathComponent("redownload")
        try data.write(to: copy)
        XCTAssertTrue(policy.contains(key(try XCTUnwrap(IsolatedMediaFileInput(path: copy.path)))))
        var changed = data
        changed[300_000] = 18
        try changed.write(to: copy)
        XCTAssertFalse(policy.contains(key(try XCTUnwrap(IsolatedMediaFileInput(path: copy.path)))))
    }

    func testReadAheadSurvivesRepliesAndHelperRestartUntilOwnerCancellation() {
        let postbox = Postbox()
        let size: Int64 = 16 * 1024 * 1024
        let fetched = Atomic<[Range<Int64>]>(value: [])
        let disposed = Atomic<Int>(value: 0)
        postbox.mediaBox.fetched = { range in _ = fetched.modify { $0 + [range] } }
        postbox.mediaBox.fetchDisposed = { _ = disposed.modify { $0 + 1 } }
        postbox.mediaBox.requested = { range, send in send((Data(repeating: 1, count: range.count), true)) }
        let input = IsolatedMediaResourceInput(postbox: postbox, reference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "read-ahead"))), size: size, location: .other, contentType: .other, fetchAutomatically: true)
        for index in 0 ..< 8 {
            let done = expectation(description: "read \(index)")
            input.read(Int64(index * 65536), count: 65536) { XCTAssertEqual($0?.count, 65536); done.fulfill() }
            wait(for: [done], timeout: 1)
        }
        input.cancelPendingReads()
        let continued = expectation(description: "continued")
        input.read(8 * 65536, count: 65536) { _ in continued.fulfill() }
        wait(for: [continued], timeout: 1)
        XCTAssertEqual(fetched.with { $0.count }, 1)
        XCTAssertGreaterThanOrEqual(fetched.with { $0.first!.count }, 4 * 1024 * 1024)
        XCTAssertEqual(disposed.with { $0 }, 0)
        let cancelled = expectation(description: "read-ahead cancelled")
        postbox.mediaBox.fetchDisposed = { cancelled.fulfill() }
        input.cancel()
        wait(for: [cancelled], timeout: 1)
    }

    func testConcurrentSeekDoesNotCancelAnOlderPendingRange() {
        let postbox = Postbox()
        let active = Atomic<[UUID: Range<Int64>]>(value: [:])
        postbox.mediaBox.fetchedDisposable = { range in
            let id = UUID()
            _ = active.modify { var value = $0; value[id] = range; return value }
            return ActionDisposable { _ = active.modify { var value = $0; value.removeValue(forKey: id); return value } }
        }
        let subscribed = expectation(description: "both pending")
        subscribed.expectedFulfillmentCount = 2
        postbox.mediaBox.requested = { _, _ in subscribed.fulfill() }
        let size: Int64 = 16 * 1024 * 1024
        let input = IsolatedMediaResourceInput(postbox: postbox, reference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "parallel"))), size: size, location: .other, contentType: .other, fetchAutomatically: true)
        let cancelled = expectation(description: "both cancelled")
        cancelled.expectedFulfillmentCount = 2
        input.read(0, count: 65536) { XCTAssertNil($0); cancelled.fulfill() }
        input.read(size - 65536, count: 65536) { XCTAssertNil($0); cancelled.fulfill() }
        wait(for: [subscribed], timeout: 1)
        XCTAssertTrue(active.with { $0.values.contains(where: { $0.contains(0) }) })
        XCTAssertTrue(active.with { $0.values.contains(where: { $0.contains(size - 1) }) })
        input.cancel()
        wait(for: [cancelled], timeout: 1)
        XCTAssertTrue(active.with { $0.isEmpty })
    }

    func testDelayedUncachedReadsMatchOpenEndedFetchThroughput() {
        func measure(readAhead: Bool) -> Double {
            let postbox = Postbox()
            let queue = DispatchQueue(label: "media.test.network")
            var available: [Range<Int64>] = []
            var pending: [(Range<Int64>, ((Data, Bool)) -> Void)] = []
            postbox.mediaBox.fetched = { range in
                queue.asyncAfter(deadline: .now() + 0.2) {
                    available.append(range)
                    let ready = pending.filter { range.lowerBound <= $0.0.lowerBound && range.upperBound >= $0.0.upperBound }
                    pending.removeAll { range.lowerBound <= $0.0.lowerBound && range.upperBound >= $0.0.upperBound }
                    for (requested, send) in ready { send((Data(repeating: 1, count: requested.count), true)) }
                }
            }
            postbox.mediaBox.requested = { range, send in
                queue.async {
                    if available.contains(where: { $0.lowerBound <= range.lowerBound && $0.upperBound >= range.upperBound }) {
                        send((Data(repeating: 1, count: range.count), true))
                    } else { pending.append((range, send)) }
                }
            }
            let reference = MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "delayed")))
            let start = ProcessInfo.processInfo.systemUptime
            let originalFetch = readAhead ? nil : fetchedMediaResource(mediaBox: postbox.mediaBox, userLocation: .other, userContentType: .other, reference: reference, range: (0 ..< 8 * 1024 * 1024, .elevated), statsCategory: .generic).start()
            defer { originalFetch?.dispose() }
            let input = IsolatedMediaResourceInput(postbox: postbox, reference: reference, size: 8 * 1024 * 1024, location: .other, contentType: .other, fetchAutomatically: readAhead)
            for index in 0 ..< 9 {
                let done = expectation(description: "network range")
                input.read(Int64(index * 65536), count: 65536) { XCTAssertEqual($0?.count, 65536); done.fulfill() }
                wait(for: [done], timeout: 3)
            }
            input.cancel()
            return ProcessInfo.processInfo.systemUptime - start
        }
        let baseline = measure(readAhead: false)
        let isolated = measure(readAhead: true)
        XCTAssertLessThanOrEqual(isolated, baseline * 1.10)
        print("200 ms range latency: open-ended=\(baseline)s read-ahead=\(isolated)s ratio=\(isolated / baseline)")
    }

    func testSeekRepositionsReadAheadAndDeinitDisposesIt() {
        let postbox = Postbox()
        let size: Int64 = 32 * 1024 * 1024
        let fetched = Atomic<[Range<Int64>]>(value: [])
        let disposed = Atomic<Int>(value: 0)
        postbox.mediaBox.fetched = { range in _ = fetched.modify { $0 + [range] } }
        postbox.mediaBox.fetchDisposed = { _ = disposed.modify { $0 + 1 } }
        postbox.mediaBox.requested = { range, send in send((Data(repeating: 1, count: range.count), true)) }
        var input: IsolatedMediaResourceInput? = IsolatedMediaResourceInput(postbox: postbox, reference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "seek"))), size: size, location: .other, contentType: .other, fetchAutomatically: true)
        for offset: Int64 in [0, size - 65536, 0] {
            let done = expectation(description: "seek")
            input?.read(offset, count: 65536) { _ in done.fulfill() }
            wait(for: [done], timeout: 1)
        }
        XCTAssertEqual(fetched.with { $0.map(\.lowerBound) }, [0, size - 65536, 0])
        XCTAssertEqual(disposed.with { $0 }, 2)
        input = nil
        XCTAssertEqual(disposed.with { $0 }, 3)
    }

    func testNetworkInterruptionLongerThanSevenSecondsResumesThePendingRange() {
        let postbox = Postbox()
        let subscribed = expectation(description: "pending range")
        let sender = Atomic<(((Data, Bool)) -> Void)?>(value: nil)
        postbox.mediaBox.requested = { _, send in
            _ = sender.swap(send)
            subscribed.fulfill()
        }
        let input = resource(postbox)
        let done = expectation(description: "resumed range")
        input.read(0, count: 4) { data in
            XCTAssertEqual(data, Data([1, 2, 3, 4]))
            done.fulfill()
        }
        wait(for: [subscribed], timeout: 1)
        DispatchQueue.global().asyncAfter(deadline: .now() + 7.2) {
            sender.with { $0?((Data([1, 2, 3, 4]), true)) }
        }
        wait(for: [done], timeout: 9)
        withExtendedLifetime(input) {}
    }

    func testPendingReadsStayBoundedUntilDataOrCancellation() {
        let postbox = Postbox()
        let subscribed = expectation(description: "bounded subscriptions")
        subscribed.expectedFulfillmentCount = 4
        postbox.mediaBox.requested = { _, _ in subscribed.fulfill() }
        let cancelled = expectation(description: "cancelled reads")
        cancelled.expectedFulfillmentCount = 4
        var input: IsolatedMediaResourceInput? = resource(postbox)
        for _ in 0 ..< 4 { input?.read(0, count: 4) { XCTAssertNil($0); cancelled.fulfill() } }
        wait(for: [subscribed], timeout: 1)
        let rejected = expectation(description: "excess read")
        input?.read(0, count: 4) { XCTAssertNil($0); rejected.fulfill() }
        wait(for: [rejected], timeout: 1)
        input = nil
        wait(for: [cancelled], timeout: 1)
    }

    func testSynchronousCacheHitCompletesAndReleasesSubscription() {
        let postbox = Postbox()
        postbox.mediaBox.requested = { _, send in send((Data([1, 2, 3, 4]), true)) }
        let disposed = expectation(description: "cache subscription disposed")
        postbox.mediaBox.disposed = { disposed.fulfill() }
        let input = resource(postbox)
        let done = expectation(description: "cache hit")
        input.read(0, count: 4) { XCTAssertEqual($0, Data([1, 2, 3, 4])); done.fulfill() }
        wait(for: [done, disposed], timeout: 1)
    }

    func testHelperLossDrainsOldReadsWithoutCancellingReusableResourceInput() {
        assertPendingReadReset(chunk: false)
    }

    func testHelperLossDrainsOldReadsWithoutCancellingReusableChunkInput() {
        assertPendingReadReset(chunk: true)
    }

    private func assertPendingReadReset(chunk: Bool) {
        let postbox = Postbox()
        let subscribed = expectation(description: "pending reads")
        subscribed.expectedFulfillmentCount = 4
        let sender = Atomic<(((Data, Bool)) -> Void)?>(value: nil)
        postbox.mediaBox.requested = { _, send in
            _ = sender.swap(send)
            subscribed.fulfill()
        }
        let released = expectation(description: "pin released on final cancellation")
        postbox.mediaBox.released = { released.fulfill() }
        let input: MediaDecodeInputXPC & MediaDecodeInputLifecycle
        let cancel: () -> Void
        if chunk {
            let value = IsolatedChunkMediaInput(mediaBox: postbox.mediaBox, resource: MediaResource(id: MediaResourceId(stringRepresentation: "recovering")), size: 16)
            input = value; cancel = value.cancel
        } else {
            let value = resource(postbox)
            input = value; cancel = value.cancel
        }
        let cancelled = expectation(description: "old callbacks completed once")
        cancelled.expectedFulfillmentCount = 4
        for _ in 0 ..< 4 { input.read(0, count: 4) { XCTAssertNil($0); cancelled.fulfill() } }
        wait(for: [subscribed], timeout: 1)
        input.cancelPendingReads()
        wait(for: [cancelled], timeout: 1)
        postbox.mediaBox.requested = { _, send in send((Data([1, 2, 3, 4]), true)) }
        let resumed = expectation(description: "range provider reused")
        input.read(0, count: 4) { XCTAssertEqual($0, Data([1, 2, 3, 4])); resumed.fulfill() }
        wait(for: [resumed], timeout: 1)
        sender.with { $0?((Data(repeating: 9, count: 4), true)) }
        cancel()
        wait(for: [released], timeout: 1)
    }

    func testKnownDirectResourceSizeStartsRangeInputWithoutWaitingForWholeFile() {
        let postbox = Postbox()
        let retained = expectation(description: "range provider retained")
        postbox.mediaBox.kept = { retained.fulfill() }
        let released = expectation(description: "range provider released")
        postbox.mediaBox.released = { released.fulfill() }
        let queue = Queue(name: "test.media.known-size")
        let holder = Atomic<IsolatedMediaFrameSource?>(value: nil)
        let disposable = MetaDisposable()
        queue.async {
            let source = IsolatedMediaFrameSource(queue: queue, postbox: postbox, userLocation: .other, userContentType: .other, resourceReference: MediaResourceReference(resource: MediaResource(id: MediaResourceId(stringRepresentation: "known-size"))), tempFilePath: nil, limitedFileRange: nil, streamable: true, isSeekable: true, video: true, preferSoftwareDecoding: true, fetchAutomatically: false, resourceSize: 16)
            _ = holder.swap(source)
            disposable.set(source.seek(timestamp: 0).start())
        }
        wait(for: [retained], timeout: 1)
        queue.async {
            disposable.dispose()
            _ = holder.swap(nil)
        }
        wait(for: [released], timeout: 1)
    }

    func testVideoPresentationPreservesExactTimestampsAndPixelBuffer() throws {
        var pixel: CVPixelBuffer?
        XCTAssertEqual(CVPixelBufferCreate(kCFAllocatorDefault, 2, 2, kCVPixelFormatType_32BGRA, nil, &pixel), kCVReturnSuccess)
        let buffer = try XCTUnwrap(pixel)
        let frame = MediaDecodeVideoFrame(pixelBuffer: buffer, pts: CMTime(value: 1001, timescale: 30000), duration: CMTime(value: 1001, timescale: 30000))
        let sample = try XCTUnwrap(isolatedMediaTrackFrame(frame, offset: CMTime(value: 1, timescale: 1)))
        XCTAssertEqual(sample.position, CMTime(value: 31001, timescale: 30000))
        XCTAssertEqual(sample.duration, frame.duration)
        XCTAssertTrue(CMSampleBufferGetImageBuffer(sample.sampleBuffer) === buffer)
    }

    func testAudioPresentationPreservesSamplesAndTimestamp() throws {
        let frame = MediaDecodeAudioFrame(data: Data(repeating: 1, count: 4096), sampleCount: 1024, sampleRate: 44100, channels: 2, pts: CMTime(value: 1024, timescale: 44100), duration: CMTime(value: 1024, timescale: 44100))
        let sample = try XCTUnwrap(isolatedMediaAudioTrackFrame(frame, reset: true))
        XCTAssertEqual(sample.position, frame.pts)
        XCTAssertEqual(sample.duration, frame.duration)
        XCTAssertEqual(CMSampleBufferGetNumSamples(sample.sampleBuffer), 1024)
        XCTAssertEqual(CMSampleBufferGetTotalSampleSize(sample.sampleBuffer), 4096)
        XCTAssertTrue(sample.resetDecoder)
        let invalid = MediaDecodeAudioFrame(data: frame.data, sampleCount: 1024, sampleRate: 48000, channels: 2, pts: frame.pts, duration: frame.duration)
        XCTAssertNil(isolatedMediaAudioTrackFrame(invalid, reset: false))
    }

    func testFileRequestsRemainBoundedAndOffMain() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1, 2, 3, 4]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let input = try XCTUnwrap(IsolatedMediaFileInput(path: url.path))
        input.read(Int64.max, count: Int32.max) { XCTAssertNil($0) }
        let done = expectation(description: "bounded read")
        input.read(2, count: 524288) { data in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(data, Data([3, 4]))
            done.fulfill()
        }
        wait(for: [done], timeout: 1)
    }
}
