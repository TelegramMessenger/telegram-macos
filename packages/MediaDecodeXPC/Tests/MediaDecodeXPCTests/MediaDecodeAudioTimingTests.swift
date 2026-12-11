import XCTest
import IOSurface
import CoreMedia
import MediaDecodeTransport
@testable import MediaDecodeXPC

final class MediaDecodeAudioTimingTests: XCTestCase {
    func testLocalAudioPacketMemoryAfterClose() throws {
        guard let count = ProcessInfo.processInfo.environment["MEDIA_PACKET_BENCH_COUNT"].flatMap(Int.init), count > 0 else {
            throw XCTSkip("Set MEDIA_PACKET_BENCH_COUNT to measure the local audio reader")
        }
        let host = MediaDecodeAudioTimingHost()
        host.pts = 0
        host.sampleCount = 882
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "local audio opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: true) { result in
            stream = try? result.get()
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let expected = Data(repeating: 1, count: Int(host.sampleCount) * 4)
        func read() throws {
            let reply = DispatchSemaphore(value: 0)
            var matches = false
            try XCTUnwrap(stream).read { result in
                if case let .success(.audio(frame)) = result { matches = frame.data == expected }
                reply.signal()
            }
            XCTAssertEqual(reply.wait(timeout: .now() + 2), .success)
            XCTAssertTrue(matches)
        }
        func heapKiB() -> Int {
            var stats = malloc_statistics_t()
            malloc_zone_statistics(nil, &stats)
            return stats.size_in_use / 1024
        }
        for _ in 0 ..< 16 { try read() }
        let before = heapKiB()
        let rate = ProcessInfo.processInfo.environment["MEDIA_PACKET_BENCH_RATE"].flatMap(Double.init) ?? 0
        let started = DispatchTime.now().uptimeNanoseconds
        for index in 0 ..< count {
            try read()
            if rate > 0 {
                let elapsed = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e9
                let remaining = Double(index + 1) / rate - elapsed
                if remaining > 0 { Thread.sleep(forTimeInterval: remaining) }
            }
        }
        let duration = Double(DispatchTime.now().uptimeNanoseconds - started) / 1e6
        let playing = heapKiB()
        stream?.close()
        stream = nil
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        let closed = heapKiB()
        let idle = TimeInterval(ProcessInfo.processInfo.environment["MEDIA_PACKET_BENCH_IDLE"] ?? "") ?? 10.5
        RunLoop.current.run(until: Date(timeIntervalSinceNow: idle))
        XCTAssertEqual(host.reads, count + 16)
        print("MEDIA_PACKET reads=\(count) ms=\(duration) before=\(before) playing=\(playing) closedGrowth=\(closed - before) idleGrowth=\(heapKiB() - before)")
        withExtendedLifetime(client) {}
    }

