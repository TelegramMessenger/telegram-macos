import XCTest
import CoreMedia
import CoreVideo
import IOSurface
import MediaDecodeTransport
@testable import MediaDecodeXPC

let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return url
}()

func fixtureURL(_ relativePath: String) -> URL { repoRoot.appendingPathComponent(relativePath) }

func requireBoard() throws -> IOSurface {
    guard let board = MediaDecodeLimits.makeBoard() else { throw XCTSkip("IOSurface unavailable") }
    return board
}

func withTempFile(data: Data = Data([1]), ext: String = "", _ body: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + (ext.isEmpty ? "" : ".\(ext)"))
    if !data.isEmpty { try data.write(to: url) }
    defer { try? FileManager.default.removeItem(at: url) }
    try body(url)
}

func withTempDirectory(_ body: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: url) }
    try body(url)
}

func makePixelBuffer(width: Int, height: Int, format: OSType = kCVPixelFormatType_32BGRA, surfaceBacked: Bool = true) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let attrs: CFDictionary? = surfaceBacked ? [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary : nil
    guard CVPixelBufferCreate(nil, width, height, format, attrs, &buffer) == kCVReturnSuccess, let buffer else { throw XCTSkip("CVPixelBuffer allocation unavailable") }
    return buffer
}

func videoInfoValues(width: Int64 = 2, height: Int64 = 2, durationValue: Int64 = 1, durationTimescale: Int64 = 1, frameRate: Double = 0) -> [Int64] {
    let base: [Int64] = [width, height, 0, 0, durationValue, durationTimescale, 0, Int64(bitPattern: 1.0.bitPattern)]
    return frameRate == 0 ? base : base + [0, 0, 0, 0, 0, 0, 0, Int64(bitPattern: frameRate.bitPattern)]
}

func audioInfoValues(sampleRate: Int64 = 44100, channels: Int64 = 2, durationValue: Int64 = 1, durationTimescale: Int64 = 1, bootstrapBytes: Int64 = 0) -> [Int64] {
    let base: [Int64] = [0, 0, sampleRate, channels, durationValue, durationTimescale, 0, Int64(bitPattern: 1.0.bitPattern)]
    return bootstrapBytes == 0 ? base : base + [0, 0, 0, 0, 0, 0, 0, bootstrapBytes]
}

func videoInfoWire(width: Int64 = 2, height: Int64 = 2, durationValue: Int64 = 1, durationTimescale: Int64 = 1, frameRate: Double = 0) -> Data {
    MediaDecodeWire.encode(videoInfoValues(width: width, height: height, durationValue: durationValue, durationTimescale: durationTimescale, frameRate: frameRate))
}

func audioInfoWire(sampleRate: Int64 = 44100, channels: Int64 = 2, durationValue: Int64 = 1, durationTimescale: Int64 = 1, bootstrapBytes: Int64 = 0) -> Data {
    MediaDecodeWire.encode(audioInfoValues(sampleRate: sampleRate, channels: channels, durationValue: durationValue, durationTimescale: durationTimescale, bootstrapBytes: bootstrapBytes))
}

final class StubMediaInput: NSObject, MediaDecodeInputXPC {
    let data: Data?
    init(data: Data? = nil) { self.data = data }
    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) { reply(data) }
}

