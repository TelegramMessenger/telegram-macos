import XCTest
import CoreMedia
import CoreVideo
import IOSurface
@testable import MediaDecodeServer
@testable import MediaDecodeXPC
@testable import PlatformServices

let repoRoot: URL = {
    var url = URL(fileURLWithPath: #filePath)
    for _ in 0 ..< 5 { url.deleteLastPathComponent() }
    return url
}()

func fixtureURL(_ relativePath: String) -> URL { repoRoot.appendingPathComponent(relativePath) }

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

func surface(width: Int = 2, height: Int = 2, format: OSType = kCVPixelFormatType_32BGRA) throws -> IOSurface {
    let buffer = try makePixelBuffer(width: width, height: height, format: format)
    return try XCTUnwrap(CVPixelBufferGetIOSurface(buffer).map { $0.takeUnretainedValue() as IOSurface })
}

func infoWords(audio: Bool = false, width: Int64 = 2, height: Int64 = 2, sampleRate: Int64 = 44100, channels: Int64 = 2, duration: Int64 = 1, timescale: Int64 = 1, frameRate: Double = 0) -> [Int64] {
    (audio ? [0, 0, sampleRate, channels] : [width, height, 0, 0]) + [duration, timescale, 0, MediaDecodeWire.word(1)] + Array(repeating: 0, count: 7) + [MediaDecodeWire.word(frameRate)]
}

func frameWords(pts: Int64 = 0, duration: Int64 = 1, timescale: Int64 = 30, frame: Int64 = 1) -> [Int64] { [pts, duration, timescale, frame, 0, 0, 0, 0, 0] }

func audioReply(_ records: [MediaDecodeAudioRecord], ended: Bool = false, need: MediaDecodeNeed? = nil, info: [Int64] = []) throws -> MediaDecodeReply {
    MediaDecodeReply(info.isEmpty ? .audio : .opened, need: need, info: info, values: [Int64(records.count), ended ? 1 : 0], bytes: try XCTUnwrap(MediaDecodeAudioBatch.encode(records, channels: 2)))
}

func packet(_ byte: UInt8 = 1, samples: Int = 441, pts: Int64 = 0) -> MediaDecodeAudioRecord {
    MediaDecodeAudioRecord(data: Data(repeating: byte, count: samples * 4), pts: CMTime(value: pts, timescale: 48000), sampleCount: samples)
}

final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    @discardableResult
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.withLock { body(&value) } }
    var current: Value { withLock { $0 } }
}

final class MediaInput: MediaDecodeInputSource, MediaDecodeInputLifecycle {
    let data: Data
    let isHeld: Bool
    private let state = Locked((reads: [Int64](), held: [() -> Void](), cancels: 0))

    init(_ data: Data = Data([1]), isHeld: Bool = false) { (self.data, self.isHeld) = (data, isHeld) }

    var reads: [Int64] { state.current.reads }
    var cancels: Int { state.current.cancels }

    func read(_ offset: Int64, count: Int32, reply: @escaping (Data?) -> Void) {
        let answer = { reply(self.data.dropFirst(Int(offset)).prefix(Int(count))) }
        state.withLock {
            $0.reads.append(offset)
            if isHeld { $0.held.append(answer) }
        }
        if !isHeld { answer() }
    }

    func releaseReads() { state.withLock { state -> [() -> Void] in defer { state.held = [] }; return state.held }.forEach { $0() } }
    func cancelPendingReads() { state.withLock { $0.cancels += 1 } }
}

final class FakeMediaHelper {
    typealias Answer = HeadlessIsolatedHelpers.Answer
    typealias Reply = (Answer) -> Void
    typealias Script = (_ command: MediaDecodeCommand, _ call: Int, _ reply: @escaping Reply) -> Bool

    private struct State {
        var commands: [MediaDecodeCommand] = []
        var script: Script?
        var last: Reply?
    }

    private let state: Locked<State>
    private let helpers = HeadlessIsolatedHelpers()
    private let name: String
    let transport: IsolatedService

    init(_ helper: IsolatedHelper = .mediaDecode, script: Script? = nil) {
        var limits = helper.limits
        limits.relaunchDelay = 0.001
        limits.maximumRelaunchDelay = 0.001
        name = helper.name
        state = Locked(State(script: script))
        transport = IsolatedTransport(helper: helper, backend: helpers, limits: limits)
        helpers.handle(helper.name) { [weak self] in self?.receive($0, $1) }
    }

    var launches: Int { helpers.launchCount(of: name) }
    var commands: [MediaDecodeCommand] { state.current.commands }
    var closed: [Int64] { commands.compactMap { if case let .close(id) = $0 { return id } else { return nil } } }
    var opened: [Int64] { commands.compactMap { if case let .open(id, _, _, _, _) = $0 { return id } else { return nil } } }
    var released: [Int64] { commands.flatMap { command -> [Int64] in if case let .release(_, frames) = command { return frames } else { return [] } } }
    var sought: [CMTime] { commands.compactMap { if case let .seek(_, value, timescale, _) = $0 { return CMTime(value: value, timescale: timescale) } else { return nil } } }
    func count(_ kind: MediaDecodeCommand.Kind) -> Int { commands.filter { $0.kind == kind }.count }
    func answer(_ script: Script?) { state.withLock { $0.script = script } }
    func crash() { state.current.last?(.crash) }
    func disappear() { helpers.handle(name, nil); crash() }

