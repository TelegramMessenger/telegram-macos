import XCTest
import CoreGraphics
import ImageIO
import IOSurface
import libwebp
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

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

final class FakeImageDecodeService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    typealias Reply = (IOSurface?, Data?, NSDictionary?) -> Void
    private struct State {
        var connections: [NSXPCConnection] = []
        var accepted = 0, calls = 0, pings = 0
        var slots: [Int32] = [], inputs: [UInt8] = [], visibility: [Bool] = [], times: [TimeInterval] = []
        var connectionPings: [ObjectIdentifier: Int] = [:]
        var held: [() -> Void] = []
        var holding = false
    }
    private let state = Locked(State())
    var onPing: ((Int, @escaping (Bool) -> Void) -> Void)?
    var onDecode: ((Int, Data, NSDictionary, Int32, @escaping Reply) -> Void)?
    var onDisconnect: (() -> Void)?

    var callCount: Int { state.current.calls }
    var pingCount: Int { state.current.pings }
    var connectionCount: Int { state.current.accepted }
    var visibleStates: [Bool] { state.current.visibility }
    var connectionTimes: [TimeInterval] { state.current.times }
    var usedSlots: [Int32] { state.current.slots }
    var receivedInputs: [UInt8] { state.current.inputs }

    static func onePixelReply(_ data: Data = Data(), options: NSDictionary = [:], count: Int = 1, type: String? = nil) -> (IOSurface?, Data?, NSDictionary) {
        let pixels = (options["probe"] as? NSNumber)?.boolValue == true ? nil : Data([0, 0, 0, 255])
        var metadata: [String: Any] = ["width": 1, "height": 1, "count": count, "orientation": 1, "pixelWidth": 1, "pixelHeight": 1, "rowBytes": 4, "properties": ["input": Int(data.first ?? 0)]]
        if let type { metadata["type"] = type }
        return (nil, pixels, metadata as NSDictionary)
    }

    static var photoSized: FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.onDecode = { _, _, options, _, reply in
            let w = max(1, (options["maximum"] as? NSNumber)?.intValue ?? 1), h = max(1, w * 3 / 4)
            reply(nil, Data(count: w * h * 4), ["width": w, "height": h, "count": 1, "orientation": 1, "pixelWidth": w, "pixelHeight": h, "rowBytes": w * 4, "properties": [:]])
        }
        return service
    }

    static func fixed(surface: IOSurface? = nil, pixels: Data? = nil, metadata: NSDictionary?) -> FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.onDecode = { _, _, _, _, reply in reply(surface, pixels, metadata) }
        return service
    }

    static var holding: FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.state.withLock { $0.holding = true }
        return service
    }

    static var unsandboxed: FakeImageDecodeService {
        let service = FakeImageDecodeService()
        service.onPing = { _, reply in reply(false) }
        service.onDecode = { _, _, _, _, reply in reply(nil, nil, nil) }
        return service
    }

    func hold(_ action: @escaping () -> Void) { state.withLock { $0.held.append(action) } }
    func isHolding() -> Bool { state.current.holding }
    func releaseHeld(stopHolding: Bool = true) {
        let actions = state.withLock { s -> [() -> Void] in
            if stopHolding { s.holding = false }
            let list = s.held; s.held.removeAll(); return list
        }
        actions.forEach { $0() }
    }

    func ping(reply: @escaping (Bool) -> Void) {
        let count = state.withLock { s -> Int in
            s.pings += 1
            guard let connection = NSXPCConnection.current() else { return s.pings }
            let id = ObjectIdentifier(connection)
            let next = (s.connectionPings[id] ?? 0) + 1
            s.connectionPings[id] = next
            return next
        }
        if let onPing { onPing(count, reply) } else { reply(true) }
    }

    func setVisibleConsumer(_ visible: Bool) { state.withLock { $0.visibility.append(visible) } }
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping Reply) {
        let (call, isHeld) = state.withLock { s -> (Int, Bool) in
            s.calls += 1; s.slots.append(slot); s.inputs.append(data.first ?? 0)
            return (s.calls, s.holding)
        }
        if let onDecode { onDecode(call, data, options, slot, reply); return }
        let send = { let r = Self.onePixelReply(data, options: options); reply(r.0, r.1, r.2) }
        if isHeld, state.withLock({ s -> Bool in guard s.holding else { return false }; s.held.append(send); return true }) { return }
        send()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        connection.invalidationHandler = { [weak self] in self?.onDisconnect?() }
        state.withLock { $0.connections.append(connection); $0.accepted += 1; $0.times.append(ProcessInfo.processInfo.systemUptime) }
        connection.resume()
        return true
    }

    func close() {
        let active = state.withLock { s -> [NSXPCConnection] in
            let list = s.connections; s.connections.removeAll(); s.held.removeAll(); return list
        }
        active.forEach { $0.invalidate() }
    }
}