final class MediaDecodeTestHost: NSObject, NSXPCListenerDelegate, MediaDecodeServiceXPC {
    let listener = NSXPCListener.anonymous()
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var opens = 0, seeks = 0, reads = 0
    private var heldOpens: [(slot: Int32, release: () -> Void)] = []
    private var closed: [Int64] = []
    private(set) var lastHardwarePreference = true, lastIgnoreEditList = false
    private(set) var lastBoard: IOSurface?, lastRing: IOSurface?
    private(set) var lastSlot: Int32 = 0
    var holdOpens = false
    var openFrame: (IOSurface, Data)?
    var openResult: Int64?
    var openDelay: TimeInterval = 0, readDelay: TimeInterval = 0
    var didOpenRing: ((IOSurface?) -> Void)?
    var closeReply: ((@escaping () -> Void) -> Void)?
    var onClose: (() -> Void)?, onOpenSubmitted: (() -> Void)?, onRead: (() -> Void)?
    var didOpen: ((Int) -> Void)?, didSeek: ((Int, CMTime) -> Void)?, didRelease: ((Int64, Int64) -> Void)?
    var shouldReplyToOpen: ((Int, IOSurface, Int32) -> Bool)?, shouldReplyToSeek: ((Int) -> Bool)?, shouldReplyToRead: ((Int64) -> Bool)?
    var readOutput: ((Int64) -> (Int32, IOSurface?))?
    var pingReply: ((@escaping (Bool) -> Void) -> Void)?
    var firstFrameReply: ((IOSurface, Int32, @escaping (Int32, IOSurface?) -> Void) -> Void)?
    var metadataReply: ((FileHandle, IOSurface, Int32, String, @escaping (Bool, String?, String?, IOSurface?) -> Void) -> Void)?

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    var readCount: Int { lock.lock(); defer { lock.unlock() }; return reads }
    var openSlots: [Int32] { lock.lock(); defer { lock.unlock() }; return heldOpens.map(\.slot) }
    var closedIDs: [Int64] { lock.lock(); defer { lock.unlock() }; return closed }
    func releaseOpen(_ index: Int) { lock.lock(); let fn = heldOpens[index].release; lock.unlock(); fn() }
    func makeConnection() -> NSXPCConnection { NSXPCConnection(listenerEndpoint: listener.endpoint) }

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
    func stop() { disconnect(); listener.invalidate() }

    func ping(reply: @escaping (Bool) -> Void) { if let pingReply { pingReply(reply) } else { reply(true) } }
    func open(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        lastRing = ring; didOpenRing?(ring)
        replyToOpen(board: board, slot: slot, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, reply: reply)
    }
    func openInput(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, ring: IOSurface?, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        lastRing = ring; didOpenRing?(ring)
        replyToOpen(board: board, slot: slot, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, reply: reply)
    }
    private func replyToOpen(board: IOSurface, slot: Int32, audio: Bool, hardware: Bool, ignoreEditList: Bool, reply: @escaping (Int64, IOSurface?, Data?) -> Void) {
        lock.lock()
        opens += 1; let count = opens
        lastHardwarePreference = hardware; lastIgnoreEditList = ignoreEditList; lastBoard = board; lastSlot = slot
        let defaults = audio ? audioInfoValues(durationValue: 3) : videoInfoValues()
        if holdOpens {
            heldOpens.append((slot, {
                _ = MediaDecodeLimits.writeMetadata(defaults, board: board, slot: slot)
                reply(self.openResult ?? Int64(count), self.openFrame?.0, self.openFrame?.1)
                self.didOpen?(count)
            }))
            lock.unlock(); onOpenSubmitted?(); return
        }
        lock.unlock()
        _ = MediaDecodeLimits.writeMetadata(defaults, board: board, slot: slot)
        guard shouldReplyToOpen?(count, board, slot) ?? true else { return }
        DispatchQueue.global().asyncAfter(deadline: .now() + openDelay) {
            reply(self.openResult ?? Int64(count), self.openFrame?.0, self.openFrame?.1)
            self.didOpen?(count)
        }
    }
    func openAsset(_ file: FileHandle, board: IOSurface, slot: Int32, audio: Bool, options: Data, fileExtension: String, ring: IOSurface?, reply: @escaping (Int64) -> Void) { reply(0) }
    func read(_ id: Int64, reply: @escaping (Int32, IOSurface?) -> Void) { read(id, releasingFrame: 0, reply: reply) }
    func read(_ id: Int64, releasingFrame: Int64, reply: @escaping (Int32, IOSurface?) -> Void) {
        lock.lock(); reads += 1; lock.unlock(); onRead?()
        guard shouldReplyToRead?(id) ?? true else { return }
        let output = readOutput?(id) ?? (0, nil)
        DispatchQueue.global().asyncAfter(deadline: .now() + readDelay) { reply(output.0, output.1) }
    }
    func releaseFrame(_ id: Int64, frame: Int64) { didRelease?(id, frame) }
    func seek(_ id: Int64, value: Int64, timescale: Int32, reply: @escaping (Bool) -> Void) {
        lock.lock(); seeks += 1; let count = seeks; lock.unlock()
        didSeek?(count, CMTime(value: value, timescale: timescale))
        guard shouldReplyToSeek?(count) ?? true else { return }
        reply(true)
    }
    func close(_ id: Int64, reply: @escaping () -> Void) {
        lock.lock(); closed.append(id); lock.unlock()
        if let closeReply { closeReply(reply) } else { reply() }
        onClose?()
    }
    func timing(_ file: FileHandle, board: IOSurface, slot: Int32, fragment: Bool, reply: @escaping (Bool) -> Void) { reply(false) }
    func metadata(_ file: FileHandle, board: IOSurface, slot: Int32, fileExtension: String, reply: @escaping (Bool, String?, String?, IOSurface?) -> Void) {
        if let metadataReply { metadataReply(file, board, slot, fileExtension, reply) } else { reply(false, nil, nil, nil) }
    }
    func firstFrame(_ input: MediaDecodeInputXPC, size: Int64, board: IOSurface, slot: Int32, width: Int32, height: Int32, reply: @escaping (Int32, IOSurface?) -> Void) {
        if let firstFrameReply { firstFrameReply(board, slot, reply) } else { reply(-1, nil) }
    }
    func thumbnail(_ file: FileHandle, board: IOSurface, slot: Int32, maximumSide: Int32, reply: @escaping (IOSurface?) -> Void) { reply(nil) }
}

