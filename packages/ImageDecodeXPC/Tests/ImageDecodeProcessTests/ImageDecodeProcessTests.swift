import Foundation
import ImageDecodeXPC
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import XCTest

final class CountingBackend: IsolatedBackend {
    private let lock = NSLock()
    private let programs: () -> URL
    private var started = 0

    init(programs: @autoclosure @escaping () -> URL) { self.programs = programs }

    var launches: Int { lock.withLock { started } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let connection = try ProcessIsolatedBackend(directory: programs()).launch(helper, events: events)
        lock.withLock { started += 1 }
        return connection
    }
}

class ImageDecodeProcessTestCase: XCTestCase {
    #if os(Windows)
    private static var folder: URL?
    static var programs: URL {
        if let folder { return folder }
        let made = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])
        folder = made
        return made
    }

    override class func tearDown() {
        if let folder { IsolatedHelperFolder.remove(folder) }
        folder = nil
    }
    #else
    static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    static let red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], white: [UInt8] = [255, 255, 255, 255], black: [UInt8] = [0, 0, 0, 255]
    let backend = CountingBackend(programs: ImageDecodeProcessTestCase.programs)
    var patience: TimeInterval { 6 }
    private var earlier: Set<HelperProcesses.ID> = []

    override func setUp() { earlier = Set(running()) }

    func makeClient(_ backend: IsolatedBackend? = nil) -> ImageDecodeClient {
        let service = Platform.headless(isolatedHelpers: backend ?? self.backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }

    func decode(_ client: ImageDecodeClient, _ data: Data, _ options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeOutcome {
        let done = expectation(description: "answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: patience) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

    func pixel(_ raster: PlatformImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let pixels = try XCTUnwrap(raster.pixels).premultipliedRGBA, index = pixels.startIndex + (y * raster.width + x) * 4
        return Array(pixels[index ..< index + 4])
    }

    func running() -> [HelperProcesses.ID] {
        HelperProcesses.running(IsolatedHelper.imageDecode.name).filter { !earlier.contains($0) }
    }
}

final class ImageDecodeProcessTests: ImageDecodeProcessTestCase {
    private func decodeTogether(_ client: ImageDecodeClient, _ pictures: [Data]) -> [ImageDecodeResult?] {
        let done = expectation(description: "answers"), lock = NSLock()
        done.expectedFulfillmentCount = pictures.count
        var results = [ImageDecodeResult?](repeating: nil, count: pictures.count)
        let tasks = pictures.enumerated().map { index, data in
            client.decodeWithRetry(data) { result in
                lock.withLock { results[index] = result }
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 120)
        return withExtendedLifetime(tasks) { results }
    }

    private func assertCorners(_ raster: PlatformImage?, _ message: String, _ expected: [[UInt8]] = [red, green, blue, white], within tolerance: Int = 3, line: UInt = #line) throws {
        let raster = try XCTUnwrap(raster, message, line: line)
        let found = try [(1, 1), (3, 1), (1, 3), (3, 3)].map { try pixel(raster, raster.width * $0 / 4, raster.height * $1 / 4) }
        XCTAssertTrue(zip(found.joined(), expected.joined()).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }, "\(message) \(found)", line: line)
    }

    private func plainPNG(_ side: Int, _ color: [UInt8]) throws -> Data {
        try XCTUnwrap(PlatformPNG.encode(width: side, height: side, premultipliedRGBA: Array(repeatElement(color, count: side * side).joined())))
    }

    func testEvenStripesStayEvenInASmallerPicture() throws {
        let stripes = (0 ..< 300).map { $0 % 2 == 0 ? Self.white : Self.black }.joined()
        let picture = try XCTUnwrap(PlatformPNG.encode(width: 300, height: 300, premultipliedRGBA: Array(repeatElement(stripes, count: 300).joined())))
        let raster = try XCTUnwrap(decode(makeClient(), picture, ImageDecodeOptions(maxPixelSize: 200)).result?.raster)
        XCTAssertEqual([raster.width, raster.height], [200, 200])
        for x in 20 ..< 180 { XCTAssertEqual(Int(try pixel(raster, x, 100)[0]), 128, accuracy: 2) }
    }

    func testPicturesComeThroughTheClient() throws {
        let client = makeClient()
        for (name, data, type) in [("cmyk", PictureSample.cmykJPEG, "public.jpeg"), ("jpeg", PictureSample.jpeg, "public.jpeg"), ("progressive", PictureSample.progressiveJPEG, "public.jpeg"), ("png", PictureSample.png, "public.png"),
                                   ("palette", PictureSample.palettePNG, "public.png"), ("webP", PictureSample.webP, "org.webmproject.webp")] {
            let result = try XCTUnwrap(decode(client, data).result, name)
            XCTAssertEqual([result.raster?.width, result.raster?.height], [64, 32], name)
            XCTAssertEqual(result.originalSize, CGSize(width: 64, height: 32), name)
            XCTAssertEqual(result.typeIdentifier, type)
            XCTAssertEqual(result.frameCount, 1)
            try assertCorners(result.raster, name)
        }
        for (name, data) in [("png", PictureSample.alphaPNG), ("lossless", PictureSample.losslessWebP), ("lossy", PictureSample.alphaWebP)] {
            try assertCorners(decode(client, data).result?.raster, name, [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]], within: 6)
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testPicturesConvertToDisplayP3AndKeepTheDefaultBytes() throws {
        let client = makeClient()
        var p3 = ImageDecodeOptions(maxPixelSize: 64)
        p3.displayColorSpace = .displayP3
        let red = try XCTUnwrap(decode(client, try plainPNG(16, Self.red), p3).result?.raster)
        XCTAssertEqual(red.width, 16)
        XCTAssertEqual(red.height, 16)
        XCTAssertEqual(red.pixels?.colorSpace, PlatformColorSpace.displayP3)
        let p3Red: [UInt8] = [234, 51, 35, 255]
        for y in 0 ..< red.height {
            for x in 0 ..< red.width {
                let found = try pixel(red, x, y)
                XCTAssertTrue(zip(found, p3Red).allSatisfy { abs(Int($0) - Int($1)) <= 3 }, "\(x), \(y): \(found)")
            }
        }

        let plain = try XCTUnwrap(decode(client, PictureSample.png).result?.raster)
        XCTAssertEqual(plain.pixels?.colorSpace, PlatformColorSpace.sRGB)
        let expected = Data((0 ..< 32).flatMap { y in
            (0 ..< 64).flatMap { x -> [UInt8] in
                y < 16 ? (x < 32 ? Self.red : Self.green) : (x < 32 ? Self.blue : Self.white)
            }
        })
        XCTAssertEqual(plain.pixels?.premultipliedRGBA, expected)
        var srgb = ImageDecodeOptions(maxPixelSize: 64)
        srgb.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(iccData: try XCTUnwrap(PlatformColorSpace.sRGB.portableProfile)))
        let tagged = try XCTUnwrap(decode(client, PictureSample.png, srgb).result?.raster)
        XCTAssertEqual(tagged.pixels?.colorSpace, PlatformColorSpace.sRGB)
        XCTAssertEqual(tagged.pixels?.premultipliedRGBA, expected)

        let translucent = try XCTUnwrap(decode(client, PictureSample.alphaPNG, p3).result?.raster)
        XCTAssertEqual(translucent.pixels?.colorSpace, PlatformColorSpace.displayP3)
        try assertCorners(translucent, "alpha in P3", [[117, 26, 18, 128], [59, 126, 38, 128], [0, 0, 123, 128], [128, 128, 128, 128]], within: 6)

        let page = try XCTUnwrap(decode(client, PictureSample.tiffPages).result?.raster)
        let converted = try XCTUnwrap(decode(client, PictureSample.tiffPages, p3).result?.raster)
        XCTAssertEqual(converted.pixels?.colorSpace, PlatformColorSpace.displayP3)
        XCTAssertEqual(converted.pixels?.premultipliedRGBA, page.pixels?.converted(to: .displayP3)?.premultipliedRGBA)
        XCTAssertNotEqual(converted.pixels?.premultipliedRGBA, page.pixels?.premultipliedRGBA)
    }

    func testStickerOutlineUsesTheRequestedDisplayColorSpace() throws {
        let client = makeClient(), outline = Data([10, 138, 199, 50, 213, 50, 199, 10])
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .stickerThumbnail)
        options.foregroundRGBA = [1, 0, 0, 1]
        options.stickerSide = 64
        options.displayColorSpace = .displayP3
        let image = try XCTUnwrap(decode(client, outline, options).result?.raster)
        XCTAssertEqual(image.pixels?.colorSpace, PlatformColorSpace.displayP3)
        let found = try pixel(image, 20, 20), p3Red: [UInt8] = [234, 51, 35, 255]
        XCTAssertTrue(zip(found, p3Red).allSatisfy { abs(Int($0) - Int($1)) <= 3 }, "\(found)")
        XCTAssertEqual(try pixel(image, 55, 20), [0, 0, 0, 0])
    }

    func testAnUnknownColorSpaceProfileIsRefusedByTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        var options = ImageDecodeOptions(maxPixelSize: 64)
        options.displayColorSpace = .displayP3
        var request = ImageDecodeRequest(PictureSample.png, options: options)
        let valid = try XCTUnwrap(request.profile)
        request.profile = Data(valid.enumerated().map { $0.offset == valid.count / 2 ? $0.element ^ 1 : $0.element })
        let refused = expectation(description: "refused"), accepted = expectation(description: "accepted")
        service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
            if case .failure(.rejected(.malformedInput)) = $0 { refused.fulfill() }
        }
        wait(for: [refused], timeout: 30)
        request.profile = nil
        service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
            if case .success = $0 { accepted.fulfill() }
        }
        wait(for: [accepted], timeout: 30)
    }

    func testUnsupportedFormatsWithDisplayP3AreRefusedCleanly() throws {
        let client = makeClient()
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .pluginPNG)
        options.displayColorSpace = .displayP3
        guard case .terminalFailure = decode(client, PictureSample.png, options) else { return XCTFail("plugin with profile") }
        let svg = Data("<svg width=\"8\" height=\"8\"><path d=\"M0 0h8v8z\"/></svg>".utf8)
        options = ImageDecodeOptions(maxPixelSize: 64, format: .svg)
        options.displayColorSpace = .displayP3
        guard case .terminalFailure = decode(client, svg, options) else { return XCTFail("svg with profile") }
        XCTAssertFalse(client.isPayloadPoisoned(svg))
    }

    func testPicturesAreTurnedAndScaledAsAsked() throws {
        let client = makeClient(), (red, green, blue, white) = (Self.red, Self.green, Self.blue, Self.white)
        let turned = [[red, green, blue, white], [green, red, white, blue], [white, blue, green, red], [blue, white, red, green],
                      [red, blue, green, white], [blue, red, white, green], [white, green, blue, red], [green, white, red, blue]]
        var plain = ImageDecodeOptions(transform: false), full = ImageDecodeOptions(thumbnail: false), small = ImageDecodeOptions(maxPixelSize: 17)
        for (index, expected) in turned.enumerated() {
            for isLittleEndian in [false, true] {
                let data = PictureSample.jpeg(orientation: index + 1, isLittleEndian: isLittleEndian), name = "orientation \(index + 1)"
                let result = try XCTUnwrap(decode(client, data).result, name)
                XCTAssertEqual(result.orientation, index + 1)
                XCTAssertEqual(result.originalSize, CGSize(width: 64, height: 32))
                XCTAssertEqual([result.raster?.width, result.raster?.height], index < 4 ? [64, 32] : [32, 64], name)
                try assertCorners(result.raster, name, expected)
                for options in [plain, full] { try assertCorners(decode(client, data, options).result?.raster, name) }
                let thumbnail = decode(client, data, small).result?.raster
                XCTAssertEqual([thumbnail?.width, thumbnail?.height], index < 4 ? [17, 8] : [8, 17], name)
                try assertCorners(thumbnail, name, expected)
            }
        }
        let png = try XCTUnwrap(decode(client, PictureSample.turnedPNG).result)
        XCTAssertEqual(png.orientation, 8)
        try assertCorners(png.raster, "png", turned[7])
        try assertCorners(decode(client, PictureSample.turnedPNG, plain).result?.raster, "png as it is")
        var inverted = PictureSample.turnedWebP
        inverted[try XCTUnwrap(inverted.range(of: Data("EXIF".utf8))).upperBound + 4] ^= 0xff
        for (data, options) in [(PictureSample.turnedWebP, ImageDecodeOptions()), (PictureSample.turnedWebP, plain), (inverted, plain)] {
            let webP = decode(client, data, options).result
            XCTAssertEqual(webP?.orientation, 1)
            try assertCorners(webP?.raster, "WebP is never turned", [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]], within: 6)
        }
        try assertCorners(decode(client, PictureSample.jpeg, plain).result?.raster, "without EXIF")
        let block = PictureSample.jpeg(orientation: 3).dropFirst(2).prefix(36), two = PictureSample.jpeg(orientation: 6).prefix(38) + block + PictureSample.jpeg.dropFirst(2)
        try assertCorners(decode(client, two).result?.raster, "the first of two blocks", turned[5])
        try assertCorners(decode(client, two, plain).result?.raster, "two blocks as they are")
        for index in 6 ..< 38 {
            for value in [0, 1, 0x7f, 0xff] as [UInt8] {
                var damaged = PictureSample.jpeg(orientation: 6)
                damaged[index] = value
                let result = try XCTUnwrap(decode(client, damaged).result)
                try assertCorners(result.raster, "EXIF byte \(index) is \(value)", turned[result.orientation - 1])
                try assertCorners(decode(client, damaged, plain).result?.raster, "EXIF byte \(index) is \(value), as it is")
            }
        }
        plain.probeOnly = true
        full.preserveSourceColorSpace = true
        small.format = .pluginJPEG
        XCTAssertNotNil(decode(client, PictureSample.png, full).result?.raster)
        XCTAssertNotNil(decode(client, PictureSample.jpeg, small).result?.raster)
        let size = try XCTUnwrap(decode(client, PictureSample.jpeg(orientation: 6), plain).result)
        XCTAssertNil(size.raster)
        XCTAssertEqual(size.originalSize, CGSize(width: 64, height: 32))
        XCTAssertEqual(["PixelWidth", "PixelHeight", "Orientation"].map { (size.properties[$0] as? NSNumber)?.intValue }, [64, 32, 6])
        XCTAssertEqual(backend.launches, 1)
    }

    private func bitmap(_ bits: Int, _ rows: [UInt8], width: Int = 3, height: Int = 2, palette: [UInt8] = [], masks: [UInt32] = [], header: Int? = nil) -> Data {
        func word(_ value: Int) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let info = header ?? (masks.count == 4 ? 108 : 40)
        let offset = 14 + info + (info == 40 ? masks.count * 4 : 0) + palette.count
        var data = Data([0x42, 0x4d])
        for field in [offset + rows.count, 0, offset, info, width, height, 1 + (bits << 16), masks.isEmpty ? 0 : 3, 0, 0, 0, palette.count / 4, 0] {
            data.append(contentsOf: word(field))
        }
        for mask in masks { data.append(contentsOf: word(Int(mask))) }
        data.append(Data(count: offset - palette.count - data.count))
        data.append(contentsOf: palette)
        data.append(contentsOf: rows)
        return data
    }

    func testWindowsBitmapsThroughTheClient() throws {
        let client = makeClient()
        let top: [UInt8] = [0, 0, 255, 0, 255, 0, 255, 0, 0, 9, 8, 7]
        let bottom: [UInt8] = [255, 255, 255, 255, 0, 0, 0, 255, 0, 6, 5, 4]
        let palette: [UInt8] = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0]
        let bgrx: [UInt8] = [0, 0, 255, 128, 0, 255, 0, 0, 255, 0, 0, 255, 255, 255, 255, 1, 255, 0, 0, 0, 0, 255, 0, 0]
        let masks: [UInt32] = [0xff0000, 0xff00, 0xff]
        let samples = [
            bitmap(24, bottom + top), bitmap(24, top + bottom, height: -2),
            bitmap(32, bgrx, height: -2), bitmap(32, bgrx, height: -2, masks: masks),
            bitmap(16, [31, 0, 224, 7, 0, 248, 8, 9, 255, 255, 0, 248, 224, 7, 6, 5], height: -2, masks: [31, 0x7e0, 0xf800]),
            bitmap(8, [3, 2, 1, 255, 0, 1, 2, 255], palette: palette),
            bitmap(4, [0x32, 0x1f, 0, 0, 0x01, 0x2f, 0, 0], palette: palette),
            bitmap(16, [255, 255, 31, 0, 224, 7, 0, 0, 0, 248, 224, 7, 31, 0, 0, 0], masks: [0xf800, 0x7e0, 31])
        ]
        for data in samples {
            let probe = try XCTUnwrap(decode(client, data, ImageDecodeOptions(probeOnly: true)).result)
            XCTAssertNil(probe.raster)
            XCTAssertEqual(probe.typeIdentifier, "com.microsoft.bmp")
            XCTAssertEqual(probe.originalSize, CGSize(width: 3, height: 2))
            XCTAssertEqual(probe.frameCount, 1)
            XCTAssertEqual(["PixelWidth", "PixelHeight", "Orientation"].map { (probe.properties[$0] as? NSNumber)?.intValue }, [3, 2, 1])
            var options = ImageDecodeOptions(thumbnail: false)
            options.preserveSourceColorSpace = true
            let image = try XCTUnwrap(decode(client, data, options).result?.raster)
            XCTAssertEqual([image.width, image.height], [3, 2])
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data([Self.red, Self.green, Self.blue, Self.white, Self.blue, Self.green].joined()))
            let small = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 2)).result)
            XCTAssertEqual(small.originalSize, probe.originalSize)
            XCTAssertEqual([small.raster?.width, small.raster?.height], [2, 1])
        }
        let alpha = bitmap(32, bgrx, height: -2, masks: masks + [0xff000000])
        let image = try XCTUnwrap(decode(client, alpha).result?.raster)
        XCTAssertEqual(try pixel(image, 0, 0), [128, 0, 0, 128])
        XCTAssertEqual(try pixel(image, 1, 0), [0, 0, 0, 0])
        let mono = bitmap(1, [0x40, 0, 0, 0, 0xa0, 0, 0, 0], palette: Array(palette.prefix(8)))
        XCTAssertEqual(try pixel(XCTUnwrap(decode(client, mono).result?.raster), 2, 0), Self.green)
        XCTAssertEqual(try pixel(XCTUnwrap(decode(client, PictureSample.bmp).result?.raster), 1, 1), Self.red)
        XCTAssertEqual(backend.launches, 1)
    }

    func testBitmapColorMasks() throws {
        let client = makeClient()
        let rgb: [UInt32] = [255, 0xff00, 0xff0000]
        let red: [UInt8] = [255, 0, 0, 0]
        let cases: [(Data, [UInt8])] = [
            (bitmap(16, [0x10, 0x42, 0, 0], width: 1, height: 1, masks: [0x7c00, 0x3e0, 31]), [132, 132, 132, 255]),
            (bitmap(16, [15, 128, 0, 0], width: 1, height: 1, masks: [15, 240, 0xf00, 0xf000]), [136, 0, 0, 136]),
            (bitmap(32, red, width: 1, height: 1, masks: rgb + [0xff000000], header: 40), Self.red),
            (bitmap(32, red, width: 1, height: 1, masks: rgb + [0xff000000]), [0, 0, 0, 0]),
            (bitmap(32, red, width: 1, height: 1, masks: rgb + [0xff000000], header: 124), [0, 0, 0, 0]),
            (bitmap(32, red, width: 1, height: 1, masks: rgb + [0], header: 124), Self.red),
            (bitmap(32, [2, 0, 0, 128, 253, 255, 255, 127], width: 2, height: 1, masks: [0xfffffffc, 2, 1]), [128, 255, 0, 255, 127, 0, 255, 255])
        ]
        for (file, expected) in cases {
            XCTAssertEqual(Array(try XCTUnwrap(decode(client, file).result?.raster?.pixels?.premultipliedRGBA)), expected)
        }
        let file = bitmap(32, [0, 0, 48, 128], width: 1, height: 1, masks: [0x3ff00000, 0xffc00, 0x3ff, 0xc0000000], header: 124)
        let done = expectation(description: "import")
        DispatchQueue.global().async {
            defer { done.fulfill() }
            guard case let .decoded(image, type)? = isolatedImportFile(data: file, compress: true, client: client) else { return XCTFail("Expected a decoded bitmap") }
            XCTAssertEqual(type, "com.microsoft.bmp")
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data([1, 0, 0, 170]))
        }
        wait(for: [done], timeout: 30)
        XCTAssertEqual(backend.launches, 1)
    }

    func testInvalidBitmapColorMasks() {
        let client = makeClient()
        let masks: [[UInt32]] = [[0, 2, 1], [5, 2, 8], [31, 16, 32], [65536, 2, 1], [1, 2, 4, 4], [1, 2, 4, 40], [1, 2, 4, 65536]]
        let row: [UInt8] = [31, 0, 0, 0]
        let good = bitmap(16, row, width: 1, height: -1, masks: [31, 0x7e0, 0xf800])
        var overlap = good
        overlap[10] = 65
        var truncated = Data(good.prefix(65))
        truncated[2] = 65
        var invalid = masks.map { bitmap(16, row, width: 1, height: -1, masks: $0) }
        invalid += [overlap, truncated, bitmap(24, row, width: 1, height: 1, masks: [1, 2, 4])]
        for file in invalid {
            for options in [ImageDecodeOptions(probeOnly: true), ImageDecodeOptions()] {
                guard case .terminalFailure = decode(client, file, options) else { return XCTFail("Invalid masks accepted") }
            }
            XCTAssertFalse(client.isPayloadPoisoned(file))
        }
        XCTAssertEqual(decode(client, good).result?.raster?.pixels?.premultipliedRGBA, Data(Self.red))
        XCTAssertEqual(backend.launches, 1)
    }

    func testBitmapThumbnailRespectsPixelLimitsAndRowOrder() throws {
        let client = makeClient(), small = ImageDecodeOptions(maxPixelSize: 2)
        let top: [UInt8] = [0, 0, 255, 0, 0, 255, 0, 255, 0, 0, 255, 0]
        let bottom: [UInt8] = [255, 0, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255]
        let square = bitmap(24, bottom + bottom + top + top, width: 4, height: 4)
        let raster = try XCTUnwrap(decode(client, square, small).result?.raster)
        XCTAssertEqual([raster.width, raster.height], [2, 2])
        try assertCorners(raster, "bitmap thumbnail", within: 0)
        let palette = [UInt8](repeating: 0, count: 8)
        let wide = bitmap(1, [UInt8](repeating: 0, count: 8192), width: 65536, height: 1, palette: palette)
        let thin = try XCTUnwrap(decode(client, wide, small).result)
        XCTAssertEqual(thin.originalSize, CGSize(width: 65536, height: 1))
        XCTAssertEqual([thin.raster?.width, thin.raster?.height], [2, 1])
        let large = bitmap(1, [UInt8](repeating: 0, count: 8192 * 257), width: 65536, height: 257, palette: palette)
        guard case .terminalFailure = decode(client, large, small) else { return XCTFail("Exceeded the decoder pixel limit") }
        XCTAssertFalse(client.isPayloadPoisoned(large))
        XCTAssertEqual(backend.launches, 1)
    }

    func testBitmapBoundsAndFormatRestrictions() throws {
        let client = makeClient(), data = PictureSample.bmp
        let probe = ImageDecodeOptions(probeOnly: true)
        var invalid = (1 ..< data.count).map { Data(data.prefix($0)) }
        for (index, value) in [(2, 69), (10, 53), (10, 55), (14, 12), (18, 0), (22, 0), (26, 2), (28, 12), (30, 1), (34, 15), (46, 1)] {
            var broken = data
            broken[index] = UInt8(value)
            invalid.append(broken)
        }
        invalid += [bitmap(24, [], width: 65537), bitmap(24, [], height: Int(Int32.min)), bitmap(24, [], width: -1),
                    bitmap(24, [], width: 65536, height: 65536), bitmap(32, [UInt8](repeating: 0, count: 24), masks: [255, 255, 255])]
        for bytes in invalid {
            for options in [ImageDecodeOptions(), probe] {
                guard case .terminalFailure = decode(client, bytes, options) else { return XCTFail("Accepted invalid bitmap") }
            }
            XCTAssertFalse(client.isPayloadPoisoned(bytes))
        }
        let badIndex = bitmap(8, [0, 0, 0, 0, 0, 0, 2, 0], palette: [UInt8](repeating: 0, count: 8))
        XCTAssertNil(decode(client, badIndex, ImageDecodeOptions(maxPixelSize: 1)).result)
        for format in [ImageDecodeFormat.webP, .pluginPNG, .pluginJPEG] {
            XCTAssertNil(decode(client, data, ImageDecodeOptions(maxPixelSize: 32, format: format)).result)
        }
        XCTAssertNil(decode(client, data, ImageDecodeOptions(frameIndex: 1)).result)
        var gif = ImageDecodeOptions(), webP = ImageDecodeOptions()
        gif.gifSession = true
        webP.webPSession = true
        for options in [gif, webP] { XCTAssertNil(decode(client, data, options).result) }
        XCTAssertNotNil(decode(client, data).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    private func compressedBitmap(_ bits: Int, _ commands: [UInt8], width: Int = 3, height: Int = 2) -> Data {
        let palette: [UInt8] = [0, 0, 255, 0, 0, 255, 0, 0, 255, 0, 0, 0, 255, 255, 255, 0]
        var file = bitmap(bits, commands, width: width, height: height, palette: palette)
        file[30] = bits == 4 ? 2 : 1
        file[34] = UInt8(commands.count)
        return file
    }

    func testCompressedBitmapRowsAndSkippedPixels() throws {
        let client = makeClient()
        let (r, g, b, w) = (Self.red, Self.green, Self.blue, Self.white)
        let samples: [(Data, [[UInt8]])] = [
            (compressedBitmap(8, [3, 3, 0, 0, 0, 3, 0, 1, 2, 0, 0, 1]), [r, g, b, w, w, w]),
            (compressedBitmap(4, [3, 0x32, 0, 0, 0, 3, 1, 0x2f, 0, 1]), [r, g, b, w, b, w]),
            (compressedBitmap(8, [1, 1, 0, 2, 1, 1, 1, 2, 0, 1]), [r, r, b, g, r, r]),
            (compressedBitmap(4, [1, 0x1f, 3, 0x23, 0, 0, 0, 1], width: 4, height: 1), [g, b, w, b]),
            (compressedBitmap(4, [0, 5, 0x01, 0x23, 0x1f, 0, 1, 0x2f, 0, 1], width: 6, height: 1), [r, g, b, w, g, b])
        ]
        for (file, colors) in samples {
            let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: true)).result)
            XCTAssertNil(probe.raster)
            XCTAssertEqual(probe.typeIdentifier, "com.microsoft.bmp")
            XCTAssertEqual(probe.frameCount, 1)
            let image = try XCTUnwrap(decode(client, file, ImageDecodeOptions(thumbnail: false)).result?.raster)
            XCTAssertEqual(image.pixels?.premultipliedRGBA, Data(colors.joined()))
            let small = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 2)).result)
            XCTAssertEqual(small.originalSize, probe.originalSize)
            XCTAssertEqual([small.raster?.width, small.raster?.height], [2, 1])
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testCompressedBitmapBoundsAndRecovery() throws {
        let client = makeClient()
        var bytes = compressedBitmap(8, [3, 3, 0, 1])
        bytes[34] = 2
        var invalid = [bytes, compressedBitmap(8, [4, 1, 0, 1]), compressedBitmap(4, [1, 0xf0, 0, 1]),
                       compressedBitmap(8, [0, 2, 3, 0, 0, 1]), compressedBitmap(4, [0, 2, 0, 2, 0, 1]),
                       compressedBitmap(8, [0, 0, 0, 0, 1, 2, 0, 1])]
        let commands: [UInt8] = [0, 3, 2, 0, 1, 0, 0, 0, 3, 3, 0, 1]
        for end in 1 ..< commands.count { invalid.append(compressedBitmap(8, Array(commands.prefix(end)))) }
        for file in invalid {
            guard case .terminalFailure = decode(client, file) else { return XCTFail("Accepted invalid RLE") }
            XCTAssertFalse(client.isPayloadPoisoned(file))
        }
        XCTAssertNil(decode(client, compressedBitmap(4, [0, 1], height: -2), ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNotNil(decode(client, compressedBitmap(8, commands)).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    func testFormatLockdownPersistsInTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        XCTAssertNotNil(decode(client, PictureSample.bmp).result?.raster)
        for options in [ImageDecodeOptions(), ImageDecodeOptions(probeOnly: true), ImageDecodeOptions(incremental: true)] {
            let request = ImageDecodeRequest(PictureSample.bmp, options: options, restrictsFormats: true)
            let done = expectation(description: "refused")
            service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
                defer { done.fulfill() }
                guard case .failure(.rejected(.unsupportedInput)) = $0 else { return XCTFail("Expected policy rejection") }
            }
            wait(for: [done], timeout: 10)
        }
        XCTAssertNil(decode(client, PictureSample.bmp).result)
        XCTAssertNil(decode(client, PictureSample.photoshop(width: 64, height: 32)).result)
        let svg = Data(#"<svg viewBox="0 0 8 8"><rect width="8" height="8"/></svg>"#.utf8)
        XCTAssertNil(decode(client, svg).result)
        XCTAssertNil(decode(client, svg, ImageDecodeOptions(probeOnly: true)).result)
        let rle = compressedBitmap(8, [3, 1, 0, 1])
        XCTAssertNil(decode(client, rle).result)
        XCTAssertNil(decode(client, rle, ImageDecodeOptions(probeOnly: true)).result)
        let masked = bitmap(16, [31, 0, 0, 0], width: 1, height: 1, masks: [31, 0x7e0, 0xf800])
        XCTAssertNil(decode(client, masked).result)
        XCTAssertNil(decode(client, masked, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNotNil(decode(client, PictureSample.png).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    func testHEICAndAVIFPhotosAreMeasuredByTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        let samples = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("ImageDecodeHEIFTests/Samples")
        let photo = try Data(contentsOf: samples.appendingPathComponent("mp12.heic")), other = try Data(contentsOf: samples.appendingPathComponent("plain.avif"))
        for (data, type, size, orientation) in [(photo, "public.heic", CGSize(width: 4032, height: 3024), 6), (other, "public.avif", CGSize(width: 96, height: 64), 1)] {
            let probe = try XCTUnwrap(decode(client, data, ImageDecodeOptions(probeOnly: true)).result, type)
            XCTAssertEqual(probe.typeIdentifier, type)
            XCTAssertEqual(probe.originalSize, size)
            XCTAssertEqual(probe.orientation, orientation)
            #if canImport(ImageDecodeHEIFTiles)
            let picture = try XCTUnwrap(decode(client, data).result?.raster, type)
            XCTAssertEqual([picture.width, picture.height], orientation > 4 ? [Int(size.height), Int(size.width)] : [Int(size.width), Int(size.height)], type)
            let small = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 96, thumbnail: true)).result?.raster, type)
            XCTAssertEqual([small.width, small.height], orientation > 4 ? [72, 96] : [96, 64], type)
            #else
            guard case .terminalFailure = decode(client, data) else { return XCTFail("\(type) is only measured without FFmpeg") }
            #endif
        }
        for (data, isAllowed) in [(photo, true), (other, false)] {
            let request = ImageDecodeRequest(data, options: ImageDecodeOptions(probeOnly: true), restrictsFormats: true)
            let done = expectation(description: "answered")
            service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
                defer { done.fulfill() }
                if case .success = $0 { XCTAssertTrue(isAllowed) } else { XCTAssertFalse(isAllowed) }
            }
            wait(for: [done], timeout: 10)
        }
        XCTAssertEqual(backend.launches, 1)
    }

    private func icon(_ frames: [(Int, Data)]) -> Data {
        var directory = Data([0, 0, 1, 0, UInt8(frames.count), 0]), payload = Data()
        for (size, frame) in frames {
            let side = UInt8(truncatingIfNeeded: size)
            directory += [side, side, 0, 0, 1, 0, 32, 0]
            for value in [frame.count, 6 + frames.count * 16 + payload.count] {
                directory += (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
            }
            payload += frame
        }
        return directory + payload
    }

    func testIconFramesKeepTheirOwnPixelsAndSizes() throws {
        let client = makeClient()
        let rows: [UInt8] = [0, 255, 0, 128, 255, 0, 0, 255, 0, 0, 255, 255, 255, 255, 255, 0]
        let dib = bitmap(32, rows + [UInt8](repeating: 0, count: 8), width: 2, height: 4).dropFirst(14)
        let data = icon([(2, dib), (256, try plainPNG(256, Self.blue))])
        for (index, side) in [256, 2].enumerated() {
            let probe = try XCTUnwrap(decode(client, data, ImageDecodeOptions(frameIndex: index, probeOnly: true)).result)
            XCTAssertEqual(probe.typeIdentifier, "com.microsoft.ico")
            XCTAssertEqual(probe.frameCount, 2)
            XCTAssertEqual(probe.originalSize, CGSize(width: CGFloat(side), height: CGFloat(side)))
            XCTAssertNil(probe.raster)
        }
        try assertCorners(decode(client, data, ImageDecodeOptions(frameIndex: 1)).result?.raster, "DIB", [Self.red, [0, 0, 0, 0], [0, 128, 0, 128], Self.blue], within: 0)
        let thumb = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 13)).result)
        XCTAssertEqual(thumb.originalSize, CGSize(width: 256, height: 256))
        let raster = try XCTUnwrap(thumb.raster)
        XCTAssertEqual([raster.width, raster.height], [13, 13])
        XCTAssertEqual(try pixel(raster, 12, 12), Self.blue)
        XCTAssertNil(decode(client, data, ImageDecodeOptions(frameIndex: 2)).result)
        let mixed = icon([(32, bitmap(16, [UInt8](repeating: 0, count: 32 * 64 * 2), width: 32, height: 64).dropFirst(14)), (2, dib)])
        let mixedProbe = try XCTUnwrap(decode(client, mixed, ImageDecodeOptions(frameIndex: 0, probeOnly: true)).result)
        XCTAssertEqual(mixedProbe.frameCount, 1)
        XCTAssertEqual(mixedProbe.originalSize, CGSize(width: 2, height: 2))
        try assertCorners(decode(client, mixed, ImageDecodeOptions(frameIndex: 0)).result?.raster, "mixed DIB", [Self.red, [0, 0, 0, 0], [0, 128, 0, 128], Self.blue], within: 0)
        XCTAssertNil(decode(client, mixed, ImageDecodeOptions(frameIndex: 1)).result)
        XCTAssertEqual(backend.launches, 1)
    }

    func testPastingALocalIconFile() throws {
        let client = makeClient(), pasteboard = MemoryPasteboard()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".ico")
        try icon([(16, plainPNG(16, Self.green))]).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertTrue(pasteboard.writeFileURLs([url]))
        XCTAssertTrue(isolatedImagePasteboardHasImage(pasteboard))
        let done = expectation(description: "pasted icon")
        var pasted: PlatformImage?
        isolatedRaster(pasteboard: pasteboard, client: client) { pasted = $0; done.fulfill() }
        withExtendedLifetime(client) { wait(for: [done], timeout: 30) }
        let image = try XCTUnwrap(pasted)
        XCTAssertEqual([image.width, image.height], [16, 16])
        XCTAssertEqual(try pixel(image, 0, 0), Self.green)
        XCTAssertEqual(backend.launches, 1)
    }

    func testIconBoundsAndFormatRestrictions() throws {
        let client = makeClient(), png = try plainPNG(16, Self.blue), data = icon([(16, png)])
        var broken = [Data(data.prefix(5)), Data(data.dropLast()), icon([(32, png)])]
        for (index, value) in [(4, 0), (5, 255), (17, 255), (18, 6), (21, 255)] {
            var bytes = data
            bytes[index] = UInt8(value)
            broken.append(bytes)
        }
        for bytes in broken {
            XCTAssertNil(decode(client, bytes).result)
            XCTAssertFalse(client.isPayloadPoisoned(bytes))
        }
        for format in [ImageDecodeFormat.webP, .pluginPNG, .pluginJPEG] {
            XCTAssertNil(decode(client, data, ImageDecodeOptions(maxPixelSize: 16, format: format)).result)
        }
        XCTAssertNotNil(decode(client, data).result?.raster)
        XCTAssertEqual(backend.launches, 1)
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        for restrict in [true, false] {
            let request = ImageDecodeRequest(data, options: ImageDecodeOptions(), restrictsFormats: restrict)
            let done = expectation(description: "restricted helper refuses ICO")
            service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
                defer { done.fulfill() }
                guard case .failure(.rejected(.unsupportedInput)) = $0 else { return XCTFail("Expected a restricted format refusal") }
            }
            wait(for: [done], timeout: 30)
        }
    }

    func testTwelveBitTIFFThroughTheClient() throws {
        let client = makeClient(), file = PictureSample.twelveBitTIFF
        let full = try XCTUnwrap(decode(client, file, ImageDecodeOptions(thumbnail: false)).result?.raster)
        XCTAssertEqual([full.width, full.height], [5, 2])
        XCTAssertEqual(try pixel(full, 1, 0), [64, 191, 32, 255])
        XCTAssertEqual(try pixel(full, 0, 1), [255, 0, 127, 255])
        XCTAssertNil(decode(client, file.prefix(12)).result)
        let small = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 3)).result?.raster)
        XCTAssertEqual([small.width, small.height], [3, 1])
        XCTAssertEqual(try pixel(small, 0, 0), [127, 127, 63, 255])
        XCTAssertEqual(backend.launches, 1)
    }

    func testBigTIFFPagesThroughTheClient() throws {
        let client = makeClient()
        let file = try XCTUnwrap(Data(base64Encoded: "TU0AKwAIAAAAAAAAAAAAEAAAAAAAAAANAQAABAAAAAAAAAABAAAAEAAAAAABAQAEAAAAAAAAAAEAAAAIAAAAAAECAAMAAAAAAAAAAwAIAAgACAAAAQMAAwAAAAAAAAABgLIAAAAAAAABBgADAAAAAAAAAAEAAgAAAAAAAAERABAAAAAAAAAABAAAAAAAAAEkARUAAwAAAAAAAAABAAMAAAAAAAABFgAEAAAAAAAAAAEAAAACAAAAAAEXAAMAAAAAAAAABAAVABUAFAAUARoABQAAAAAAAAABAAAAAQAAAAEBGwAFAAAAAAAAAAEAAAABAAAAAQEcAAMAAAAAAAAAAQABAAAAAAAAASgAAwAAAAAAAAABAAEAAAAAAAAAAAAAAAABogAAAAAAAAFQAAAAAAAAAWUAAAAAAAABegAAAAAAAAGOAAAAAAAAAAAAAAAAeJz7z8DwHxvCLvoflzBO9QAamh/heJz7z8DwHxvCLvoflzBO9QAamh/heJxjYPjPgA3hAlgV41EPAIZmP8F4nGNg+M+ADeECWBXjUQ8AhmY/wQAAAAAAAAAPAQAABAAAAAAAAAABAAAAEAAAAAABAQAEAAAAAAAAAAEAAAAIAAAAAAECAAMAAAAAAAAAAwAIAAgACAAAAQMAAwAAAAAAAAABgLIAAAAAAAABBgADAAAAAAAAAAEAAgAAAAAAAAESAAMAAAAAAAAAAQAGAAAAAAAAARUAAwAAAAAAAAABAAMAAAAAAAABGgAFAAAAAAAAAAEAAAABAAAAAQEbAAUAAAAAAAAAAQAAAAEAAAABARwAAwAAAAAAAAABAAEAAAAAAAABKAADAAAAAAAAAAEAAQAAAAAAAAFCAAQAAAAAAAAAAQAAABAAAAAAAUMABAAAAAAAAAABAAAAEAAAAAABRAAQAAAAAAAAAAEAAAAAAAAC4AFFABAAAAAAAAAAAQAAAAAAAAAgAAAAAAAAAAAAAHic+8/A8B8bwi76H5fwgKnHJYELDD71o2AgAQDlPb9B"))
        let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertEqual(probe.typeIdentifier, "public.tiff")
        XCTAssertNil(probe.raster)
        XCTAssertEqual([probe.frameCount, Int(probe.originalSize.width), Int(probe.originalSize.height)], [2, 16, 8])
        try assertCorners(decode(client, file).result?.raster, "strips", within: 0)
        XCTAssertNil(decode(client, file, ImageDecodeOptions(frameIndex: 2)).result)
        XCTAssertNil(decode(client, file, ImageDecodeOptions(format: .pluginPNG)).result)
        var broken = file
        broken[8] = 255
        XCTAssertNil(decode(client, broken).result)
        XCTAssertFalse(client.isPayloadPoisoned(broken))
        let second = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 8, frameIndex: 1)).result)
        XCTAssertEqual([second.raster?.width, second.raster?.height, second.orientation], [4, 8, 6])
        try assertCorners(second.raster, "tile", [Self.blue, Self.red, Self.white, Self.green], within: 0)
        XCTAssertEqual(backend.launches, 1)
    }

    func testEveryPageOfATIFFComesThroughTheClient() throws {
        let client = makeClient(), half: [[UInt8]] = [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]]
        let plain = [Self.red, Self.green, Self.blue, Self.white], packed: [[UInt8]] = [[250, 2, 0, 255], [3, 254, 1, 255], [1, 0, 254, 255], [255, 255, 255, 255]]
        for (page, (name, expected)) in [("LZW", plain), ("JPEG in YCbCr", packed), ("JPEG in RGB", plain), ("Deflate with alpha", half)].enumerated() {
            let result = try XCTUnwrap(decode(client, PictureSample.tiffPages, ImageDecodeOptions(frameIndex: page)).result, name)
            XCTAssertEqual([result.raster?.width, result.raster?.height, result.frameCount], [64, 32, 4], name)
            XCTAssertEqual(result.typeIdentifier, "public.tiff")
            try assertCorners(result.raster, name, expected, within: 1)
        }
        let turned = try XCTUnwrap(PictureSample.tiffPages.range(of: Data([0x12, 1, 3, 0, 1, 0, 0, 0, 1])))
        var data = PictureSample.tiffPages
        data[turned.upperBound - 1] = 6
        try assertCorners(decode(client, data).result?.raster, "turned", [Self.blue, Self.red, Self.white, Self.green])
        for options in [ImageDecodeOptions(transform: false), ImageDecodeOptions(thumbnail: false)] { try assertCorners(decode(client, data, options).result?.raster, "as it is") }
        let small = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 17)).result?.raster)
        XCTAssertEqual([small.width, small.height], [8, 17])
        let probe = try XCTUnwrap(decode(client, data, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNil(probe.raster)
        XCTAssertEqual([probe.orientation, probe.frameCount, Int(probe.originalSize.width), Int(probe.originalSize.height)], [6, 4, 64, 32])
        for index in stride(from: 1, to: data.count, by: 11) {
            var damaged = PictureSample.tiffPages
            damaged[index] ^= 0xff
            for data in [damaged, PictureSample.tiffPages.prefix(index)] {
                for page in 0 ..< 4 { _ = decode(client, Data(data), ImageDecodeOptions(frameIndex: page)) }
                XCTAssertFalse(client.isPayloadPoisoned(Data(data)))
            }
        }
        try assertCorners(decode(client, PictureSample.tiffPages).result?.raster, "after the damaged files")
        XCTAssertEqual(backend.launches, 1)
    }

    func testFloatUInt32AndYCbCrTIFFsComeThroughTheClient() throws {
        let client = makeClient()
        let float32 = PictureSample.floatTIFF(width: 64, height: 32, bits: 32)
        let float16 = PictureSample.floatTIFF(width: 64, height: 32, bits: 16)
        let uint32 = PictureSample.uint32TIFF(width: 64, height: 32)
        let ycbcr = PictureSample.ycbcrTIFF(width: 64, height: 32)
        for (name, file, tolerance) in [("Float32 Pred3", float32, 0), ("Float16 Pred3", float16, 0), ("UInt32 Pred2", uint32, 0), ("YCbCr 2x2", ycbcr, 1)] {
            let result = try XCTUnwrap(decode(client, file).result, name)
            XCTAssertEqual([result.raster?.width, result.raster?.height, result.orientation], [64, 32, 1], name)
            XCTAssertEqual(result.typeIdentifier, "public.tiff", name)
            try assertCorners(result.raster, name, within: tolerance)
            let small = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 16)).result?.raster, name)
            XCTAssertEqual([small.width, small.height], [16, 8], name)
            try assertCorners(small, "\(name) thumbnail", within: tolerance)
            let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: true)).result, name)
            XCTAssertNil(probe.raster)
            XCTAssertEqual([Int(probe.originalSize.width), Int(probe.originalSize.height)], [64, 32], name)
        }
        let turned = PictureSample.floatTIFF(width: 64, height: 32, bits: 32, orientation: 6)
        let turnedResult = try XCTUnwrap(decode(client, turned, ImageDecodeOptions(maxPixelSize: 16)).result)
        XCTAssertEqual([turnedResult.raster?.width, turnedResult.raster?.height, turnedResult.orientation], [8, 16, 6])
        try assertCorners(turnedResult.raster, "Float32 turned", [Self.blue, Self.red, Self.white, Self.green], within: 0)
        for file in [float32, uint32, ycbcr] {
            for index in stride(from: 0, to: min(file.count, 160), by: 5) {
                var damaged = file
                damaged[index] ^= 0xff
                for payload in [damaged, file.prefix(index)] {
                    _ = decode(client, Data(payload))
                    XCTAssertFalse(client.isPayloadPoisoned(Data(payload)))
                }
            }
        }
        try assertCorners(decode(client, float32).result?.raster, "after damaged")
        XCTAssertEqual(backend.launches, 1)
    }

    func testPredictedPhotoshopZIPThroughTheClient() throws {
        let client = makeClient()
        let file = try XCTUnwrap(Data(base64Encoded: "OEJQUwABAAAAAAAAAAMAAAAIAAAAEAAIAAMAAAAAAAAAAAAAAAAAA3ic+88AAYxQ+j+JfAY08aHKJxdQai8AtzAT8Q=="))
        let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNil(probe.raster)
        XCTAssertEqual(probe.typeIdentifier, "com.adobe.photoshop-image")
        XCTAssertEqual([Int(probe.originalSize.width), Int(probe.originalSize.height)], [16, 8])
        let damaged = Data(file.dropLast())
        XCTAssertNil(decode(client, damaged).result)
        XCTAssertFalse(client.isPayloadPoisoned(damaged))
        let small = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 8)).result?.raster)
        XCTAssertEqual([small.width, small.height], [8, 4])
        try assertCorners(small, "ZIP with prediction", within: 0)
        XCTAssertEqual(backend.launches, 1)
    }

    func testAPhotoshopFileComesThroughTheClient() throws {
        let client = makeClient(), type = "com.adobe.photoshop-image", file = PictureSample.photoshop(width: 64, height: 32)
        let result = try XCTUnwrap(decode(client, file).result)
        XCTAssertEqual([result.raster?.width, result.raster?.height, result.orientation], [64, 32, 1])
        XCTAssertEqual(result.typeIdentifier, type)
        try assertCorners(result.raster, "Photoshop", within: 0)
        try assertCorners(decode(client, PictureSample.photoshop(width: 64, height: 32, isTransparent: true)).result?.raster, "with alpha",
                          [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]], within: 0)
        let turned = PictureSample.photoshop(width: 64, height: 32, orientation: 6), small = try XCTUnwrap(decode(client, turned, ImageDecodeOptions(maxPixelSize: 16)).result)
        XCTAssertEqual([small.raster?.width, small.raster?.height, small.orientation], [8, 16, 6])
        try assertCorners(small.raster, "turned", [Self.blue, Self.red, Self.white, Self.green], within: 0)
        let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNil(probe.raster)
        XCTAssertEqual([probe.typeIdentifier == type ? 1 : 0, Int(probe.originalSize.width), Int(probe.originalSize.height)], [1, 64, 32])
        let done = expectation(description: "import")
        var imported: ImageImportFile?
        DispatchQueue.global().async {
            imported = isolatedImportFile(data: file, compress: true, client: client)
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        guard case let .decoded(image, name)? = imported else { return XCTFail("not imported") }
        XCTAssertEqual([image.width, image.height], [64, 32])
        XCTAssertEqual(name, type)
        for options in [ImageDecodeOptions(format: .pluginPNG), ImageDecodeOptions(frameIndex: 1)] { XCTAssertNil(decode(client, file, options).result) }
        for index in stride(from: 0, to: 140, by: 3) {
            var damaged = file
            damaged[index] ^= 0xff
            for data in [damaged, file.prefix(index)] {
                _ = decode(client, Data(data))
                XCTAssertFalse(client.isPayloadPoisoned(Data(data)))
            }
        }
        try assertCorners(decode(client, PictureSample.photoshop(width: 8000, height: 8000), ImageDecodeOptions(maxPixelSize: 100)).result?.raster, "a large file", within: 0)
        XCTAssertEqual(backend.launches, 1)
    }

    func testAFaxWithUnequalResolutionGetsItsShape() throws {
        let client = makeClient()
        for (orientation, options, size) in [(1, ImageDecodeOptions(), [192, 200]), (6, ImageDecodeOptions(), [200, 192]), (1, ImageDecodeOptions(maxPixelSize: 50), [48, 50]),
                                             (1, ImageDecodeOptions(transform: false), [200, 100]), (1, ImageDecodeOptions(thumbnail: false), [200, 100])] {
            let result = try XCTUnwrap(decode(client, PictureSample.faxTIFF(orientation: orientation), options).result)
            XCTAssertEqual([result.raster?.width, result.raster?.height], size)
            XCTAssertEqual([Int(result.originalSize.width), Int(result.originalSize.height)], [200, 100])
        }
    }

    func testALargeTIFFIsScaledStripByStrip() throws {
        let client = makeClient(), side = 8000
        let raster = try XCTUnwrap(decode(client, PictureSample.packedTIFF(side: side), ImageDecodeOptions(maxPixelSize: 100)).result?.raster)
        for compression in [3, 4] {
            let fax = try XCTUnwrap(decode(client, PictureSample.faxWithoutProgress(compression: compression)).result?.raster)
            XCTAssertEqual([fax.width, fax.height], [8, 2])
        }
        let peak = try XCTUnwrap(HelperProcesses.peakMemory(try XCTUnwrap(running().first)))
        XCTAssertEqual([raster.width, raster.height], [100, 100])
        XCTAssertEqual(try pixel(raster, 50, 50), [90, 90, 90, 255])
        XCTAssertLessThan(peak, 128 << 20)
    }

    func testStickerOutlinesAreDrawn() throws {
        let client = makeClient(), outline = Data([10, 138, 199, 50, 213, 50, 199, 10])
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .stickerThumbnail)
        options.foregroundRGBA = [1, 0, 0, 1]
        options.stickerSide = 64
        let image = try XCTUnwrap(decode(client, outline, options).result?.raster)
        XCTAssertEqual([image.width, image.height], [64, 64])
        XCTAssertEqual(try pixel(image, 20, 20), Self.red)
        XCTAssertEqual(try pixel(image, 55, 20), [0, 0, 0, 0])
        options.stickerSide = 128
        XCTAssertEqual(try pixel(XCTUnwrap(decode(client, outline, options).result?.raster), 40, 20), [0, 0, 0, 0])
        XCTAssertNil(decode(client, Data(count: 16385), options).result)
        options.size = CGSize(width: 8, height: 8)
        for (scale, side) in [(4.0, 32), (5, nil)] {
            options.scale = scale
            XCTAssertEqual(decode(client, outline, options).result?.raster?.width, side)
        }
    }

    func testAutomaticSVGImportPreservesColorAndScalesBeforeDrawing() throws {
        let client = makeClient()
        let source = Data(("\u{feff}" + #"""
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
        <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 32">
          <rect width="32" height="16" fill="red"/>
          <rect x="32" width="32" height="16" fill="lime"/>
          <rect y="16" width="32" height="16" fill="blue" opacity=".5"/>
        </svg>
        """#).utf8)
        let probe = try XCTUnwrap(decode(client, source, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertEqual(probe.typeIdentifier, "public.svg-image")
        XCTAssertEqual(probe.originalSize, CGSize(width: 64, height: 32))
        XCTAssertEqual([probe.frameCount, probe.orientation], [1, 1])
        XCTAssertNil(probe.raster)
        let colors = [Self.red, Self.green, [0, 0, 128, 128], [0, 0, 0, 0]]
        let thumbnail = try XCTUnwrap(decode(client, source, ImageDecodeOptions(maxPixelSize: 16)).result)
        XCTAssertEqual(thumbnail.originalSize, probe.originalSize)
        XCTAssertEqual([thumbnail.raster?.width, thumbnail.raster?.height], [16, 8])
        try assertCorners(thumbnail.raster, "thumbnail", colors, within: 1)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        try source.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        let pasteboard = MemoryPasteboard(), pasted = expectation(description: "paste SVG file")
        XCTAssertTrue(pasteboard.writeFileURLs([url]))
        XCTAssertTrue(isolatedImagePasteboardHasImage(pasteboard))
        var raster: PlatformImage?
        isolatedRaster(pasteboard: pasteboard, client: client) { raster = $0; pasted.fulfill() }
        wait(for: [pasted], timeout: 30)
        let full = try XCTUnwrap(raster)
        XCTAssertEqual([full.width, full.height], [64, 32])
        XCTAssertEqual(full.pixels?.colorSpace, .sRGB)
        try assertCorners(full, "paste", colors, within: 1)
        let imported = expectation(description: "open SVG in editor")
        DispatchQueue.global().async {
            defer { imported.fulfill() }
            let editor = isolatedEditorRaster(contentsOf: url, client: client)
            XCTAssertEqual(editor?.pixels?.premultipliedRGBA, full.pixels?.premultipliedRGBA)
            guard case let .decoded(image, type)? = isolatedImportFile(data: source, compress: true, client: client) else { return XCTFail("missing SVG import") }
            XCTAssertEqual(type, "public.svg-image")
            XCTAssertEqual(image.pixels?.premultipliedRGBA, full.pixels?.premultipliedRGBA)
        }
        wait(for: [imported], timeout: 30)
        var display = ImageDecodeOptions()
        display.displayColorSpace = .displayP3
        let converted = try XCTUnwrap(decode(client, source, display).result?.raster?.pixels)
        XCTAssertEqual(converted.premultipliedRGBA, full.pixels?.converted(to: .displayP3)?.premultipliedRGBA)
        let large = Data(#"  <svg width="12000" height="6000"><rect width="100%" height="100%" fill="red"/></svg>"#.utf8)
        let small = try XCTUnwrap(decode(client, large, ImageDecodeOptions(maxPixelSize: 30)).result)
        XCTAssertEqual(small.originalSize, CGSize(width: 12000, height: 6000))
        XCTAssertEqual([small.raster?.width, small.raster?.height], [30, 15])
        try assertCorners(small.raster, "large vector", Array(repeating: Self.red, count: 4))
        XCTAssertEqual(backend.launches, 1)
    }

    func testAutomaticSVGUsesTheSystemFontForDiagramLabels() throws {
        let fonts = ["/usr/share/fonts/liberation/LiberationSans-Regular.ttf", "/usr/share/fonts/truetype/liberation2/LiberationSans-Regular.ttf",
                     "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf", "C:\\Windows\\Fonts\\arial.ttf"]
        try XCTSkipUnless(fonts.contains(where: FileManager.default.fileExists))
        let source = Data(#"<s:svg xmlns:s="http://www.w3.org/2000/svg" width="40" height="20"><s:text x="20" y="18" font-size="12" text-anchor="middle" fill="red">&#x2588;</s:text></s:svg>"#.utf8)
        let image = try XCTUnwrap(decode(makeClient(), source).result?.raster)
        XCTAssertEqual(try pixel(image, 20, 15), Self.red)
        XCTAssertEqual(try pixel(image, 5, 15), [0, 0, 0, 0])
    }

    func testAutomaticSVGRejectsInvalidInputAndOtherFormats() throws {
        let client = makeClient(), svg = Data(#"<svg width="8" height="8"><path d="M0 0h8v8z"/></svg>"#.utf8)
        let invalid: [Data] = [
            Data("<html><svg/></html>".utf8), Data(#"<notsvg width="8" height="8"/>"#.utf8), Data("<svg><g></svg>".utf8),
            Data("<!DOCTYPE svg [<!ENTITY color 'blue'>]>".utf8) + svg, Data(#"<?xml version="1.0" encoding="UTF-7"?>"#.utf8) + svg,
            Data("<!ENTITY color 'blue'>".utf8) + svg, svg + Data([0]), Data([60, 0xff, 62]),
            Data(#"<svg width="10001" height="10000"/>"#.utf8), Data(#"<svg width="1e30" height="1"/>"#.utf8),
            Data(#"<svg width="1" height="65537"/>"#.utf8), svg + Data(repeating: 32, count: 4 << 20)
        ]
        for file in invalid {
            XCTAssertNil(decode(client, file, ImageDecodeOptions(probeOnly: true)).result)
            XCTAssertNil(decode(client, file).result)
            XCTAssertFalse(client.isPayloadPoisoned(file))
        }
        var gif = ImageDecodeOptions(), webP = ImageDecodeOptions()
        gif.gifSession = true
        webP.webPSession = true
        for options in [gif, webP, ImageDecodeOptions(frameIndex: 1), ImageDecodeOptions(format: .webP),
                        ImageDecodeOptions(maxPixelSize: 64, format: .pluginJPEG), ImageDecodeOptions(maxPixelSize: 64, format: .pluginPNG)] {
            XCTAssertNil(decode(client, svg, options).result)
        }
        XCTAssertNotNil(decode(client, svg).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    func testNanoSVGIsUprightAndUsesTheRequestedCanvas() throws {
        let client = makeClient()
        let source = Data(#"<svg width="8" height="8"><path d="M0 0h8v2H0z"/></svg>"#.utf8)
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA7MpLktXKM9MKcmwVbJQUshIzUzPKAEx7WwKEksyFFJslXwNFAwyLMqMPAyqlPTtbPSBOuwAHvlIFDcAAAA="))
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svgNano)
        options.size = CGSize(width: 8, height: 8)
        options.scale = 2
        for data in [source, compressed] {
            let original = try XCTUnwrap(decode(client, data).result?.raster)
            XCTAssertEqual([original.width, original.height], [8, 8])
            XCTAssertEqual(try pixel(original, 2, 0), [0, 0, 0, 255])
            let result = try XCTUnwrap(decode(client, data, options).result)
            let raster = try XCTUnwrap(result.raster)
            XCTAssertEqual(result.typeIdentifier, "public.svg-image")
            XCTAssertEqual(result.originalSize, CGSize(width: 16, height: 16))
            XCTAssertEqual(result.frameCount, 1)
            XCTAssertEqual(result.orientation, 1)
            XCTAssertEqual([raster.width, raster.height], [16, 16])
            XCTAssertEqual(try pixel(raster, 4, 1), [0, 0, 0, 255])
            XCTAssertEqual(try pixel(raster, 4, 14), [0, 0, 0, 0])
        }
        let plain = try XCTUnwrap(decode(client, source, options).result?.raster?.pixels)
        for space in [PlatformColorSpace.sRGB, .displayP3] {
            var profiled = options
            profiled.displayColorSpace = try XCTUnwrap(ImageDecodeColorSpace(iccData: try XCTUnwrap(space.portableProfile)))
            let pixels = try XCTUnwrap(decode(client, source, profiled).result?.raster?.pixels)
            XCTAssertEqual(pixels.colorSpace, space)
            XCTAssertEqual(pixels.premultipliedRGBA, try XCTUnwrap(plain.converted(to: space)).premultipliedRGBA)
        }
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let wallpaper = try Data(contentsOf: root.appendingPathComponent("Resources/data/builtin-wallpaper-svg"))
        options = ImageDecodeOptions(format: .svgNano)
        options.size = CGSize(width: 80, height: 128)
        let first = try XCTUnwrap(decode(client, wallpaper, options).result?.raster)
        let second = try XCTUnwrap(decode(client, wallpaper, options).result?.raster)
        XCTAssertEqual([first.width, first.height], [80, 128])
        let firstPixels = try XCTUnwrap(first.pixels).premultipliedRGBA
        XCTAssertTrue(firstPixels.enumerated().contains { $0.offset % 4 == 3 && $0.element != 0 })
        XCTAssertEqual(firstPixels, try XCTUnwrap(second.pixels).premultipliedRGBA)
        XCTAssertEqual(backend.launches, 1)
    }

    func testNanoSVGRejectsUntrustedTextAndUnsupportedOptionsWithoutLosingTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        let svg = Data(#"<svg width="8" height="8"><path d="M0 0h8v2H0z"/></svg>"#.utf8)
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svgNano)
        options.size = CGSize(width: 8, height: 8)
        let hostileGzip = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA7NRdPF3DokMcFUoLktXiLZRdPUL8QyJVKhQUCpKTVGyi7WzAUmUZ6aUZNgqWSgpZKRmpmeUgJh2NgWJJRkKKbZKvgYKBhkWZUYeBlVK+nY2+kAddgBwfkRzWQAAAA=="))
        var gzipLargerThanInflateLimit = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA+zLsQ3CMBBA0VVOXiAWVQrHdRqGQArKpUPCSiSmB/Z4r/rNb+9zj+vYRi5lLpHPY8/xz95ej5GxLeVeo+Z83tb6KVNv0+/oAQ=="))
        gzipLargerThanInflateLimit += Data(count: 4082)
        gzipLargerThanInflateLimit += try XCTUnwrap(Data(base64Encoded: "8G0PDkgAAAAABP1/3Y9QAQ=="))
        gzipLargerThanInflateLimit += Data(count: 4044)
        gzipLargerThanInflateLimit += try XCTUnwrap(Data(base64Encoded: "mAhYjkZdAQCAAA=="))
        let files: [Data] = [
            PictureSample.png, Data("<svg><rect></svg>".utf8), Data([60, 0xff, 62]),
            Data("<!DOCTYPE svg>".utf8) + svg, Data("<!ENTITY paint 'red'>".utf8) + svg,
            Data(#"<?xml version="1.0" encoding="UTF-7"?>"#.utf8) + svg,
            svg + Data([0]), Data([0x1f, 0x8b, 0, 0]), hostileGzip, gzipLargerThanInflateLimit, svg + Data(count: 16 * 1024 * 1024),
        ]
        for data in files {
            guard case .terminalFailure = decode(client, data, options) else { return XCTFail("accepted invalid SVG") }
            XCTAssertFalse(client.isPayloadPoisoned(data))
        }
        var slotted = options, oversize = options, framed = options
        slotted.svgSlots = [try XCTUnwrap(ImageDecodeSVGSlot(pixels: Data([0, 0, 0, 255]), width: 1, height: 1, pattern: false))]
        oversize.size = CGSize(width: 65, height: 64)
        framed.frameIndex = 1
        for invalid in [slotted, oversize, framed] {
            guard case .terminalFailure = decode(client, svg, invalid) else { return XCTFail("accepted unsupported SVG option") }
            XCTAssertFalse(client.isPayloadPoisoned(svg))
        }
        var profiled = options
        profiled.displayColorSpace = .displayP3
        var request = ImageDecodeRequest(svg, options: profiled)
        let valid = try XCTUnwrap(request.profile)
        request.profile = Data(valid.enumerated().map { $0.offset == valid.count / 2 ? $0.element ^ 1 : $0.element })
        let refused = expectation(description: "refused unknown SVG profile")
        service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
            if case .failure(.rejected(.malformedInput)) = $0 { refused.fulfill() }
        }
        wait(for: [refused], timeout: 30)
        XCTAssertNotNil(decode(client, svg, options).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    func testRefusedAndDamagedPicturesAreNotRememberedAndTheHelperKeepsRunning() throws {
        let client = makeClient()
        let svg = Data("<svg width=\"8\" height=\"8\"><path d=\"M0 0h8v8z\"/></svg>".utf8)
        let files = [PictureSample.unsupportedTIFF, Data("%PDF-1.7\n%%EOF".utf8),
                     PictureSample.longPNG, PictureSample.largePNG, PictureSample.png + Data(count: 32 << 20)]
        var requests = files.map { ($0, ImageDecodeOptions()) }
        requests += [ImageDecodeFormat.svg, .svgPrepared, .svgSlots].map { (svg, ImageDecodeOptions(maxPixelSize: 64, format: $0)) }
        requests += [PictureSample.png, PictureSample.jpeg].map { ($0, ImageDecodeOptions(format: .webP)) }
        requests += [(PictureSample.png, ImageDecodeOptions(frameIndex: 1)), (PictureSample.tiffPages, ImageDecodeOptions(frameIndex: 4)), (PictureSample.tiff, ImageDecodeOptions(format: .pluginPNG)), (PictureSample.png.dropLast(30), ImageDecodeOptions(incremental: true))]
        for (data, options) in requests {
            guard case .terminalFailure = decode(client, data, options) else { return XCTFail("\(data.prefix(8) as NSData) \(options.format)") }
            XCTAssertFalse(client.isPayloadPoisoned(data))
        }
        for data in [PictureSample.progressiveJPEG, PictureSample.png, PictureSample.losslessWebP, PictureSample.alphaWebP] {
            for length in stride(from: 1, to: data.count, by: 7) {
                var damaged = data
                damaged[length] ^= 0xff
                for data in [data.prefix(length), damaged] {
                    _ = decode(client, Data(data))
                    XCTAssertFalse(client.isPayloadPoisoned(Data(data)))
                }
            }
            if data != PictureSample.progressiveJPEG { XCTAssertNil(decode(client, data.prefix(data.count / 2)).result) }
        }
        try assertCorners(decode(client, PictureSample.progressiveJPEG.dropLast(20)).result?.raster, "cut in a later scan", within: 40)
        try assertCorners(decode(client, PictureSample.progressiveJPEG.prefix(286), ImageDecodeOptions(incremental: true)).result?.raster, "partly loaded", within: 40)
        let gray: [UInt8] = [128, 128, 128, 255]
        try assertCorners(decode(client, PictureSample.jpeg.dropLast(16)).result?.raster, "cut in the first scan", [Self.red, Self.green, gray, gray])
        for (side, isRead) in [(1024, true), (1025, false)] {
            XCTAssertEqual(decode(client, try plainPNG(side, Self.red), ImageDecodeOptions(maxPixelSize: 64, format: .pluginPNG)).result != nil, isRead)
        }
        XCTAssertEqual(backend.launches, 1)
        let refused = expectation(description: "refused"), service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        service.submit(ImageDecodeOperation.decode.id, message: ImageDecodeRequest(PictureSample.longPNG, options: ImageDecodeOptions()).message, timeout: 6, priority: .user) {
            if case .failure(.rejected(.unsupportedInput)) = $0 { refused.fulfill() }
        }
        wait(for: [refused], timeout: 30)
        let missing = makeClient(ProcessIsolatedBackend(directory: FileManager.default.temporaryDirectory))
        guard case .unavailable = decode(missing, PictureSample.png) else { return XCTFail("decoded without the program") }
    }

    func testPicturesDecodedTogetherKeepTheirOwnPixelsWithinOneHelper() throws {
        let client = makeClient(), large = try plainPNG(4096, Self.red)
        let colors = (0 ..< 64).map { [$0 * 3, 255 - $0 * 3, $0, 255] as [UInt8] }
        for (color, result) in try zip(colors, decodeTogether(client, colors.map { try plainPNG(40, $0) })) {
            let raster = try XCTUnwrap(result?.raster)
            XCTAssertEqual([raster.width, raster.height], [40, 40])
            XCTAssertEqual(try pixel(raster, 0, 0) + pixel(raster, 39, 39), color + color)
        }
        for result in decodeTogether(client, (0 ..< 16).map { large + [$0] }) {
            let raster = try XCTUnwrap(result?.raster)
            XCTAssertEqual(raster.width, raster.height)
            XCTAssertTrue((4000 ... 4096).contains(raster.width))
            XCTAssertEqual(try pixel(raster, raster.width - 1, raster.height - 1), Self.red)
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAKilledHelperIsReplacedAndThePictureArrives() throws {
        let client = makeClient()
        XCTAssertNotNil(decode(client, PictureSample.png).result)
        let first = try XCTUnwrap(running().first), sent = ImageDecodeClient.sentCount, done = expectation(description: "answer")
        XCTAssertTrue(HelperProcesses.stop(first))
        var raster: PlatformImage?
        let task = client.decodeWithRetry(PictureSample.jpeg) {
            raster = $0?.raster
            done.fulfill()
        }
        wait(for: [expectation(for: NSPredicate { _, _ in ImageDecodeClient.sentCount > sent }, evaluatedWith: nil)], timeout: 30)
        XCTAssertTrue(HelperProcesses.end(first))
        wait(for: [done], timeout: 30)
        try withExtendedLifetime(task) { try assertCorners(raster, "after the crash") }
        XCTAssertFalse(client.isPayloadPoisoned(PictureSample.jpeg))
        XCTAssertEqual(backend.launches, 2)
    }

    private func icnsWord(_ value: Int) -> [UInt8] {
        [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: value >> $0) }
    }

    private func icnsChunk(_ tag: String, _ payload: [UInt8], declaredLength: Int? = nil) -> [UInt8] {
        Array(tag.utf8) + icnsWord(declaredLength ?? (payload.count + 8)) + payload
    }

    private func icnsFile(_ chunks: [[UInt8]], declaredLength: Int? = nil) -> Data {
        let body = chunks.flatMap { $0 }
        return Data(Array("icns".utf8) + icnsWord(declaredLength ?? (body.count + 8)) + body)
    }

    private func packICNSChannel(_ channel: [UInt8]) -> [UInt8] {
        var out: [UInt8] = []
        var i = 0
        while i < channel.count {
            var run = 1
            while i + run < channel.count && run < 130 && channel[i + run] == channel[i] { run += 1 }
            if run >= 3 {
                out.append(UInt8(run + 125))
                out.append(channel[i])
                i += run
            } else {
                let start = i
                var count = 0
                while i < channel.count && count < 128 {
                    var ahead = 1
                    while i + ahead < channel.count && ahead < 3 && channel[i + ahead] == channel[i] { ahead += 1 }
                    if ahead >= 3 && count > 0 { break }
                    i += 1
                    count += 1
                }
                out.append(UInt8(count - 1))
                out.append(contentsOf: channel[start ..< start + count])
            }
        }
        return out
    }

    private func quadrantPNG(_ side: Int, alpha: UInt8 = 255) throws -> [UInt8] {
        let half = side / 2
        let a = Int(alpha)
        let r: [UInt8] = [UInt8((255 * a + 127) / 255), 0, 0, alpha]
        let g: [UInt8] = [0, UInt8((255 * a + 127) / 255), 0, alpha]
        let b: [UInt8] = [0, 0, UInt8((255 * a + 127) / 255), alpha]
        let w: [UInt8] = [UInt8((255 * a + 127) / 255), UInt8((255 * a + 127) / 255), UInt8((255 * a + 127) / 255), alpha]
        var rgba: [UInt8] = []
        rgba.reserveCapacity(side * side * 4)
        for y in 0 ..< side {
            for x in 0 ..< side {
                rgba.append(contentsOf: y < half ? (x < half ? r : g) : (x < half ? b : w))
            }
        }
        return Array(try XCTUnwrap(PlatformPNG.encode(width: side, height: side, premultipliedRGBA: rgba)))
    }

    private func packBitPlane(_ bits: [UInt8]) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: bits.count / 8)
        for i in 0 ..< bits.count where bits[i] != 0 {
            bytes[i / 8] |= UInt8(1 << (7 - i % 8))
        }
        return bytes
    }

    func testICNSMultiFramePNGAndDisplayP3ComeThroughTheClient() throws {
        let client = makeClient()
        let png16 = try quadrantPNG(16)
        let png64 = try quadrantPNG(64, alpha: 128)
        let png128 = try quadrantPNG(128)
        let jp2Stub: [UInt8] = [0x00, 0x00, 0x00, 0x0c, 0x6a, 0x50, 0x20, 0x20, 0x0d, 0x0a, 0x87, 0x0a]
        let file = icnsFile([
            icnsChunk("TOC ", [0, 0, 0, 0]),
            icnsChunk("icnV", [0x41, 0x40, 0, 0]),
            icnsChunk("icp4", png16),
            icnsChunk("ic08", jp2Stub),
            icnsChunk("icp6", png64),
            icnsChunk("ic07", png128),
            icnsChunk("info", Array("plist".utf8)),
        ])
        let sizes = [128, 64, 16]
        for (index, side) in sizes.enumerated() {
            let probe = try XCTUnwrap(decode(client, file, ImageDecodeOptions(frameIndex: index, probeOnly: true)).result)
            XCTAssertNil(probe.raster)
            XCTAssertEqual([probe.frameCount, probe.orientation], [3, 1])
            XCTAssertEqual(probe.typeIdentifier, "com.apple.icns")
            XCTAssertEqual(probe.originalSize, CGSize(width: side, height: side), "The largest picture comes first, as on the Mac")
            let picture = try XCTUnwrap(decode(client, file, ImageDecodeOptions(frameIndex: index)).result?.raster)
            XCTAssertEqual([picture.width, picture.height], [side, side])
            try assertCorners(picture, "frame \(index)", side == 64 ? [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]] : [Self.red, Self.green, Self.blue, Self.white], within: 2)
        }

        let twins = icnsFile([icnsChunk("ic05", try quadrantPNG(32, alpha: 128)), icnsChunk("ic11", try quadrantPNG(32))])
        try assertCorners(decode(client, twins).result?.raster, "the retina picture comes before its twin", within: 1)

        let scaled = try XCTUnwrap(decode(client, file, ImageDecodeOptions(maxPixelSize: 32)).result)
        XCTAssertEqual(scaled.originalSize, CGSize(width: 128, height: 128))
        XCTAssertEqual([scaled.raster?.width, scaled.raster?.height], [32, 32])
        try assertCorners(scaled.raster, "ic07 scaled", within: 2)

        var p3 = ImageDecodeOptions(maxPixelSize: 64, frameIndex: 0)
        p3.displayColorSpace = .displayP3
        let p3Image = try XCTUnwrap(decode(client, file, p3).result?.raster)
        XCTAssertEqual(p3Image.pixels?.colorSpace, PlatformColorSpace.displayP3)
        let topLeft = try pixel(p3Image, 2, 2)
        XCTAssertTrue(zip(topLeft, [234, 51, 35, 255] as [UInt8]).allSatisfy { abs(Int($0) - Int($1)) <= 3 }, "\(topLeft)")
        XCTAssertEqual(backend.launches, 1)
    }

    func testICNSLegacyRGBPackBitsUncompressedAndARGBDecodeAccurately() throws {
        let client = makeClient()

        var r16 = [UInt8](repeating: 0, count: 256)
        var g16 = [UInt8](repeating: 0, count: 256)
        var b16 = [UInt8](repeating: 0, count: 256)
        var a16 = [UInt8](repeating: 255, count: 256)
        for y in 0 ..< 16 {
            for x in 0 ..< 16 {
                let i = y * 16 + x
                if y < 8 && x < 8 { r16[i] = 255; a16[i] = 128 }
                else if y < 8 { g16[i] = 255; a16[i] = 255 }
                else if x < 8 { b16[i] = 255; a16[i] = 128 }
                else { r16[i] = 255; g16[i] = 255; b16[i] = 255; a16[i] = 255 }
            }
        }
        let is32Packed = packICNSChannel(r16) + packICNSChannel(g16) + packICNSChannel(b16)
        let icnsPackBits = icnsFile([icnsChunk("is32", is32Packed), icnsChunk("s8mk", a16)])
        let rPack = try XCTUnwrap(decode(client, icnsPackBits).result?.raster)
        XCTAssertEqual([rPack.width, rPack.height], [16, 16])
        try assertCorners(rPack, "is32+s8mk", [[128, 0, 0, 128], [0, 255, 0, 255], [0, 0, 128, 128], [255, 255, 255, 255]], within: 1)

        var xrgb16 = [UInt8](repeating: 0, count: 256 * 4)
        for i in 0 ..< 256 {
            xrgb16[i * 4 + 1] = r16[i]
            xrgb16[i * 4 + 2] = g16[i]
            xrgb16[i * 4 + 3] = b16[i]
        }
        let icnsUncompressed = icnsFile([icnsChunk("is32", xrgb16)])
        let rRaw = try XCTUnwrap(decode(client, icnsUncompressed).result?.raster)
        try assertCorners(rRaw, "is32 uncompressed opaque", within: 0)

        var r128 = [UInt8](repeating: 0, count: 128 * 128)
        var g128 = [UInt8](repeating: 0, count: 128 * 128)
        var b128 = [UInt8](repeating: 0, count: 128 * 128)
        let t8mk = [UInt8](repeating: 200, count: 128 * 128)
        for y in 0 ..< 128 {
            for x in 0 ..< 128 {
                let i = y * 128 + x
                if y < 64 && x < 64 { r128[i] = 255 }
                else if y < 64 { g128[i] = 255 }
                else if x < 64 { b128[i] = 255 }
                else { r128[i] = 255; g128[i] = 255; b128[i] = 255 }
            }
        }
        let it32Payload: [UInt8] = [0, 0, 0, 0] + packICNSChannel(r128) + packICNSChannel(g128) + packICNSChannel(b128)
        let icnsIt32 = icnsFile([icnsChunk("it32", it32Payload), icnsChunk("t8mk", t8mk)])
        let rIt32 = try XCTUnwrap(decode(client, icnsIt32, ImageDecodeOptions(maxPixelSize: 64)).result)
        XCTAssertEqual(rIt32.originalSize, CGSize(width: 128, height: 128))
        XCTAssertEqual([rIt32.raster?.width, rIt32.raster?.height], [64, 64])
        try assertCorners(rIt32.raster, "it32+t8mk", [[200, 0, 0, 200], [0, 200, 0, 200], [0, 0, 200, 200], [200, 200, 200, 200]], within: 1)

        let argbPayload = Array("ARGB".utf8) + packICNSChannel(a16) + packICNSChannel(r16) + packICNSChannel(g16) + packICNSChannel(b16)
        let icnsARGB = icnsFile([icnsChunk("ic04", argbPayload)])
        let rArgb = try XCTUnwrap(decode(client, icnsARGB).result?.raster)
        XCTAssertEqual([rArgb.width, rArgb.height], [16, 16])
        try assertCorners(rArgb, "ic04 ARGB", [[128, 0, 0, 128], [0, 255, 0, 255], [0, 0, 128, 128], [255, 255, 255, 255]], within: 1)

        var fallbackMaskBits = [UInt8](repeating: 1, count: 256)
        for y in 8 ..< 16 { for x in 8 ..< 16 { fallbackMaskBits[y * 16 + x] = 0 } }
        let icsFallback = packBitPlane([UInt8](repeating: 0, count: 256)) + packBitPlane(fallbackMaskBits)
        let icnsFallback = icnsFile([icnsChunk("icp4", is32Packed), icnsChunk("ics#", icsFallback)])
        let rFallback = try XCTUnwrap(decode(client, icnsFallback, ImageDecodeOptions(frameIndex: 0)).result?.raster)
        try assertCorners(rFallback, "icp4 rgb24 + ics# mask", [Self.red, Self.green, Self.blue, [0, 0, 0, 0]], within: 0)

        let r32 = [UInt8](repeating: 10, count: 32 * 32), g32 = [UInt8](repeating: 20, count: 32 * 32), b32 = [UInt8](repeating: 30, count: 32 * 32), a32 = [UInt8](repeating: 255, count: 32 * 32)
        let icns32 = icnsFile([
            icnsChunk("il32", packICNSChannel(r32) + packICNSChannel(g32) + packICNSChannel(b32)),
            icnsChunk("l8mk", a32),
            icnsChunk("ic05", Array("ARGB".utf8) + packICNSChannel(a32) + packICNSChannel(r32) + packICNSChannel(g32) + packICNSChannel(b32)),
        ])
        for index in 0 ..< 2 {
            let res = try XCTUnwrap(decode(client, icns32, ImageDecodeOptions(frameIndex: index)).result)
            XCTAssertEqual(res.frameCount, 2)
            XCTAssertEqual(try pixel(XCTUnwrap(res.raster), 15, 15), [10, 20, 30, 255])
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testICNSStaysAllowedUnderFormatLockdownAndRejectsMalformedInputs() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        let valid = icnsFile([icnsChunk("icp4", try quadrantPNG(16))])

        let restrict = expectation(description: "restrict")
        service.submit(ImageDecodeOperation.decode.id, message: ImageDecodeRequest(PictureSample.bmp, options: ImageDecodeOptions(), restrictsFormats: true).message, timeout: 6, priority: .user) {
            defer { restrict.fulfill() }
            guard case .failure(.rejected(.unsupportedInput)) = $0 else { return XCTFail("Expected BMP rejection under lockdown") }
        }
        wait(for: [restrict], timeout: 10)

        let allowed = try XCTUnwrap(decode(client, valid).result)
        XCTAssertEqual(allowed.typeIdentifier, "com.apple.icns")
        try assertCorners(allowed.raster, "icns allowed under lockdown", within: 1)

        let badPackBits = icnsFile([icnsChunk("is32", [0x80, 0xff])])
        let badIt32Prefix = icnsFile([icnsChunk("it32", [1, 0, 0, 0] + [UInt8](repeating: 0, count: 800))])
        XCTAssertNil(decode(client, badIt32Prefix, ImageDecodeOptions(probeOnly: true)).result)
        let trailingPackBits = icnsFile([icnsChunk("is32", packICNSChannel([UInt8](repeating: 1, count: 256)) + packICNSChannel([UInt8](repeating: 2, count: 256)) + packICNSChannel([UInt8](repeating: 3, count: 256)) + [0x00, 0x42])])
        let invalid: [Data] = [
            Data("icns".utf8),
            icnsFile([], declaredLength: 4),
            icnsFile([], declaredLength: 100),
            icnsFile([]),
            icnsFile([icnsChunk("s8mk", [UInt8](repeating: 255, count: 256))]),
            icnsFile([icnsChunk("icp4", [1, 2, 3], declaredLength: 4)]),
            icnsFile([icnsChunk("icp4", [1, 2, 3], declaredLength: 0x7fff_ffff)]),
            icnsFile([icnsChunk("icp4", [0x00, 0x00, 0x00, 0x0c, 0x6a, 0x50, 0x20, 0x20])]),
            badPackBits,
            badIt32Prefix,
            trailingPackBits,
        ]
        for file in invalid {
            guard case .terminalFailure = decode(client, file) else { return XCTFail("Accepted invalid ICNS (\(file.count) bytes)") }
            XCTAssertFalse(client.isPayloadPoisoned(file))
        }
        var gifOption = ImageDecodeOptions()
        gifOption.gifSession = true
        var webPOption = ImageDecodeOptions()
        webPOption.webPSession = true
        for badOptions in [ImageDecodeOptions(frameIndex: 1), ImageDecodeOptions(format: .webP), ImageDecodeOptions(format: .pluginPNG), gifOption, webPOption] {
            guard case .terminalFailure = decode(client, valid, badOptions) else { return XCTFail("Accepted invalid ICNS options") }
            XCTAssertFalse(client.isPayloadPoisoned(valid))
        }
        for offset in stride(from: 1, to: valid.count, by: 9) {
            var flipped = valid
            flipped[offset] ^= 0xff
            for mutated in [flipped, Data(valid.prefix(offset))] {
                _ = decode(client, mutated)
                XCTAssertFalse(client.isPayloadPoisoned(mutated))
            }
        }
        try assertCorners(decode(client, valid).result?.raster, "valid icns after fuzz", within: 1)
        XCTAssertEqual(backend.launches, 1)
    }
}