    func testAudioRingPoolFootprintAcrossPlaybackAndIdle() throws {
        guard let hold = ProcessInfo.processInfo.environment["MEDIA_RING_BENCH_HOLD"].flatMap(TimeInterval.init) else {
            throw XCTSkip("Set MEDIA_RING_BENCH_HOLD to sample the audio ring pool")
        }
        let host = MediaDecodeAudioTimingHost()
        host.pts = 0
        host.sampleCount = 8192
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        func phase(_ name: String) {
            print("MEDIA_RING phase=\(name) pid=\(getpid()) reads=\(host.reads)")
            fflush(stdout)
            Thread.sleep(forTimeInterval: hold)
        }
        func open() throws -> MediaDecodeStream {
            let opened = expectation(description: "opened")
            var stream: MediaDecodeStream?
            client.open(path: url.path, audio: true) { result in
                stream = try? result.get()
                opened.fulfill()
            }
            wait(for: [opened], timeout: 2)
            return try XCTUnwrap(stream)
        }
        let expected = Data(repeating: 1, count: Int(host.sampleCount) * 4)
        func read(_ stream: MediaDecodeStream) {
            let decoded = expectation(description: "decoded")
            stream.read { result in
                if case let .success(.audio(frame)) = result { XCTAssertEqual(frame.data, expected) }
                else { XCTFail("missing audio") }
                decoded.fulfill()
            }
            wait(for: [decoded], timeout: 2)
        }
        phase("baseline")
        var streams: [MediaDecodeStream] = []
        for _ in 0 ..< 4 {
            let stream = try open()
            for _ in 0 ..< MediaDecodeLimits.audioCapacity / expected.count { read(stream) }
            streams.append(stream)
        }
        phase("playing")
        for stream in streams { stream.close() }
        streams.removeAll()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.1))
        phase("closed")
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.5))
        phase("idle")
        let resumed = try open()
        read(resumed)
        resumed.close()
        XCTAssertEqual(host.reads, 129)
    }

    func testNativePCMFormatsRetainLayoutAndPrecision() {
        for format in [MediaDecodePCMFormat.int16, .float32, .planarInt16, .planarFloat32] {
            let description = format.description(sampleRate: 48000, channels: 2)
            XCTAssertEqual(MediaDecodePCMFormat(description: description), format)
            XCTAssertEqual(description.mBytesPerFrame, UInt32(format.bytesPerSample * (format.isPlanar ? 1 : 2)))
            XCTAssertEqual(description.mBitsPerChannel, UInt32(format.bytesPerSample * 8))
        }
        var description = MediaDecodePCMFormat.int16.description(sampleRate: 48000, channels: 2)
        description.mFormatFlags |= kAudioFormatFlagIsBigEndian
        XCTAssertNil(MediaDecodePCMFormat(description: description))
        description = MediaDecodePCMFormat.float32.description(sampleRate: 48000, channels: 2)
        description.mBitsPerChannel = 64
        XCTAssertNil(MediaDecodePCMFormat(description: description))
    }

    func testBatchReadsUseOneIPCAndSeekDropsTheRemainingPackets() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeAudioTimingHost()
        host.batched = true
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "batch audio opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: true) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        for index in 0 ..< 2 {
            let decoded = expectation(description: "packet \(index)")
            value.read { result in
                guard case let .success(.audio(frame)) = result else { XCTFail("missing packet"); decoded.fulfill(); return }
                XCTAssertEqual(frame.pts, CMTime(value: Int64(index * 480), timescale: 48000))
                XCTAssertEqual(frame.data, Data(repeating: UInt8(index), count: 1764))
                decoded.fulfill()
            }
            wait(for: [decoded], timeout: 2)
        }
        XCTAssertEqual(host.reads, 1)
        let positioned = expectation(description: "seek drops cache")
        value.seek(to: CMTime(value: 1, timescale: 1)) { XCTAssertTrue($0); positioned.fulfill() }
        wait(for: [positioned], timeout: 2)
        let decoded = expectation(description: "fresh batch after seek")
        value.read { result in
            if case let .success(.audio(frame)) = result { XCTAssertEqual(frame.pts, CMTime(value: 48000, timescale: 48000)) }
            else { XCTFail("seek did not read new batch") }
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 2)
        XCTAssertEqual(host.reads, 2)
        let recovered = expectation(description: "recovery follows delivered packet")
        host.didSeek = { time in XCTAssertEqual(time, CMTime(value: 101, timescale: 100)); recovered.fulfill() }
        host.disconnect()
        wait(for: [recovered], timeout: 2)
        let resumed = expectation(description: "old cache discarded")
        value.read { result in
            if case let .success(.audio(frame)) = result { XCTAssertEqual(frame.pts, CMTime(value: 48480, timescale: 48000)); XCTAssertEqual(frame.data, Data(repeating: 0, count: 1764)) }
            else { XCTFail("recovery did not read fresh batch") }
            resumed.fulfill()
        }
        wait(for: [resumed], timeout: 2)
        XCTAssertEqual(host.reads, 3)
        value.close()
    }

    func testResampledAudioUsesOutputSamplesForDurationAndRecoveryPosition() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeAudioTimingHost()
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "audio opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: true) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        let decoded = expectation(description: "resampled frame")
        value.read { result in
            if case let .success(.audio(frame)) = result {
                XCTAssertEqual(frame.sampleRate, 44100)
                XCTAssertEqual(frame.sampleCount, 579)
                XCTAssertEqual(frame.data, Data(repeating: 1, count: 579 * 4))
                XCTAssertEqual(frame.pts, CMTime(value: -312, timescale: 48000))
                XCTAssertEqual(frame.duration, CMTime(value: 579, timescale: 44100))
            } else { XCTFail("audio read failed") }
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 2)
        let resumed = expectation(description: "sample precise recovery")
        host.didSeek = { time in
            XCTAssertEqual(time, CMTimeAdd(CMTime(value: -312, timescale: 48000), CMTime(value: 579, timescale: 44100)))
            resumed.fulfill()
        }
        host.disconnect()
        wait(for: [resumed], timeout: 2)
        value.close()
    }

    func testSeekTrimPreservesSampleDurationAndPCMBytes() throws {
        guard MediaDecodeLimits.makeBoard() != nil else { throw XCTSkip("IOSurface allocation is unavailable") }
        let host = MediaDecodeAudioTimingHost()
        host.pts = 48000
        host.sampleCount = 882
        host.containerDuration = 1920
        defer { host.disconnect(); host.listener.invalidate() }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try Data([1]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let client = MediaDecodeClient(makeConnection: { NSXPCConnection(listenerEndpoint: host.listener.endpoint) })
        let opened = expectation(description: "audio opened")
        var stream: MediaDecodeStream?
        client.open(path: url.path, audio: true) { result in
            if case let .success(value) = result { stream = value } else { XCTFail("open failed") }
            opened.fulfill()
        }
        wait(for: [opened], timeout: 2)
        let value = try XCTUnwrap(stream)
        let positioned = expectation(description: "seek")
        value.seek(to: CMTime(value: 101, timescale: 100)) { XCTAssertTrue($0); positioned.fulfill() }
        wait(for: [positioned], timeout: 2)
        let decoded = expectation(description: "trimmed PCM")
        value.read { result in
            if case let .success(.audio(frame)) = result {
                XCTAssertEqual(frame.sampleCount, 441)
                XCTAssertEqual(frame.data, Data(repeating: 1, count: 441 * 4))
                XCTAssertEqual(frame.pts, CMTime(value: 101, timescale: 100))
                XCTAssertEqual(frame.duration, CMTime(value: 441, timescale: 44100))
            } else { XCTFail("trimmed audio read failed") }
            decoded.fulfill()
        }
        wait(for: [decoded], timeout: 2)
        value.close()
    }
}