class ImageDecodeLiveTestCase: XCTestCase {
    var listener: NSXPCListener!
    var service: ImageDecodeService!
    var client: ImageDecodeClient!

    override func setUp() {
        super.setUp()
        service = ImageDecodeService(); service.requiresSandbox = false
        listener = NSXPCListener.anonymous(); listener.delegate = service; listener.resume()
        let endpoint = listener.endpoint
        client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
    }

    override func tearDown() {
        client = nil; service.invalidateAll(); listener.invalidate(); listener = nil; service = nil
        super.tearDown()
    }

    func remote(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions(), timeout: TimeInterval = 15) -> ImageDecodeResult? {
        let done = expectation(description: "decoded"); var result: ImageDecodeResult?
        client.decode(data, options: options) { result = $0; done.fulfill() }
        wait(for: [done], timeout: timeout)
        return result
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

func withFakeClient(_ service: FakeImageDecodeService = FakeImageDecodeService(), cachesResults: Bool = false, disableBoard: Bool = true, _ body: (ImageDecodeClient, FakeImageDecodeService, NSXPCListenerEndpoint) throws -> Void) rethrows {
    let listener = NSXPCListener.anonymous(); listener.delegate = service; listener.resume()
    let endpoint = listener.endpoint
    let client = ImageDecodeClient(cachesResults: cachesResults) { NSXPCConnection(listenerEndpoint: endpoint) }
    if disableBoard { client.makeBoard = { nil } }
    defer { service.close(); listener.invalidate() }
    try body(client, service, endpoint)
}

func withFakeClient(_ service: FakeImageDecodeService = FakeImageDecodeService(), cachesResults: Bool = false, disableBoard: Bool = true, _ body: (ImageDecodeClient, FakeImageDecodeService) throws -> Void) rethrows {
    try withFakeClient(service, cachesResults: cachesResults, disableBoard: disableBoard) { client, service, _ in try body(client, service) }
}

func withPoisonBoard(for client: ImageDecodeClient, _ body: (@escaping (Int32?) -> Void) throws -> Void) rethrows {
    let culprit = Locked<Int32?>(nil)
    client.readBoard = { _, slot in culprit.current == slot ? 2 : 0 }
    try body { slot in culprit.withLock { $0 = slot } }
}

func makeBitmap(width: Int = 160, height: Int? = nil, space: CGColorSpace = ImageDecodeLimits.colorSpace, bitsPerComponent: Int = 8, bitmapInfo: UInt32? = nil, red: CGFloat = 0.1, green: CGFloat = 0.4, blue: CGFloat = 0.8, alpha: CGFloat = 1, overlay: Bool = false) throws -> CGImage {
    let h = height ?? width
    let info = bitmapInfo ?? (bitsPerComponent == 8 ? ImageDecodeLimits.bitmapInfo : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
    let ctx = try XCTUnwrap(CGContext(data: nil, width: width, height: h, bitsPerComponent: bitsPerComponent, bytesPerRow: 0, space: space, bitmapInfo: info))
    ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [red, green, blue, alpha])))
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: h))
    if overlay {
        ctx.setFillColor(try XCTUnwrap(CGColor(colorSpace: space, components: [0.8, 0.2, 0.1, 0.5])))
        ctx.fill(CGRect(x: 2, y: 3, width: width / 2, height: h / 2))
    }
    return try XCTUnwrap(ctx.makeImage())
}