    func client(poisonFile: URL? = nil, standby: FakeMediaHelper? = nil) -> MediaDecodeClient {
        MediaDecodeClient(poisonFile: poisonFile, standby: standby.map { helper in { helper.transport } }) { self.transport }
    }

    static func message(_ reply: MediaDecodeReply, _ surface: IOSurface? = nil) -> Answer {
        .uncheckedMessage(IsolatedMessage(reply.data, attachments: IsolatedAttachments(surfaces: surface.map { [$0] } ?? [])))
    }

    private func receive(_ request: IsolatedHelperRequest, _ reply: @escaping Reply) {
        guard let kind = MediaDecodeCommand.Kind(request.operation), let command = MediaDecodeCommand(kind, request.payload) else { return reply(.failure(.malformedInput)) }
        let (script, call, isAudio) = state.withLock { state -> (Script?, Int, Bool) in
            state.last = reply
            if command != .warmUp { state.commands.append(command) }
            return (state.script, state.commands.filter { $0.kind == kind }.count, Self.isAudioOpen(command))
        }
        if script?(command, call, reply) == true { return }
        switch kind {
        case .warmUp, .release, .close: reply(Self.message(MediaDecodeReply(.done)))
        case .open: reply(Self.message(MediaDecodeReply(.opened, info: infoWords(audio: isAudio))))
        case .read, .supply: reply(Self.message(MediaDecodeReply(.ended)))
        case .seek: reply(Self.message(MediaDecodeReply(.sought)))
        case .firstFrame, .timing, .metadata: reply(Self.message(MediaDecodeReply(.rejected)))
        }
    }

    private static func isAudioOpen(_ command: MediaDecodeCommand) -> Bool { if case .open(_, _, true, _, _) = command { return true } else { return false } }
}

extension XCTestCase {
    func awaitTrue(_ description: String, timeout: TimeInterval = 3, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date(timeIntervalSinceNow: timeout)
        while !condition(), Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.002)) }
        XCTAssertTrue(condition(), description, file: file, line: line)
    }

    func awaitValue<T>(timeout: TimeInterval = 5, file: StaticString = #filePath, line: UInt = #line, _ body: (@escaping (T) -> Void) -> Void) throws -> T {
        let result = Locked<T?>(nil)
        body { value in result.withLock { $0 = value } }
        awaitTrue("no reply", timeout: timeout, file: file, line: line) { result.current != nil }
        return try XCTUnwrap(result.current, file: file, line: line)
    }

    func openResult(_ client: MediaDecodeClient, _ input: MediaDecodeInputSource = MediaInput(), size: Int64 = 1, identity: String = "media", audio: Bool = false, hardware: Bool = true,
                    ignoreEditList: Bool = false, prefetchVideo: Bool = false) throws -> Result<MediaDecodeStream, MediaDecodeError> {
        try awaitValue { client.open(input: input, size: size, identity: identity, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo, completion: $0) }
    }

    func openStream(_ client: MediaDecodeClient, _ input: MediaDecodeInputSource = MediaInput(), size: Int64 = 1, identity: String = "media", audio: Bool = false, hardware: Bool = true,
                    ignoreEditList: Bool = false, prefetchVideo: Bool = false) throws -> MediaDecodeStream {
        try openResult(client, input, size: size, identity: identity, audio: audio, hardware: hardware, ignoreEditList: ignoreEditList, prefetchVideo: prefetchVideo).get()
    }

    func expectOpenFailure(_ client: MediaDecodeClient, identity: String = "media", audio: Bool = false, _ expected: MediaDecodeError, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case let .failure(error) = try openResult(client, identity: identity, audio: audio) else { return XCTFail("opened", file: file, line: line) }
        XCTAssertEqual(error, expected, file: file, line: line)
    }

    func readStream(_ stream: MediaDecodeStream) throws -> Result<MediaDecodeOutput?, MediaDecodeError> { try awaitValue { stream.read(completion: $0) } }
    func readVideo(_ stream: MediaDecodeStream) throws -> MediaDecodeVideoFrame? { if case let .video(frame)? = try readStream(stream).get() { return frame } else { return nil } }
    func readAudio(_ stream: MediaDecodeStream) throws -> MediaDecodeAudioFrame? { if case let .audio(frame)? = try readStream(stream).get() { return frame } else { return nil } }
    func seekStream(_ stream: MediaDecodeStream, to time: CMTime) throws -> Bool { try awaitValue { stream.seek(to: time, completion: $0) } }

    func expectReadFailure(_ stream: MediaDecodeStream, _ expected: MediaDecodeError, file: StaticString = #filePath, line: UInt = #line) throws {
        guard case let .failure(error) = try readStream(stream) else { return XCTFail("read succeeded", file: file, line: line) }
        XCTAssertEqual(error, expected, file: file, line: line)
    }
}
