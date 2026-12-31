import Foundation
import XCTest
import SwiftSignalKit
import TelegramMediaResources
@testable import TelegramMedia

final class VideoRenderUploadTests: XCTestCase {
    private let info = PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false, frame: { nil })

    private func tempPath() -> String {
        FileManager.default.temporaryDirectory.appendingPathComponent("video-upload-test-" + UUID().uuidString).path
    }

    private func file(_ data: Data) throws -> URL {
        let url = URL(fileURLWithPath: tempPath())
        try data.write(to: url)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func record(_ state: inout VideoRenderUploadState, event: PendingVideoRenderEvent, path: String, bytes: inout Data, completions: inout Int) throws {
        try state.update(event, finalPath: path) { chunk in
            switch chunk {
            case let .data(offset, data, complete):
                XCTAssertEqual(Int(offset), bytes.count)
                bytes.append(data)
                completions += complete ? 1 : 0
            case let .header(data): bytes.replaceSubrange(0 ..< data.count, with: data)
            }
        }
    }

    func testUploadStateBodyExposureThresholdChunkingAndRename() throws {
        let reserved: Int64 = 10_487_159
        var blank = VideoRenderUploadState()
        let empty = try file(Data(count: Int(reserved)))
        try blank.update(.progress(path: empty.path, size: reserved, headerSize: reserved), finalPath: empty.path) { _ in XCTFail("only the header has been written") }
        XCTAssertEqual(blank.offset, 0)
        let header = 1024 * 1024 + 48
        var source = Data(repeating: 0x31, count: 12 * 1024 * 1024)
        let url = try file(source)
        var state = VideoRenderUploadState(), received = Data(), completions = 0
        try record(&state, event: .progress(path: url.path, size: Int64(source.count), headerSize: Int64(header)), path: url.path, bytes: &received, completions: &completions)
        XCTAssertGreaterThan(received.count, header); XCTAssertEqual(completions, 0); XCTAssertFalse(state.isComplete)
        let body = received.subdata(in: header ..< received.count)
        source.replaceSubrange(0 ..< header, with: Data(repeating: 0x72, count: header))
        source.append(Data(repeating: 0x53, count: 3 * 1024 * 1024 + 37))
        try source.write(to: url)
        try record(&state, event: .completed(true), path: url.path, bytes: &received, completions: &completions)
        XCTAssertEqual(received, source); XCTAssertEqual(body, source.subdata(in: header ..< 12 * 1024 * 1024))
        XCTAssertEqual(completions, 1); XCTAssertTrue(state.isComplete)
        try record(&state, event: .completed(true), path: url.path, bytes: &received, completions: &completions)
        XCTAssertEqual(completions, 1)

        for size in [32 * 1024, 1024 * 1024 + 47, 10 * 1024 * 1024] {
            let small = Data(repeating: 0x42, count: size)
            let smallUrl = try file(small)
            var s = VideoRenderUploadState(), r = Data(), c = 0
            try record(&s, event: .progress(path: smallUrl.path, size: Int64(size), headerSize: 32_768), path: smallUrl.path, bytes: &r, completions: &c)
            XCTAssertTrue(r.isEmpty)
            try record(&s, event: .completed(true), path: smallUrl.path, bytes: &r, completions: &c)
            XCTAssertEqual(r, small); XCTAssertEqual(c, 1)
        }

        let boundedSrc = Data(repeating: 0x55, count: 11 * 1024 * 1024 + 333)
        let initial = try file(boundedSrc), final = try file(boundedSrc + Data([1, 2, 3]))
        var bState = VideoRenderUploadState(), chunks: [(Int64, Int)] = [], complete = false
        try bState.update(.progress(path: initial.path, size: Int64(boundedSrc.count), headerSize: 32_768), finalPath: final.path) {
            if case let .data(offset, data, false) = $0 { chunks.append((offset, data.count)) }
        }
        XCTAssertGreaterThan(try XCTUnwrap(chunks.first).1, 10 * 1024 * 1024)
        XCTAssertLessThanOrEqual(try XCTUnwrap(chunks.first).1, 10 * 1024 * 1024 + 512 * 1024)
        XCTAssertTrue(chunks.dropFirst().allSatisfy { $0.1 <= 512 * 1024 })
        for stopAfter in 1 ... 2 {
            var reading = bState, sent = 0
            XCTAssertThrowsError(try reading.update(.completed(true), finalPath: final.path, accepts: { _, _ in sent < stopAfter }) { chunk in
                if case .data(_, _, true) = chunk { XCTFail("cancelled before completion") }
                sent += 1
            })
            XCTAssertEqual(sent, stopAfter)
            XCTAssertFalse(reading.isComplete)
        }
        try bState.update(.completed(true), finalPath: final.path) { if case .data(_, _, true) = $0 { complete = true } }
        XCTAssertTrue(complete); XCTAssertEqual(bState.offset, Int64(boundedSrc.count + 3))

        var changed = VideoRenderUploadState()
        XCTAssertThrowsError(try changed.update(.completed(true), finalPath: final.path) { chunk in
            guard case let .data(offset, _, false) = chunk, offset == 0 else { return XCTFail("read a changed file") }
            XCTAssertNotNil(try? Data([1]).write(to: final))
        })
        XCTAssertFalse(changed.isComplete)

        for alreadyExposed in [false, true] {
            var data = Data(repeating: 0x21, count: 12 * 1024 * 1024)
            let temp = try file(data), renamed = try file(Data())
            var s = VideoRenderUploadState(), r = Data(), c = 0
            if alreadyExposed { try record(&s, event: .progress(path: temp.path, size: Int64(data.count), headerSize: Int64(header)), path: renamed.path, bytes: &r, completions: &c) }
            data.replaceSubrange(0 ..< header, with: Data(repeating: 0x75, count: header))
            data.append(Data(repeating: 0x64, count: 1024 * 1024 + 19))
            try data.write(to: temp); try FileManager.default.removeItem(at: renamed); try FileManager.default.moveItem(at: temp, to: renamed)
            try record(&s, event: .progress(path: temp.path, size: Int64(data.count), headerSize: Int64(header)), path: renamed.path, bytes: &r, completions: &c)
            try record(&s, event: .completed(true), path: renamed.path, bytes: &r, completions: &c)
            XCTAssertEqual(r, data); XCTAssertEqual(c, 1)
        }
    }

    func testAnUploadCannotFinishWithAnotherRenderAtItsPath() throws {
        for (streaming, duringRead) in [(false, false), (true, true), (false, true)] {
            let bytes = Data(repeating: 1, count: duringRead ? 11 * 1024 * 1024 : 32), url = try file(bytes)
            let registry = PendingVideoRenders.shared, pipe = ValuePipe<PendingVideoRenderEvent>()
            registry.add(path: url.path, info: info, rendering: pipe.signal())
            defer { registry.cancel(path: url.path) }
            let fetch = fetchMovMediaResource(resource: LocalFileVideoMediaResource(randomId: .random(in: 1 ... .max), path: url.path))
            let done = expectation(description: "old upload stopped"), reading = DispatchSemaphore(value: 0), resume = DispatchSemaphore(value: 0)
            func start() -> Disposable {
                fetch.start(next: { result in
                    switch result {
                    case let .dataPart(offset, data, _, _) where offset == 0 && duringRead:
                        XCTAssertEqual(data.first, 1)
                        reading.signal()
                        _ = resume.wait(timeout: .now() + 5)
                    case let .moveLocalFile(path):
                        try? FileManager.default.removeItem(atPath: path)
                        XCTFail("copied the replacement")
                    case .reset: break
                    case let .dataPart(_, data, _, _) where data.first == 1: XCTFail("continued reading after cancellation")
                    default: XCTFail("mixed two videos")
                    }
                }, error: { _ in done.fulfill() }, completed: { XCTFail("completed a cancelled upload"); done.fulfill() })
            }
            var disposable: Disposable?
            if duringRead {
                disposable = start()
                pipe.putNext(streaming ? .progress(path: url.path, size: Int64(bytes.count), headerSize: 32_768) : .completed(true))
                XCTAssertEqual(reading.wait(timeout: .now() + 5), .success)
            }
            if streaming || !duringRead { pipe.putNext(.completed(true)) }
            registry.cancel(path: url.path)
            try Data(repeating: 2, count: bytes.count + 1).write(to: url)
            registry.add(path: url.path, info: info, rendering: .single(.completed(true)))
            if duringRead { resume.signal() } else { disposable = start() }
            wait(for: [done], timeout: 6)
            disposable?.dispose()
        }
    }

    func testMakingACoverCanAskForTheCurrentFrame() {
        let done = expectation(description: "cover")
        var cover: PendingVideoRenderInfo!
        cover = PendingVideoRenderInfo(duration: 1, dimensions: .zero, hasAudio: false) {
            XCTAssertNil(cover.frame)
            return Data([1])
        }
        Queue().async { [cover] in
            XCTAssertEqual(cover?.frame, Data([1]))
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testUploadStateRejectsErrorsTruncationHeaderGrowthAndInvalidHeaders() throws {
        let url = try file(Data(repeating: 0x22, count: 12 * 1024 * 1024))
        var state = VideoRenderUploadState(), completed = false
        let capture: (VideoRenderUploadChunk) -> Void = { if case .data(_, _, true) = $0 { completed = true } }
        XCTAssertThrowsError(try state.update(.completed(false), finalPath: url.path, emit: capture))
        XCTAssertThrowsError(try state.update(.completed(true), finalPath: url.path + ".missing", emit: capture))
        try state.update(.progress(path: url.path, size: 12_582_912, headerSize: 32_768), finalPath: url.path, emit: capture)
        XCTAssertThrowsError(try state.update(.progress(path: url.path, size: 100, headerSize: 32_768), finalPath: url.path, emit: capture))
        XCTAssertThrowsError(try state.update(.progress(path: url.path, size: 12_582_912, headerSize: 1_048_576), finalPath: url.path) { _ in })
        XCTAssertThrowsError(try state.update(.progress(path: url.path + ".other", size: 12_582_912, headerSize: 32_768), finalPath: url.path) { _ in })
        let handle = try FileHandle(forWritingTo: url)
        handle.seek(toFileOffset: 12_582_911)
        handle.write(Data([1]))
        handle.closeFile()
        XCTAssertThrowsError(try state.update(.completed(true), finalPath: url.path, emit: capture))
        XCTAssertFalse(state.isComplete)
        try Data([1, 2, 3]).write(to: url)
        XCTAssertThrowsError(try state.update(.completed(true), finalPath: url.path, emit: capture))
        XCTAssertFalse(completed)

        let badUrl = try file(Data(repeating: 1, count: 12 * 1024 * 1024))
        for header: Int64 in [0, 13_631_488, Int64(Int32.max) + 1] {
            var s = VideoRenderUploadState(), emitted = false
            XCTAssertThrowsError(try s.update(.progress(path: badUrl.path, size: 12_582_912, headerSize: header), finalPath: badUrl.path) { _ in emitted = true })
            XCTAssertFalse(emitted)
        }
        let registry = PendingVideoRenders()
        registry.add(path: badUrl.path, info: info, rendering: .single(.progress(path: badUrl.path, size: Int64.max, headerSize: Int64(Int32.max) + 1)))
        var result: Bool?
        let d = try XCTUnwrap(registry.result(for: badUrl.path)).start(next: { result = $0 })
        XCTAssertEqual(result, false); XCTAssertEqual(streamingVideoHeaderSize(path: badUrl.path), 32 * 1024)
        d.dispose(); registry.cancel(path: badUrl.path)
    }

    func testPendingRegistryLifecycleGenerationsCancellationAndReentrancy() throws {
        let registry = PendingVideoRenders()

        let genPath = tempPath()
        let old = ValuePipe<PendingVideoRenderEvent>(), cur = ValuePipe<PendingVideoRenderEvent>()
        registry.add(path: genPath, info: info, rendering: old.signal())
        registry.add(path: genPath, info: info, rendering: cur.signal())
        cur.putNext(.progress(path: genPath + ".new", size: 2 * 1024 * 1024, headerSize: 65536))
        old.putNext(.progress(path: genPath + ".old", size: 2 * 1024 * 1024, headerSize: 131072))
        old.putNext(.completed(true))
        XCTAssertEqual(streamingVideoHeaderSize(path: genPath), 65536)
        var done: Bool?
        let dGen = try XCTUnwrap(registry.result(for: genPath)).start(next: { done = $0 })
        XCTAssertNil(done); cur.putNext(.completed(true)); XCTAssertEqual(done, true)
        dGen.dispose(); registry.cancel(path: genPath)

        let hintPath = tempPath(), pipe = ValuePipe<PendingVideoRenderEvent>()
        registry.add(path: hintPath, info: info, rendering: pipe.signal())
        XCTAssertEqual(streamingVideoHeaderSize(path: hintPath), 32 * 1024)
        var sawProgress = false
        let dEvents = try XCTUnwrap(registry.upload(for: hintPath)).events.start(next: { if case .progress = $0 { XCTAssertEqual(streamingVideoHeaderSize(path: hintPath), 1048624); sawProgress = true } })
        let queue = Queue(), gate = DispatchSemaphore(value: 0)
        queue.async { gate.wait() }
        let queued = expectation(description: "queued"); queued.expectedFulfillmentCount = 2
        let dQueued = (try XCTUnwrap(registry.upload(for: hintPath)).events |> deliverOn(queue)).start(next: { _ in XCTAssertEqual(streamingVideoHeaderSize(path: hintPath), 1048624); queued.fulfill() })
        pipe.putNext(.progress(path: hintPath + ".writing", size: 12_582_912, headerSize: 1048624))
        XCTAssertTrue(sawProgress)
        pipe.putNext(.completed(true))
        var replayed: Bool?
        let dRes = try XCTUnwrap(registry.result(for: hintPath)).start(next: { replayed = $0 })
        XCTAssertEqual(replayed, true); XCTAssertEqual(streamingVideoHeaderSize(path: hintPath), 1048624)
        gate.signal(); wait(for: [queued], timeout: 4)
        dEvents.dispose(); dQueued.dispose(); dRes.dispose(); registry.cancel(path: hintPath)
        XCTAssertEqual(streamingVideoHeaderSize(path: hintPath), 32 * 1024)

        let cancelUrl = try file(Data([1, 2, 3]))
        var disposed = false, cancelRes: Bool?
        registry.add(path: cancelUrl.path, info: info, rendering: Signal { _ in ActionDisposable { disposed = true } })
        let dCancel = try XCTUnwrap(registry.result(for: cancelUrl.path)).start(next: { cancelRes = $0 })
        registry.cancel(path: cancelUrl.path)
        XCTAssertTrue(disposed); XCTAssertEqual(cancelRes, false); XCTAssertNil(registry.upload(for: cancelUrl.path)); XCTAssertFalse(FileManager.default.fileExists(atPath: cancelUrl.path))
        dCancel.dispose()

        let repPath = tempPath(), newest = ValuePipe<PendingVideoRenderEvent>()
        registry.add(path: repPath, info: info, rendering: .never())
        var started = false
        let dPrev = try XCTUnwrap(registry.result(for: repPath)).start(next: { if !$0 { registry.add(path: repPath, info: self.info, rendering: newest.signal()); newest.putNext(.progress(path: repPath + ".newest", size: 2 * 1024 * 1024, headerSize: 65536)) } })
        registry.add(path: repPath, info: info, rendering: Signal { _ in started = true; return EmptyDisposable })
        XCTAssertFalse(started); XCTAssertEqual(streamingVideoHeaderSize(path: repPath), 65536)
        dPrev.dispose(); registry.cancel(path: repPath)

        let retryUrl = try file(Data([1, 2, 3])), retry = ValuePipe<PendingVideoRenderEvent>()
        registry.add(path: retryUrl.path, info: info, rendering: .never())
        let dRetry = try XCTUnwrap(registry.result(for: retryUrl.path)).start(next: { if !$0 { registry.add(path: retryUrl.path, info: self.info, rendering: retry.signal()); try? Data([4, 5, 6]).write(to: retryUrl); retry.putNext(.progress(path: retryUrl.path + ".retry", size: 2 * 1024 * 1024, headerSize: 65536)) } })
        registry.cancel(path: retryUrl.path)
        XCTAssertEqual(try Data(contentsOf: retryUrl), Data([4, 5, 6])); XCTAssertEqual(streamingVideoHeaderSize(path: retryUrl.path), 65536)
        dRetry.dispose(); registry.cancel(path: retryUrl.path)

        let subPath = tempPath()
        registry.add(path: subPath, info: info, rendering: .never())
        var oldSub: Bool?, newSub: Bool?
        let dOld = try XCTUnwrap(registry.result(for: subPath)).start(next: { oldSub = $0 })
        registry.add(path: subPath, info: info, rendering: .never())
        XCTAssertEqual(oldSub, false)
        let dNew = try XCTUnwrap(registry.result(for: subPath)).start(next: { newSub = $0 })
        XCTAssertNil(newSub); registry.cancel(path: subPath); XCTAssertEqual(newSub, false)
        dOld.dispose(); dNew.dispose()
    }
}
