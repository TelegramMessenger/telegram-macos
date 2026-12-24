import Foundation
import PlatformServices
import XCTest
@testable import ImageDecodeTransport
@testable import ImageDecodeXPC

final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func withLock<T>(_ body: (inout Value) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(&value) }
    var current: Value { withLock { $0 } }
}

final class LogCollector {
    private let lines = Locked<[String]>([])
    func append(_ line: String) { lines.withLock { $0.append(line) } }
    var messages: [String] { lines.current }
}

final class FakeImageDecodeService {
    typealias Answer = HeadlessIsolatedHelpers.Answer
    typealias Reply = (Answer) -> Void
    private struct State {
        var requests: [ImageDecodeRequest] = []
        var held: [(reply: Reply, answer: Answer)] = []
        var holding = false
        var warmUps = 0
    }
    private let state = Locked(State())
    private let helpers = HeadlessIsolatedHelpers()
    let transport: IsolatedService
    var onDecode: ((Int, ImageDecodeRequest, @escaping Reply) -> Void)?

    init(workers: Int = 8, holding: Bool = false, _ change: (inout IsolatedLimits) -> Void = { _ in }) {
        var limits = IsolatedHelper.imageDecodeLimits
        change(&limits)
        transport = IsolatedTransport(helper: .imageDecode(workers: workers), backend: helpers, limits: limits)
        state.withLock { $0.holding = holding }
        helpers.handle("ImageDecodeService") { [weak self] in self?.receive($0, $1) }
    }

    var callCount: Int { state.current.requests.count }
    var warmUpCount: Int { state.current.warmUps }
    var connectionCount: Int { helpers.launchCount(of: "ImageDecodeService") }
    var requests: [ImageDecodeRequest] { state.current.requests }
    var receivedInputs: [UInt8] { requests.map { $0.source.first ?? 0 } }

    static func onePixelReply(_ request: ImageDecodeRequest, count: Int = 1, type: String? = nil) -> Answer {
        var reply = ImageDecodeReply(width: 1, height: 1)
        reply.count = count
        reply.type = type
        reply.properties = ["input": Int(request.source.first ?? 0)]
        if request.options.expectsPixels {
            reply.pixels = Data([0, 0, 0, 255])
            (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (1, 1, 4)
        }
        return .message(reply.message)
    }

    static var photoSized: FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.onDecode = { _, request, answer in
            let width = request.options.maxPixelSize, height = max(1, width * 3 / 4)
            var reply = ImageDecodeReply(width: width, height: height)
            reply.pixels = Data(count: width * height * 4)
            (reply.pixelWidth, reply.pixelHeight, reply.rowBytes) = (width, height, width * 4)
            answer(.message(reply.message))
        }
        return service
    }

    static func fixed(_ answer: Answer) -> FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.onDecode = { _, _, reply in reply(answer) }
        return service
    }

    func hold(_ reply: @escaping Reply, _ answer: Answer) { state.withLock { $0.held.append((reply, answer)) } }
    var isHolding: Bool { state.current.holding }

    func releaseHeld(stopHolding: Bool = true, with answer: Answer? = nil) {
        let held = state.withLock { state -> [(reply: Reply, answer: Answer)] in
            if stopHolding { state.holding = false }
            defer { state.held = [] }
            return state.held
        }
        for item in held { item.reply(answer ?? item.answer) }
    }

    private func receive(_ request: IsolatedHelperRequest, _ answer: @escaping Reply) {
        guard let decode = ImageDecodeRequest(request.message) else {
            state.withLock { $0.warmUps += 1 }
            return answer(.reply(Data()))
        }
        let (call, isHeld) = state.withLock { state -> (Int, Bool) in
            state.requests.append(decode)
            return (state.requests.count, state.holding)
        }
        if let onDecode { return onDecode(call, decode, answer) }
        if isHeld { hold(answer, Self.onePixelReply(decode)) } else { answer(Self.onePixelReply(decode)) }
    }
}

final class StuckBackend: IsolatedBackend {
    private final class Connection: IsolatedConnection {
        func send(_: Data) {}
        func terminate() {}
    }

    private let closes: Bool
    let launches = Locked(0)

    init(closes: Bool = false) { self.closes = closes }

    func launch(_: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        launches.withLock { $0 += 1 }
        if closes { DispatchQueue.global().async { events(.closed) } }
        return Connection()
    }

    func client(startupTime: TimeInterval = 0.1) -> ImageDecodeClient {
        var limits = IsolatedHelper.imageDecodeLimits
        limits.startupTime = startupTime
        let transport = IsolatedTransport(helper: .imageDecode, backend: self, limits: limits)
        return ImageDecodeClient(cachesResults: false) { transport }
    }
}

extension ImageDecodeClient {
    static func unavailable(onUse: @escaping () -> Void = {}) -> ImageDecodeClient {
        let transport = IsolatedTransport(helper: .imageDecode, backend: HeadlessIsolatedHelpers())
        return ImageDecodeClient {
            onUse()
            return transport
        }
    }
}

extension ImageDecodeResult {
    init?(_ reply: ImageDecodeReply, displayColorSpace: ImageDecodeColorSpace? = nil, preserveSourceColorSpace: Bool = false, preserveSourceBitDepth: Bool = false) {
        var options = ImageDecodeOptions(maxPixelSize: ImageDecodeLimits.maximumSide)
        options.displayColorSpace = displayColorSpace
        options.preserveSourceColorSpace = preserveSourceColorSpace
        options.preserveSourceBitDepth = preserveSourceBitDepth
        self.init(reply, options: options)
    }
}

extension XCTestCase {
    func onBackground<T>(timeout: TimeInterval = 15, _ body: @escaping () -> T) -> T {
        let done = expectation(description: "background"); var value: T?
        DispatchQueue.global().async { value = body(); done.fulfill() }
        wait(for: [done], timeout: timeout)
        return value!
    }

    func withTempFile(extension ext: String = "", data: Data? = nil, _ body: (URL) throws -> Void) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(ext.isEmpty ? UUID().uuidString : UUID().uuidString + "." + ext)
        if let data { try data.write(to: url) }
        defer { try? FileManager.default.removeItem(at: url) }
        try body(url)
    }

    func waitUntil(timeout: TimeInterval = 2, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline, !condition() { RunLoop.current.run(until: Date().addingTimeInterval(0.01)) }
    }
}

func withFakeClient(_ service: FakeImageDecodeService = FakeImageDecodeService(), cachesResults: Bool = false, cacheClock: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, _ body: (ImageDecodeClient, FakeImageDecodeService) throws -> Void) rethrows {
    let transport = service.transport
    try body(ImageDecodeClient(cachesResults: cachesResults, cacheClock: cacheClock, service: { transport }), service)
}

func makePhotoPayload(_ seed: Int, count: Int = 120_000) -> Data {
    var data = Data(repeating: UInt8(truncatingIfNeeded: seed), count: count)
    data[0] = UInt8(truncatingIfNeeded: seed); data[1] = UInt8(truncatingIfNeeded: seed >> 8)
    return data
}
