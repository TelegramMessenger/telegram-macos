import XCTest
import ImageIO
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

extension ImageDecodeEngine {
    static func reply(_ data: Data, options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeReply? { try? decode(data, options: options).get() }

    static func reply(_ data: Data, options: DecodeOptions, session: SourceSession? = nil,
                      retainOutput: ((ImageDecodeServiceAdmission.Ticket) -> Void)? = nil) -> ImageDecodeReply? {
        try? decode(data, options: options, session: session, retainOutput: retainOutput).get()
    }

    static func isBusy(_ data: Data, options: ImageDecodeOptions) -> Bool { failure(decode(data, options: options)) == .resourceLimit }
    static func isBusy(_ data: Data, options: DecodeOptions, session: SourceSession? = nil) -> Bool { failure(decode(data, options: options, session: session)) == .resourceLimit }

    private static func failure(_ output: Output) -> IsolatedFailureCode? { if case let .failure(code) = output { return code } else { return nil } }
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

func makeWebP(_ image: CGImage) throws -> Data {
    try XCTUnwrap(PlatformWebP.encode(PlatformImage(image), quality: 90))
}

func makeAnimatedWebP(canvas: Int = 32, frames: Int = 2, animated: Bool = true, durations: [Int]? = nil, frameImages: [CGImage]? = nil) throws -> Data {
    let defaultFrame = try makeWebP(try makeBitmap(width: 32, height: 32, red: 0.9, green: 0.7, blue: 0.1))
    if !animated { return defaultFrame }
    func little(_ v: Int, bytes: Int) -> Data { Data((0 ..< bytes).map { UInt8((v >> ($0 * 8)) & 255) }) }
    func chunk(_ name: String, _ d: Data) -> Data { Data(name.utf8) + little(d.count, bytes: 4) + d + (d.count % 2 == 0 ? Data() : Data([0])) }
    let encodedFrames = try frameImages.map { try $0.map(makeWebP) } ?? []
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