func withHostClient(poisonFile: URL? = nil, onDisconnect: ((MediaDecodeError, [Int32: UInt32]) -> Void)? = nil, _ body: (MediaDecodeTestHost, MediaDecodeClient) throws -> Void) throws {
    _ = try requireBoard()
    let host = MediaDecodeTestHost()
    defer { host.stop() }
    try body(host, MediaDecodeClient(poisonFile: poisonFile, onDisconnect: onDisconnect, makeConnection: host.makeConnection))
}

func withFileHostClient(data: Data = Data([1]), ext: String = "", poisonFile: URL? = nil, onDisconnect: ((MediaDecodeError, [Int32: UInt32]) -> Void)? = nil, _ body: (URL, MediaDecodeTestHost, MediaDecodeClient) throws -> Void) throws {
    try withTempFile(data: data, ext: ext) { url in
        try withHostClient(poisonFile: poisonFile, onDisconnect: onDisconnect) { host, client in try body(url, host, client) }
    }
}

extension XCTestCase {
    func openStream(_ client: MediaDecodeClient, path: String, audio: Bool = false, hardware: Bool = true, ignoreEditList: Bool = false, prefetchVideo: Bool = false, timeout: TimeInterval = 2) throws -> MediaDecodeStream {
        let done = expectation(description: "open")
        var result: Result<MediaDecodeStream, MediaDecodeError>?
        client.open(path: path, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo) { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return try XCTUnwrap(result).get()
    }

    func openStream(_ client: MediaDecodeClient, input: MediaDecodeInputXPC, size: Int64 = 1, identity: String = UUID().uuidString, audio: Bool = false, hardware: Bool = true, timeout: TimeInterval = 2) throws -> MediaDecodeStream {
        let done = expectation(description: "open input")
        var result: Result<MediaDecodeStream, MediaDecodeError>?
        client.open(input: input, size: size, identity: identity, audio: audio, hardware: hardware) { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return try XCTUnwrap(result).get()
    }

    func expectOpenFailure(_ client: MediaDecodeClient, path: String, audio: Bool = false, expected: MediaDecodeError? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let done = expectation(description: "open failure")
        client.open(path: path, audio: audio) { result in
            if case let .failure(error) = result { if let expected { XCTAssertEqual(error, expected, file: file, line: line) } }
            else { XCTFail("Expected open failure", file: file, line: line) }
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func readStream(_ stream: MediaDecodeStream, timeout: TimeInterval = 2) throws -> Result<MediaDecodeOutput?, MediaDecodeError> {
        let done = expectation(description: "read")
        var result: Result<MediaDecodeOutput?, MediaDecodeError>?
        stream.read { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return try XCTUnwrap(result)
    }

    func seekStream(_ stream: MediaDecodeStream, to time: CMTime, timeout: TimeInterval = 2) -> Bool {
        let done = expectation(description: "seek")
        var accepted = false
        stream.seek(to: time) { accepted = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return accepted
    }

    func waitBriefly(_ seconds: TimeInterval) {
        let done = expectation(description: "wait")
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { done.fulfill() }
        wait(for: [done], timeout: max(1, seconds + 1))
    }
}