private final class MediaDecodeAudioTimingHost: NSObject, NSXPCListenerDelegate, MediaDecodeServiceXPC {
    let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var board: IOSurface?
    private var ring: IOSurface?
    private var slot: Int32 = 0
    var didSeek: ((CMTime) -> Void)?
    var pts: Int64 = -312
    var sampleCount: Int64 = 579
    var containerDuration: Int64 = 648
    var batched = false
    var reads = 0
    var batchStart: Int64 = 0

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = MediaDecodeLimits.interface()
        connection.exportedObject = self
        lock.lock(); connections.append(connection); lock.unlock()
        connection.resume()
        return true
    }

    func disconnect() {
        lock.lock(); let current = connections; connections.removeAll(); lock.unlock()
        current.forEach { $0.invalidate() }
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        self.board = board; self.ring = ring; self.slot = slot
        _ = MediaDecodeLimits.writeMetadata([0, 0, 44100, 2, 3, 1, 0, Int64(bitPattern: Double(1).bitPattern)], board: board, slot: slot)
        reply(1, nil, nil)
    }
    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void) { reply(0) }

    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) { reply(0, nil, nil) }
    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void) {
        guard let ring, let board else { reply(-1, nil); return }
        reads += 1
        if batched {
            let records = (0 ..< 4).map { index in
                MediaDecodeAudioRecord(data: Data(repeating: UInt8(index), count: 1764), pts: CMTime(value: batchStart + Int64(index * 480), timescale: 48000), sampleCount: 441)
            }
            guard let data = MediaDecodeAudioBatch.encode(records, channels: 2) else { reply(-1, nil); return }
            XCTAssertEqual(data.withUnsafeBytes { MDRingWrite(ring.baseAddress, ring.allocationSize, MediaDecodeLimits.audioCapacity, $0.baseAddress, data.count) }, data.count)
            XCTAssertTrue(MediaDecodeLimits.writeMetadata([4, Int64(data.count)], board: board, slot: slot))
            reply(2, nil)
            return
        }
        let bytes = Data(repeating: 1, count: Int(sampleCount) * 4)
        XCTAssertEqual(bytes.withUnsafeBytes { MDRingWrite(ring.baseAddress, ring.allocationSize, MediaDecodeLimits.audioCapacity, $0.baseAddress, bytes.count) }, bytes.count)
        XCTAssertTrue(MediaDecodeLimits.writeMetadata([pts, containerDuration, 48000, sampleCount, sampleCount * 4, 0, 0, 0, 0, 0], board: board, slot: slot))
        reply(1, nil)
    }
    func releaseFrame(_ id: Int64, frame: Int64) {}
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) {
        batchStart = CMTimeConvertScale(CMTime(value: value, timescale: timescale), timescale: 48000, method: .default).value
        didSeek?(CMTime(value: value, timescale: timescale))
        reply(true)
    }
    func close(_ id: Int64, reply: @escaping () -> Void) { reply() }
    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void) { reply(false) }

    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void) { reply(false, nil, nil, nil) }

    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void) { reply(-1, nil) }

    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void) { reply(nil) }
}
