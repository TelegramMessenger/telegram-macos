import XCTest
import ImageIO
import libwebp
import ImageDecodeCore
import MacPixels
import PlatformRasterMac
import PlatformServices
@testable import ImageDecodeXPC
@testable import ImageDecodeServer
@testable import ImageDecodeTransport

extension ImageDecodeLimits {
    static var colorSpace: CGColorSpace { ImageDecodeNative.sRGB }
    static var bitmapInfo: UInt32 { ImageDecodeNative.bitmapInfo }
}

extension ImageDecodeColorSpace {
    var colorSpace: CGColorSpace { MacColorSpaces.native(space)! }
}

extension ImageDecodeNamedColorSpace {
    var colorSpace: CGColorSpace { native }
}

extension ImageDecodeSVGSlot {
    init?(image: CGImage, pattern: Bool) {
        guard let pixels = image.bytes(in: ImageDecodeNative.sRGB, MacRasterLayout(bits: 8, info: ImageDecodeNative.bitmapInfo), limit: image.width * image.height * 4) else { return nil }
        self.init(pixels: pixels, width: image.width, height: image.height, pattern: pattern)
    }
}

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

extension ImageDecodeEngine {
    static func reply(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeReply? { try? decode(data, options: options).get() }

    static func reply(_ data: Data, options: DecodeOptions, session: SourceSession? = nil,
                      retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)? = nil) -> ImageDecodeReply? {
        try? decode(data, options: options, session: session, retainOutput: retainOutput).get()
    }

    static func isBusy(_ data: Data, options: ImageDecodeOptions) -> Bool { failure(decode(data, options: options)) == .resourceLimit }
    static func isBusy(_ data: Data, options: DecodeOptions, session: SourceSession? = nil) -> Bool { failure(decode(data, options: options, session: session)) == .resourceLimit }

    private static func failure(_ output: Output) -> IsolatedFailureCode? {
        if case let .failure(code) = output { return code }
        return nil
    }
}

extension DecodeOptions {
    init?(_ options: ImageDecodeOptions) { self.init(ImageDecodeRequest(Data([0]), options: options)) }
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

class ImageDecodeLiveTestCase: XCTestCase {
    var client: ImageDecodeClient!

    override func setUp() {
        super.setUp()
        let service = ImageDecodeService.headless()
        client = ImageDecodeClient { service }
    }

    override func tearDown() {
        client = nil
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

func withFakeClient(_ service: FakeImageDecodeService = FakeImageDecodeService(), cachesResults: Bool = false, _ body: (ImageDecodeClient, FakeImageDecodeService) throws -> Void) rethrows {
    let transport = service.transport
    try body(ImageDecodeClient(cachesResults: cachesResults) { transport }, service)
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
