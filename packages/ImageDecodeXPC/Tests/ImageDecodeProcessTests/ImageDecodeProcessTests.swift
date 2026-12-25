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

final class ImageDecodeProcessTests: XCTestCase {
    #if os(Windows)
    fileprivate static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    fileprivate static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private static let red: [UInt8] = [255, 0, 0, 255], green: [UInt8] = [0, 255, 0, 255], blue: [UInt8] = [0, 0, 255, 255], white: [UInt8] = [255, 255, 255, 255]
    private let backend = CountingBackend(programs: ImageDecodeProcessTests.programs)
    private var earlier: Set<HelperProcesses.ID> = []

    override func setUp() { earlier = Set(running()) }

    private func makeClient(_ backend: IsolatedBackend? = nil) -> ImageDecodeClient {
        let service = Platform.headless(isolatedHelpers: backend ?? self.backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }

    private func decode(_ client: ImageDecodeClient, _ data: Data, _ options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeOutcome {
        let done = expectation(description: "answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: 6) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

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

    private func pixel(_ raster: PlatformImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let pixels = try XCTUnwrap(raster.pixels).premultipliedRGBA, index = pixels.startIndex + (y * raster.width + x) * 4
        return Array(pixels[index ..< index + 4])
    }

    private func assertCorners(_ raster: PlatformImage?, _ message: String, _ expected: [[UInt8]] = [red, green, blue, white], within tolerance: Int = 3, line: UInt = #line) throws {
        let raster = try XCTUnwrap(raster, message, line: line)
        let found = try [(1, 1), (3, 1), (1, 3), (3, 3)].map { try pixel(raster, raster.width * $0 / 4, raster.height * $1 / 4) }
        XCTAssertTrue(zip(found.joined(), expected.joined()).allSatisfy { abs(Int($0) - Int($1)) <= tolerance }, "\(message) \(found)", line: line)
    }

    private func plainPNG(_ side: Int, _ color: [UInt8]) throws -> Data {
        try XCTUnwrap(PlatformPNG.encode(width: side, height: side, premultipliedRGBA: Array(repeatElement(color, count: side * side).joined())))
    }

    private func running() -> [HelperProcesses.ID] {
        HelperProcesses.running(IsolatedHelper.imageDecode.name).filter { !earlier.contains($0) }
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

    private func bitmap(_ bits: Int, _ rows: [UInt8], width: Int = 3, height: Int = 2, palette: [UInt8] = [], masks: [UInt32] = []) -> Data {
        func word(_ value: Int) -> [UInt8] { (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) } }
        let info = masks.count == 4 ? 108 : 40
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

    func testBitmapLockdownPersistsInTheHelper() throws {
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
        let exr = makeOpenEXR(width: 8, height: 8, compression: 0)
        XCTAssertNil(decode(client, exr).result)
        XCTAssertNil(decode(client, exr, ImageDecodeOptions(probeOnly: true)).result)
        let rle = compressedBitmap(8, [3, 1, 0, 1])
        XCTAssertNil(decode(client, rle).result)
        XCTAssertNil(decode(client, rle, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNotNil(decode(client, PictureSample.png).result?.raster)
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

    func testAnOpenEXRFileComesThroughTheClient() throws {
        let client = makeClient(), type = "com.ilm.openexr-image"
        let lavcEXR = try XCTUnwrap(Data(base64Encoded: "di8xAQIAAABjaGFubmVscwBjaGxpc3QASQAAAEEAAgAAAAAAAAABAAAAAQAAAEIAAgAAAAAAAAABAAAAAQAAAEcAAgAAAAAAAAABAAAAAQAAAFIAAgAAAAAAAAABAAAAAQAAAABjb21wcmVzc2lvbgBjb21wcmVzc2lvbgABAAAAA2RhdGFXaW5kb3cAYm94MmkAEAAAAAAAAAAAAAAAPwAAAB8AAABkaXNwbGF5V2luZG93AGJveDJpABAAAAAAAAAAAAAAAD8AAAAfAAAAbGluZU9yZGVyAGxpbmVPcmRlcgABAAAAAHNjcmVlbldpbmRvd0NlbnRlcgB2MmYACAAAAAAAAAAAAAAAc2NyZWVuV2luZG93V2lkdGgAZmxvYXQABAAAAAAAgD9mcmFtZXNQZXJTZWNvbmQAcmF0aW9uYWwACAAAABkAAAABAAAAZ2FtbWEAZmxvYXQABAAAAAAAgD93cml0ZXIAc3RyaW5nAAQAAABsYXZjAIsBAAAAAAAARAIAAAAAAAAAAAAAsQAAAHic1dABDQAwDMOwUTuzMRu1w4jsEqgyE1uc3k//X9P76f9rej/9f03vp/+v6f30/zW9n/6/pvfT/9f0fvr/mt5P/1/T++n/a3o//X9N76f/r+n99P81vZ/+v6b30//X9H732i1O76f/r+n99P81vZ/+v6b30//X9H76/5reT/9f0/vp/2t6P/1/Te+n/6/p/fT/Nb2f/r+m99P/1/R++v+a3k//X9P76f9rZ/f7qpUA6RAAAACwAAAAeJzl0UENACAQxECs4QxnWEMEj8mlXQFNumvFOZ9M99fR/bW/ju6v/XV0f+2vo/trfx3dX/vr6P7aX0f31/46ur/219H9tb+O7q/9dXR/7a+j+2t/Hd1f++vo/tpfR/fX/rvb++0/3V+f7q/99en+2l+f7q/99en+2l+f7q/99en+2l+f7q/99en+2l+f7q/99en+2l+f7q/99en+2l+f7q/99en+2l/faf//AF6dAOw="))
        let lavc = try XCTUnwrap(decode(client, lavcEXR).result)
        XCTAssertEqual([lavc.raster?.width, lavc.raster?.height, lavc.orientation, lavc.frameCount], [64, 32, 1, 1])
        XCTAssertEqual(lavc.originalSize, CGSize(width: 64, height: 32))
        XCTAssertEqual(lavc.typeIdentifier, type)
        try assertCorners(lavc.raster, "lavc zip16", within: 0)

        let probe = try XCTUnwrap(decode(client, lavcEXR, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNil(probe.raster)
        XCTAssertEqual(probe.typeIdentifier, type)
        XCTAssertEqual(probe.originalSize, CGSize(width: 64, height: 32))
        XCTAssertEqual(probe.orientation, 1)

        let small = try XCTUnwrap(decode(client, lavcEXR, ImageDecodeOptions(maxPixelSize: 16)).result?.raster)
        XCTAssertEqual([small.width, small.height], [16, 8])
        try assertCorners(small, "resized EXR", within: 2)

        var p3 = ImageDecodeOptions(maxPixelSize: 64)
        p3.displayColorSpace = .displayP3
        let p3Raster = try XCTUnwrap(decode(client, lavcEXR, p3).result?.raster)
        XCTAssertEqual(p3Raster.pixels?.colorSpace, PlatformColorSpace.displayP3)
        XCTAssertEqual(p3Raster.pixels?.premultipliedRGBA, try XCTUnwrap(lavc.raster?.pixels?.converted(to: .displayP3)).premultipliedRGBA)

        let done = expectation(description: "import exr")
        DispatchQueue.global().async {
            if case let .decoded(importedImage, importedType)? = isolatedImportFile(data: lavcEXR, compress: true, client: client) {
                XCTAssertEqual([importedImage.width, importedImage.height], [64, 32])
                XCTAssertEqual(importedType, type)
            } else {
                XCTFail("EXR not imported")
            }
            done.fulfill()
        }
        wait(for: [done], timeout: 30)

        for (name, compression, pixelType) in [("none half", UInt8(0), Int32(1)), ("rle half", 1, 1), ("zips half", 2, 1), ("zip half", 3, 1),
                                               ("pxr24 half", 5, 1), ("pxr24 float", 5, 2), ("pxr24 uint", 5, 0), ("zip uint", 3, 0)] {
            let file = makeOpenEXR(width: 64, height: 32, compression: compression, pixelType: pixelType)
            let decoded = try XCTUnwrap(decode(client, file).result, name)
            XCTAssertEqual(decoded.typeIdentifier, type, name)
            XCTAssertEqual([decoded.raster?.width, decoded.raster?.height], [64, 32], name)
            try assertCorners(decoded.raster, name, within: 1)
        }

        let decreasing = makeOpenEXR(width: 32, height: 32, compression: 3, pixelType: 1, lineOrder: 1)
        try assertCorners(decode(client, decreasing).result?.raster, "decreasing Y", within: 1)

        let alphaFile = makeOpenEXR(width: 32, height: 32, compression: 3, pixelType: 1, alpha: 0.5)
        try assertCorners(decode(client, alphaFile).result?.raster, "premultiplied alpha",
                          [[128, 0, 0, 128], [0, 128, 0, 128], [0, 0, 128, 128], [128, 128, 128, 128]], within: 1)

        let gray = try XCTUnwrap(decode(client, makeOpenEXRGray(width: 16, height: 16, yValue: 0.2158605, alpha: nil)).result?.raster)
        XCTAssertEqual(try pixel(gray, 8, 8), [128, 128, 128, 255])
        let grayAlpha = try XCTUnwrap(decode(client, makeOpenEXRGray(width: 16, height: 16, yValue: 0.5, alpha: 0.5)).result?.raster)
        XCTAssertEqual(try pixel(grayAlpha, 8, 8), [128, 128, 128, 128])

        let specials = try XCTUnwrap(decode(client, makeOpenEXRSpecialHalfs()).result?.raster)
        XCTAssertEqual(try pixel(specials, 0, 0), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(specials, 1, 0), [0, 0, 0, 255])
        XCTAssertEqual(try pixel(specials, 2, 0), [255, 255, 255, 255])
        XCTAssertEqual(try pixel(specials, 3, 0), [255, 255, 255, 255])

        let windowed = try XCTUnwrap(decode(client, makeOpenEXR(width: 8, height: 8, compression: 2, pixelType: 1, alpha: 1.0,
                                                                dataOrigin: (4, 4), displayWindow: (0, 0, 15, 15))).result?.raster)
        XCTAssertEqual([windowed.width, windowed.height], [16, 16])
        XCTAssertEqual(try pixel(windowed, 1, 1), [0, 0, 0, 0])
        XCTAssertEqual(try pixel(windowed, 5, 5), Self.red)
        XCTAssertEqual(try pixel(windowed, 10, 10), Self.white)

        let clipped = try XCTUnwrap(decode(client, makeOpenEXR(width: 16, height: 16, compression: 0, pixelType: 1,
                                                               dataOrigin: (-4, -4), displayWindow: (0, 0, 7, 7))).result?.raster)
        XCTAssertEqual([clipped.width, clipped.height], [8, 8])
        XCTAssertEqual(try pixel(clipped, 0, 0), Self.red)
        XCTAssertEqual(try pixel(clipped, 7, 7), Self.white)

        for (name, levelMode, roundingMode) in [("tiled one level", UInt8(0), UInt8(0)), ("tiled mipmap down", 1, 0), ("tiled mipmap up", 1, 1)] {
            let tiled = makeOpenEXRTiled(width: 20, height: 14, tileWidth: 8, tileHeight: 8, compression: 3, levelMode: levelMode, roundingMode: roundingMode)
            let raster = try XCTUnwrap(decode(client, tiled).result?.raster, name)
            XCTAssertEqual([raster.width, raster.height], [20, 14], name)
            try assertCorners(raster, name, within: 1)
        }

        let longNameFile = makeOpenEXR(width: 16, height: 16, compression: 0, pixelType: 1, longNames: true)
        try assertCorners(decode(client, longNameFile).result?.raster, "long names", within: 1)

        var gifOptions = ImageDecodeOptions(), webPOptions = ImageDecodeOptions()
        gifOptions.gifSession = true
        webPOptions.webPSession = true
        for options in [ImageDecodeOptions(format: .pluginPNG), ImageDecodeOptions(format: .webP), ImageDecodeOptions(frameIndex: 1), gifOptions, webPOptions] {
            XCTAssertNil(decode(client, lavcEXR, options).result)
            XCTAssertFalse(client.isPayloadPoisoned(lavcEXR))
        }

        var badVersion = lavcEXR
        badVersion[4] = 3
        var deepFlag = lavcEXR
        deepFlag[5] = 0x08
        var multiPartFlag = lavcEXR
        multiPartFlag[5] = 0x10
        var reservedFlag = lavcEXR
        reservedFlag[5] = 0x01
        let unsupportedPIZ = makeOpenEXR(width: 8, height: 8, compression: 4)
        for invalid in [badVersion, deepFlag, multiPartFlag, reservedFlag, unsupportedPIZ, Data([0x76, 0x2f, 0x31, 0x01, 2, 0, 0, 0, 0])] {
            guard case .terminalFailure = decode(client, invalid) else { return XCTFail("accepted invalid EXR") }
            XCTAssertFalse(client.isPayloadPoisoned(invalid))
        }

        for index in stride(from: 0, to: min(lavcEXR.count, 320), by: 5) {
            var damaged = lavcEXR
            damaged[index] ^= 0xff
            for data in [damaged, lavcEXR.prefix(index)] {
                _ = decode(client, Data(data))
                XCTAssertFalse(client.isPayloadPoisoned(Data(data)))
            }
        }
        try assertCorners(decode(client, lavcEXR).result?.raster, "after damaged EXR")
        XCTAssertEqual(backend.launches, 1)
    }

    private func exrAppendU32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(contentsOf: [UInt8(truncatingIfNeeded: value), UInt8(truncatingIfNeeded: value >> 8), UInt8(truncatingIfNeeded: value >> 16), UInt8(truncatingIfNeeded: value >> 24)])
    }

    private func exrAppendI32(_ out: inout [UInt8], _ value: Int32) {
        exrAppendU32(&out, UInt32(bitPattern: value))
    }

    private func exrAppendU64(_ out: inout [UInt8], _ value: UInt64) {
        exrAppendU32(&out, UInt32(truncatingIfNeeded: value))
        exrAppendU32(&out, UInt32(truncatingIfNeeded: value >> 32))
    }

    private func exrAppendAttr(_ out: inout [UInt8], name: String, type: String, payload: [UInt8]) {
        out.append(contentsOf: name.utf8)
        out.append(0)
        out.append(contentsOf: type.utf8)
        out.append(0)
        exrAppendU32(&out, UInt32(payload.count))
        out.append(contentsOf: payload)
    }

    private func exrFloatToHalf(_ value: Float) -> UInt16 {
        let bits = value.bitPattern
        let sign = UInt16((bits >> 16) & 0x8000)
        let exp = Int((bits >> 23) & 0xff) - 127
        let mant = bits & 0x7fffff
        if exp == 128 { return sign | 0x7c00 | UInt16(mant != 0 ? 1 : 0) }
        if exp > 15 { return sign | 0x7c00 }
        if exp < -14 { return sign }
        return sign | UInt16((exp + 15) << 10) | UInt16(mant >> 13)
    }

    private func exrReorderAndPredict(_ raw: [UInt8]) -> [UInt8] {
        var out = [UInt8](repeating: 0, count: raw.count)
        let half = (raw.count + 1) / 2
        var even = 0, odd = half
        for i in 0 ..< raw.count {
            if i.isMultiple(of: 2) { out[even] = raw[i]; even += 1 } else { out[odd] = raw[i]; odd += 1 }
        }
        if out.count > 1 {
            var prev = Int(out[0])
            for i in 1 ..< out.count {
                let curr = Int(out[i])
                out[i] = UInt8(truncatingIfNeeded: curr - prev + 128)
                prev = curr
            }
        }
        return out
    }

    private func exrCompressRLE(_ raw: [UInt8]) -> [UInt8] {
        let data = exrReorderAndPredict(raw)
        var out: [UInt8] = []
        var i = 0
        while i < data.count {
            var run = 1
            while i + run < data.count && run < 128 && data[i + run] == data[i] { run += 1 }
            if run >= 3 {
                out.append(UInt8(run - 1))
                out.append(data[i])
                i += run
            } else {
                let start = i
                i += 1
                while i < data.count && i - start < 128 {
                    if i + 2 < data.count && data[i] == data[i + 1] && data[i] == data[i + 2] { break }
                    i += 1
                }
                let len = i - start
                out.append(UInt8(bitPattern: Int8(-len)))
                out.append(contentsOf: data[start ..< i])
            }
        }
        return out.count < raw.count ? out : raw
    }

    private func exrDeflateZlib(_ input: [UInt8]) -> [UInt8] {
        var out: [UInt8] = [0x78, 0x01]
        var bitBuf: UInt32 = 0
        var bitCount = 0
        func putBits(_ value: UInt32, _ count: Int) {
            bitBuf |= value << bitCount
            bitCount += count
            while bitCount >= 8 {
                out.append(UInt8(truncatingIfNeeded: bitBuf))
                bitBuf >>= 8
                bitCount -= 8
            }
        }
        func putMSB(_ code: UInt32, _ count: Int) {
            var rev: UInt32 = 0
            for b in 0 ..< count {
                if ((code >> (count - 1 - b)) & 1) != 0 { rev |= 1 << b }
            }
            putBits(rev, count)
        }
        func putLiteral(_ byte: UInt8) {
            if byte <= 143 { putMSB(0x30 + UInt32(byte), 8) } else { putMSB(0x190 + UInt32(byte) - 144, 9) }
        }
        putBits(0b011, 3)
        var i = 0
        while i < input.count {
            var run = 1
            while i + run < input.count && input[i + run] == input[i] { run += 1 }
            putLiteral(input[i])
            var rem = run - 1
            while rem >= 3 {
                if rem >= 258 {
                    putMSB(0xc5, 8)
                    putMSB(0, 5)
                    rem -= 258
                } else if rem >= 10 {
                    putMSB(8, 7)
                    putMSB(0, 5)
                    rem -= 10
                } else {
                    putMSB(UInt32(rem - 2), 7)
                    putMSB(0, 5)
                    rem = 0
                }
            }
            for _ in 0 ..< rem { putLiteral(input[i]) }
            i += run
        }
        putMSB(0, 7)
        if bitCount > 0 { out.append(UInt8(truncatingIfNeeded: bitBuf)) }
        var s1: UInt32 = 1, s2: UInt32 = 0
        for b in input {
            s1 = (s1 + UInt32(b)) % 65521
            s2 = (s2 + s1) % 65521
        }
        let adler = (s2 << 16) | s1
        out.append(contentsOf: [UInt8(truncatingIfNeeded: adler >> 24), UInt8(truncatingIfNeeded: adler >> 16), UInt8(truncatingIfNeeded: adler >> 8), UInt8(truncatingIfNeeded: adler)])
        return out
    }

    private func exrPackPXR24(_ raw: [UInt8], width: Int, lines: Int, channelTypes: [Int32]) -> [UInt8] {
        var packed: [UInt8] = []
        var src = 0
        for _ in 0 ..< lines {
            for pt in channelTypes {
                if pt == 1 {
                    var p0 = [UInt8](repeating: 0, count: width), p1 = [UInt8](repeating: 0, count: width)
                    var prev: UInt32 = 0
                    for x in 0 ..< width {
                        let cur = UInt32(raw[src]) | UInt32(raw[src + 1]) << 8
                        src += 2
                        let diff = cur &- prev
                        prev = cur
                        p0[x] = UInt8(truncatingIfNeeded: diff >> 8)
                        p1[x] = UInt8(truncatingIfNeeded: diff)
                    }
                    packed.append(contentsOf: p0)
                    packed.append(contentsOf: p1)
                } else if pt == 2 {
                    var p0 = [UInt8](repeating: 0, count: width), p1 = [UInt8](repeating: 0, count: width), p2 = [UInt8](repeating: 0, count: width)
                    var prev: UInt32 = 0
                    for x in 0 ..< width {
                        let full = UInt32(raw[src]) | UInt32(raw[src + 1]) << 8 | UInt32(raw[src + 2]) << 16 | UInt32(raw[src + 3]) << 24
                        src += 4
                        let cur = full >> 8
                        let diff = cur &- prev
                        prev = cur
                        p0[x] = UInt8(truncatingIfNeeded: diff >> 16)
                        p1[x] = UInt8(truncatingIfNeeded: diff >> 8)
                        p2[x] = UInt8(truncatingIfNeeded: diff)
                    }
                    packed.append(contentsOf: p0)
                    packed.append(contentsOf: p1)
                    packed.append(contentsOf: p2)
                } else {
                    var p0 = [UInt8](repeating: 0, count: width), p1 = [UInt8](repeating: 0, count: width), p2 = [UInt8](repeating: 0, count: width), p3 = [UInt8](repeating: 0, count: width)
                    var prev: UInt32 = 0
                    for x in 0 ..< width {
                        let cur = UInt32(raw[src]) | UInt32(raw[src + 1]) << 8 | UInt32(raw[src + 2]) << 16 | UInt32(raw[src + 3]) << 24
                        src += 4
                        let diff = cur &- prev
                        prev = cur
                        p0[x] = UInt8(truncatingIfNeeded: diff >> 24)
                        p1[x] = UInt8(truncatingIfNeeded: diff >> 16)
                        p2[x] = UInt8(truncatingIfNeeded: diff >> 8)
                        p3[x] = UInt8(truncatingIfNeeded: diff)
                    }
                    packed.append(contentsOf: p0)
                    packed.append(contentsOf: p1)
                    packed.append(contentsOf: p2)
                    packed.append(contentsOf: p3)
                }
            }
        }
        let deflated = exrDeflateZlib(packed)
        return deflated.count < packed.count ? deflated : packed
    }

    private func exrEncodeSample(_ out: inout [UInt8], _ value: Float, pixelType: Int32) {
        if pixelType == 1 {
            let h = exrFloatToHalf(value)
            out.append(UInt8(truncatingIfNeeded: h))
            out.append(UInt8(truncatingIfNeeded: h >> 8))
        } else if pixelType == 2 {
            exrAppendU32(&out, value.bitPattern)
        } else {
            let u = UInt32(max(0, min(1, Double(value))) * Double(UInt32.max))
            exrAppendU32(&out, u)
        }
    }

    private func exrCompressChunk(_ raw: [UInt8], compression: UInt8, width: Int, lines: Int, channelTypes: [Int32]) -> [UInt8] {
        switch compression {
        case 0: return raw
        case 1: return exrCompressRLE(raw)
        case 2, 3:
            let z = exrDeflateZlib(exrReorderAndPredict(raw))
            return z.count < raw.count ? z : raw
        case 5: return exrPackPXR24(raw, width: width, lines: lines, channelTypes: channelTypes)
        default: return raw
        }
    }

    private func exrChannelsAttr(_ specs: [(String, Int32)]) -> [UInt8] {
        var out: [UInt8] = []
        for (name, pt) in specs {
            out.append(contentsOf: name.utf8)
            out.append(0)
            exrAppendI32(&out, pt)
            out.append(contentsOf: [0, 0, 0, 0])
            exrAppendI32(&out, 1)
            exrAppendI32(&out, 1)
        }
        out.append(0)
        return out
    }

    private func exrBoxAttr(_ x0: Int32, _ y0: Int32, _ x1: Int32, _ y1: Int32) -> [UInt8] {
        var out: [UInt8] = []
        exrAppendI32(&out, x0)
        exrAppendI32(&out, y0)
        exrAppendI32(&out, x1)
        exrAppendI32(&out, y1)
        return out
    }

    private func makeOpenEXR(width: Int, height: Int, compression: UInt8, pixelType: Int32 = 1, alpha: Float? = nil,
                             lineOrder: UInt8 = 0, dataOrigin: (Int, Int) = (0, 0), displayWindow: (Int, Int, Int, Int)? = nil,
                             longNames: Bool = false) -> Data {
        let specs: [(String, Int32)] = alpha != nil ? [("A", pixelType), ("B", pixelType), ("G", pixelType), ("R", pixelType)] : [("B", pixelType), ("G", pixelType), ("R", pixelType)]
        let types = specs.map(\.1)
        var out: [UInt8] = []
        exrAppendU32(&out, 20_000_630)
        exrAppendU32(&out, longNames ? 0x402 : 0x002)
        exrAppendAttr(&out, name: "channels", type: "chlist", payload: exrChannelsAttr(specs))
        exrAppendAttr(&out, name: "compression", type: "compression", payload: [compression])
        let dw = (Int32(dataOrigin.0), Int32(dataOrigin.1), Int32(dataOrigin.0 + width - 1), Int32(dataOrigin.1 + height - 1))
        let disp = displayWindow.map { (Int32($0.0), Int32($0.1), Int32($0.2), Int32($0.3)) } ?? dw
        exrAppendAttr(&out, name: "dataWindow", type: "box2i", payload: exrBoxAttr(dw.0, dw.1, dw.2, dw.3))
        exrAppendAttr(&out, name: "displayWindow", type: "box2i", payload: exrBoxAttr(disp.0, disp.1, disp.2, disp.3))
        exrAppendAttr(&out, name: "lineOrder", type: "lineOrder", payload: [lineOrder])
        if longNames {
            exrAppendAttr(&out, name: String(repeating: "a", count: 40), type: "string", payload: [65])
        }
        out.append(0)
        let linesPerBlock = (compression == 3 || compression == 5) ? 16 : 1
        let chunkCount = (height + linesPerBlock - 1) / linesPerBlock
        var chunks: [(Int32, [UInt8])] = []
        for b in 0 ..< chunkCount {
            let y0 = b * linesPerBlock
            let lines = min(linesPerBlock, height - y0)
            var raw: [UInt8] = []
            for ly in 0 ..< lines {
                let y = y0 + ly
                let top = y < height / 2
                for (name, pt) in specs {
                    for x in 0 ..< width {
                        let left = x < width / 2
                        let a = alpha ?? 1.0
                        let value: Float
                        switch name {
                        case "A": value = a
                        case "R": value = (top ? (left ? 1 : 0) : (left ? 0 : 1)) * a
                        case "G": value = (top ? (left ? 0 : 1) : (left ? 0 : 1)) * a
                        case "B": value = (top ? 0 : 1) * a
                        default: value = 0
                        }
                        exrEncodeSample(&raw, value, pixelType: pt)
                    }
                }
            }
            chunks.append((Int32(dataOrigin.1 + y0), exrCompressChunk(raw, compression: compression, width: width, lines: lines, channelTypes: types)))
        }
        let ordered = lineOrder == 1 ? Array(chunks.reversed()) : chunks
        var cursor = UInt64(out.count + ordered.count * 8)
        for (_, payload) in ordered {
            exrAppendU64(&out, cursor)
            cursor += UInt64(8 + payload.count)
        }
        for (y, payload) in ordered {
            exrAppendI32(&out, y)
            exrAppendI32(&out, Int32(payload.count))
            out.append(contentsOf: payload)
        }
        return Data(out)
    }

    private func makeOpenEXRGray(width: Int, height: Int, yValue: Float, alpha: Float?) -> Data {
        let specs: [(String, Int32)] = alpha != nil ? [("A", 2), ("Y", 2)] : [("Y", 2)]
        var out: [UInt8] = []
        exrAppendU32(&out, 20_000_630)
        exrAppendU32(&out, 2)
        exrAppendAttr(&out, name: "channels", type: "chlist", payload: exrChannelsAttr(specs))
        exrAppendAttr(&out, name: "compression", type: "compression", payload: [2])
        exrAppendAttr(&out, name: "dataWindow", type: "box2i", payload: exrBoxAttr(0, 0, Int32(width - 1), Int32(height - 1)))
        exrAppendAttr(&out, name: "displayWindow", type: "box2i", payload: exrBoxAttr(0, 0, Int32(width - 1), Int32(height - 1)))
        exrAppendAttr(&out, name: "lineOrder", type: "lineOrder", payload: [0])
        out.append(0)
        var chunks: [[UInt8]] = []
        for _ in 0 ..< height {
            var raw: [UInt8] = []
            for (name, _) in specs {
                for _ in 0 ..< width {
                    exrEncodeSample(&raw, name == "A" ? (alpha ?? 1.0) : yValue, pixelType: 2)
                }
            }
            chunks.append(exrCompressChunk(raw, compression: 2, width: width, lines: 1, channelTypes: specs.map(\.1)))
        }
        var cursor = UInt64(out.count + chunks.count * 8)
        for payload in chunks {
            exrAppendU64(&out, cursor)
            cursor += UInt64(8 + payload.count)
        }
        for (y, payload) in chunks.enumerated() {
            exrAppendI32(&out, Int32(y))
            exrAppendI32(&out, Int32(payload.count))
            out.append(contentsOf: payload)
        }
        return Data(out)
    }

    private func makeOpenEXRSpecialHalfs() -> Data {
        let specs: [(String, Int32)] = [("B", 1), ("G", 1), ("R", 1)]
        let values: [UInt16] = [0x7e00, 0xfc00, 0x7c00, 0x4500]
        var out: [UInt8] = []
        exrAppendU32(&out, 20_000_630)
        exrAppendU32(&out, 2)
        exrAppendAttr(&out, name: "channels", type: "chlist", payload: exrChannelsAttr(specs))
        exrAppendAttr(&out, name: "compression", type: "compression", payload: [0])
        exrAppendAttr(&out, name: "dataWindow", type: "box2i", payload: exrBoxAttr(0, 0, 3, 0))
        exrAppendAttr(&out, name: "displayWindow", type: "box2i", payload: exrBoxAttr(0, 0, 3, 0))
        exrAppendAttr(&out, name: "lineOrder", type: "lineOrder", payload: [0])
        out.append(0)
        exrAppendU64(&out, UInt64(out.count + 8))
        var raw: [UInt8] = []
        for _ in 0 ..< 3 {
            for h in values {
                raw.append(UInt8(truncatingIfNeeded: h))
                raw.append(UInt8(truncatingIfNeeded: h >> 8))
            }
        }
        exrAppendI32(&out, 0)
        exrAppendI32(&out, Int32(raw.count))
        out.append(contentsOf: raw)
        return Data(out)
    }

    private func makeOpenEXRTiled(width: Int, height: Int, tileWidth: Int, tileHeight: Int, compression: UInt8, levelMode: UInt8, roundingMode: UInt8) -> Data {
        let specs: [(String, Int32)] = [("B", 1), ("G", 1), ("R", 1)]
        var out: [UInt8] = []
        exrAppendU32(&out, 20_000_630)
        exrAppendU32(&out, 0x202)
        exrAppendAttr(&out, name: "channels", type: "chlist", payload: exrChannelsAttr(specs))
        exrAppendAttr(&out, name: "compression", type: "compression", payload: [compression])
        exrAppendAttr(&out, name: "dataWindow", type: "box2i", payload: exrBoxAttr(0, 0, Int32(width - 1), Int32(height - 1)))
        exrAppendAttr(&out, name: "displayWindow", type: "box2i", payload: exrBoxAttr(0, 0, Int32(width - 1), Int32(height - 1)))
        exrAppendAttr(&out, name: "lineOrder", type: "lineOrder", payload: [2])
        var tilePayload: [UInt8] = []
        exrAppendU32(&tilePayload, UInt32(tileWidth))
        exrAppendU32(&tilePayload, UInt32(tileHeight))
        tilePayload.append((roundingMode << 4) | levelMode)
        exrAppendAttr(&out, name: "tiles", type: "tiledesc", payload: tilePayload)
        out.append(0)
        var levelDims: [(Int, Int)] = [(width, height)]
        if levelMode == 1 {
            var s = max(width, height), l = 1
            while s > 1 {
                s = roundingMode == 0 ? (s >> 1) : ((s + 1) >> 1)
                let step = 1 << l
                let lw = roundingMode == 0 ? max(1, width >> l) : max(1, (width + step - 1) / step)
                let lh = roundingMode == 0 ? max(1, height >> l) : max(1, (height + step - 1) / step)
                levelDims.append((lw, lh))
                l += 1
            }
        }
        var tiles: [(Int32, Int32, Int32, Int32, [UInt8])] = []
        for (lvl, (lw, lh)) in levelDims.enumerated() {
            let nx = (lw + tileWidth - 1) / tileWidth
            let ny = (lh + tileHeight - 1) / tileHeight
            for dy in 0 ..< ny {
                for dx in 0 ..< nx {
                    let tw = min(tileWidth, lw - dx * tileWidth)
                    let th = min(tileHeight, lh - dy * tileHeight)
                    var raw: [UInt8] = []
                    for ly in 0 ..< th {
                        let y = dy * tileHeight + ly
                        let top = y < lh / 2
                        for (name, pt) in specs {
                            for lx in 0 ..< tw {
                                let x = dx * tileWidth + lx
                                let left = x < lw / 2
                                let value: Float
                                switch name {
                                case "R": value = top ? (left ? 1 : 0) : (left ? 0 : 1)
                                case "G": value = top ? (left ? 0 : 1) : (left ? 0 : 1)
                                case "B": value = top ? 0 : 1
                                default: value = 0
                                }
                                exrEncodeSample(&raw, value, pixelType: pt)
                            }
                        }
                    }
                    tiles.append((Int32(dx), Int32(dy), Int32(lvl), Int32(lvl), exrCompressChunk(raw, compression: compression, width: tw, lines: th, channelTypes: specs.map(\.1))))
                }
            }
        }
        var cursor = UInt64(out.count + tiles.count * 8)
        for (_, _, _, _, payload) in tiles {
            exrAppendU64(&out, cursor)
            cursor += UInt64(20 + payload.count)
        }
        for (dx, dy, lx, ly, payload) in tiles {
            exrAppendI32(&out, dx)
            exrAppendI32(&out, dy)
            exrAppendI32(&out, lx)
            exrAppendI32(&out, ly)
            exrAppendI32(&out, Int32(payload.count))
            out.append(contentsOf: payload)
        }
        return Data(out)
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

    func testNanoSVGIsUprightAndUsesTheRequestedCanvas() throws {
        let client = makeClient()
        let source = Data(#"<svg width="8" height="8"><path d="M0 0h8v2H0z"/></svg>"#.utf8)
        let compressed = try XCTUnwrap(Data(base64Encoded: "H4sIAAAAAAACA7MpLktXKM9MKcmwVbJQUshIzUzPKAEx7WwKEksyFFJslXwNFAwyLMqMPAyqlPTtbPSBOuwAHvlIFDcAAAA="))
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svgNano)
        options.size = CGSize(width: 8, height: 8)
        options.scale = 2
        for data in [source, compressed] {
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
        let files = [PictureSample.unsupportedTIFF, svg, Data("%PDF-1.7\n%%EOF".utf8),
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
}