func makeEncodedImage(_ type: String = "public.png", width: Int = 160, height: Int? = nil, space: CGColorSpace = ImageDecodeLimits.colorSpace, bitsPerComponent: Int = 8, bitmapInfo: UInt32? = nil, red: CGFloat = 0.1, green: CGFloat = 0.4, blue: CGFloat = 0.8, alpha: CGFloat = 1, overlay: Bool = false, frames: Int = 1, frameProperties: CFDictionary? = nil, destinationProperties: CFDictionary? = nil) throws -> Data {
    let image = try makeBitmap(width: width, height: height, space: space, bitsPerComponent: bitsPerComponent, bitmapInfo: bitmapInfo, red: red, green: green, blue: blue, alpha: alpha, overlay: overlay)
    let data = NSMutableData()
    let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, frames, nil))
    if let destinationProperties { CGImageDestinationSetProperties(dest, destinationProperties) }
    for _ in 0 ..< frames { CGImageDestinationAddImage(dest, image, frameProperties) }
    XCTAssertTrue(CGImageDestinationFinalize(dest))
    return data as Data
}

func makeAnimatedWebP(canvas: Int = 32, frames: Int = 2, animated: Bool = true, durations: [Int]? = nil, frameImages: [CGImage]? = nil) throws -> Data {
    let defaultFrame = try XCTUnwrap(convertToWebP(try makeBitmap(width: 32, height: 32, red: 0.9, green: 0.7, blue: 0.1), 90))
    if !animated { return defaultFrame }
    func little(_ v: Int, bytes: Int) -> Data { Data((0 ..< bytes).map { UInt8((v >> ($0 * 8)) & 255) }) }
    func chunk(_ name: String, _ d: Data) -> Data { Data(name.utf8) + little(d.count, bytes: 4) + d + (d.count % 2 == 0 ? Data() : Data([0])) }
    let encodedFrames = try frameImages.map { try $0.map { try XCTUnwrap(convertToWebP($0, 90)) } } ?? []
    var body = Data("WEBP".utf8) + chunk("VP8X", Data([2, 0, 0, 0]) + little(canvas - 1, bytes: 3) + little(canvas - 1, bytes: 3)) + chunk("ANIM", Data(repeating: 0, count: 6))
    for i in 0 ..< frames {
        let frame = i < encodedFrames.count ? encodedFrames[i] : defaultFrame
        let duration = durations.flatMap { i < $0.count ? $0[i] : nil } ?? (20 + i % 2)
        body += chunk("ANMF", Data(repeating: 0, count: 6) + little(31, bytes: 3) + little(31, bytes: 3) + little(duration, bytes: 3) + Data([2]) + frame.dropFirst(12))
    }
    return Data("RIFF".utf8) + little(body.count, bytes: 4) + body
}

func makeSimplePDF(width: CGFloat = 80, height: CGFloat = 48, pages: Int = 1, color: CGColor? = nil) throws -> Data {
    let data = NSMutableData()
    var box = CGRect(x: 0, y: 0, width: width, height: height)
    let ctx = try XCTUnwrap(CGContext(consumer: try XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
    for _ in 0 ..< pages {
        ctx.beginPDFPage(nil)
        ctx.setFillColor(color ?? CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        ctx.endPDFPage()
    }
    ctx.closePDF()
    return data as Data
}

func makePhotoPayload(_ seed: Int, count: Int = 120_000) -> Data {
    var data = Data(repeating: UInt8(truncatingIfNeeded: seed), count: count)
    data[0] = UInt8(truncatingIfNeeded: seed); data[1] = UInt8(truncatingIfNeeded: seed >> 8)
    return data
}

func pixelRows(_ image: CGImage) throws -> Data {
    let pixels = try XCTUnwrap(image.dataProvider?.data as Data?), rowBytes = image.width * (image.bitsPerPixel / 8)
    var result = Data()
    for row in 0 ..< image.height { result.append(pixels.subdata(in: row * image.bytesPerRow ..< row * image.bytesPerRow + rowBytes)) }
    return result
}

func redComponent(_ image: CGImage?) throws -> UInt8 {
    let image = try XCTUnwrap(image)
    let ctx = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try XCTUnwrap((ctx.makeImage()?.dataProvider?.data as Data?)?.first)
}
