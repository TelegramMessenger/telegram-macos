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

    private static let animatedPNG = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAACGFjVEwAAAAEAAAAApLDB/wAAAAaZmNUTAAAAAAAAAADAAAAAQAAAAAAAAAAAAIAAAAAZPzJJwAAAA5JREFUeJxj+M/A8B+GASbmBfthLF8IAAAAGmZjVEwAAAABAAAAAQAAAAEAAAABAAAAAAADAGQCAAo90gwAAAARZmRBVAAAAAJ4nGNg+M/wHwAEAQH/YufpnAAAABpmY1RMAAAAAwAAAAEAAAABAAAAAAAAAAAABABkAQHIL2FgAAAAEWZkQVQAAAAEeJxjYGD43wAAAoMBgKh1HcwAAAAaZmNUTAAAAAUAAAABAAAAAQAAAAIAAAAAAAUAZAAALvWCvAAAAAlmZEFUAAAABnicY2AA6g78ugAAAApmZEFUAAAABwIAAAUAAfHsNVEAAAAASUVORK5CYII=")!

    func testAnimatedPNGFramesThroughTheHelper() throws {
        let client = makeClient()
        let poster = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAABCAYAAAAb4BS0AAAACGFjVEwAAAAEAAAAApLDB/wAAAAOSURBVHicY2Bg+P8fhgEg7AX7Pp60KQAAABpmY1RMAAAAAAAAAAMAAAABAAAAAAAAAAAAAgAAAABk/MknAAAAEmZkQVQAAAABeJxj+M/A8B+GASbmBftZm/BHAAAAGmZjVEwAAAACAAAAAQAAAAEAAAABAAAAAAADAGQCAHzY6zEAAAARZmRBVAAAAAN4nGNg+M/wHwAEAQH//+gI6gAAABpmY1RMAAAABAAAAAEAAAABAAAAAAAAAAAABABkAQG+lvnOAAAAEWZkQVQAAAAFeJxjYGD43wAAAoMBgDV6/LoAAAAaZmNUTAAAAAYAAAABAAAAAQAAAAIAAAAAAAUAZAAAWBC7gQAAAAlmZEFUAAAAB3icY2AAIVIvHwAAAApmZEFUAAAACAIAAAUAAQekRbgAAAAASUVORK5CYII="))
        let clear: [UInt8] = [0, 0, 0, 0], r = Self.red
        let rows: [[[UInt8]]] = [[r, r, r], [r, Self.green, r], [[127, 0, 128, 255], r, r], [clear, r, clear]]
        for file in [Self.animatedPNG, poster] {
            for index in [3, 0, 2, 1, 3] {
                let options = ImageDecodeOptions(frameIndex: index, thumbnail: false)
                let result = try XCTUnwrap(decode(client, file, options).result)
                XCTAssertEqual(result.typeIdentifier, "public.png")
                XCTAssertEqual(result.frameCount, 4)
                XCTAssertEqual(result.originalSize, CGSize(width: 3, height: 1))
                XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA, Data(rows[index].joined()))
                let png = try XCTUnwrap(result.properties["{PNG}"] as? [String: Any])
                XCTAssertEqual((png["UnclampedDelayTime"] as? NSNumber)?.doubleValue, Double(index + 2) / 100)
            }
        }
        var thumb = ImageDecodeOptions(maxPixelSize: 2, frameIndex: 2)
        thumb.displayColorSpace = .displayP3
        let small = try XCTUnwrap(decode(client, poster, thumb).result?.raster)
        XCTAssertEqual([small.width, small.height], [2, 1])
        XCTAssertEqual(small.pixels?.colorSpace, PlatformColorSpace.displayP3)
        let last = try pixel(small, 1, 0)
        XCTAssertTrue(zip(last, [234, 51, 35, 255]).allSatisfy { abs(Int($0) - $1) <= 3 })
        XCTAssertEqual(backend.launches, 1)
    }

    func testAnimatedPNGUsesTheSourceProfile() throws {
        let client = makeClient(), source: [UInt8] = [230, 120, 60, 255]
        func word(_ n: UInt32) -> [UInt8] { [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: n >> $0) } }
        func chunk(_ name: String, _ bytes: [UInt8]) -> [UInt8] {
            let body = Array(name.utf8) + bytes
            var crc = PlatformCRC32()
            crc.update(body)
            return word(UInt32(bytes.count)) + body + word(crc.value)
        }
        let plain = try plainPNG(1, source)
        func tagged(_ profile: [UInt8]) -> Data {
            var file = plain
            file.insert(contentsOf: chunk("iCCP", [80, 51, 0, 0] + profile), at: 33)
            return file
        }
        var compressor = PlatformDeflate()
        compressor.write(Array(try XCTUnwrap(PlatformColorSpace.displayP3.portableProfile)))
        compressor.finish()
        let profile = compressor.takeOutput()
        var animated = tagged(profile)
        let expected = try XCTUnwrap(decode(client, animated).result?.raster?.pixels?.premultipliedRGBA)
        XCTAssertNotEqual(expected, Data(source))
        let control = chunk("acTL", word(1) + word(0))
        let frame = chunk("fcTL", word(0) + word(1) + word(1) + [UInt8](repeating: 0, count: 14))
        animated.insert(contentsOf: control + frame, at: 33)
        let result = try XCTUnwrap(decode(client, animated).result)
        XCTAssertNotNil(result.properties["{PNG}"])
        XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA, expected)
        for bytes in [[1, 2, 3], profile + [0]] {
            var broken = tagged(bytes)
            broken.insert(contentsOf: control + frame, at: 33)
            XCTAssertNotNil(decode(client, broken, ImageDecodeOptions(probeOnly: true)).result?.properties["{PNG}"])
            XCTAssertNil(decode(client, broken).result)
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAnimatedPNGStartsClearWithoutItsPoster() throws {
        let client = makeClient()
        let rgb = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAACGFjVEwAAAACAAAAAYSKo+YAAAAPSURBVHicY2Bg+A9GYAoAF/YD/X7rN/MAAAAaZmNUTAAAAAAAAAABAAAAAQAAAAEAAAABAAEABAAANxjJrgAAABBmZEFUAAAAAXicY/jPwAAAAwEBABQC0TkAAAAaZmNUTAAAAAIAAAABAAAAAQAAAAAAAAAAAAEABAAAvXfOMwAAABBmZEFUAAAAA3icY2D4zwAAAgIBAMapd+UAAAAASUVORK5CYII="))
        let indexed = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAMAAABFaP0WAAAACGFjVEwAAAACAAAAAYSKo+YAAAAJUExURQAA//8AAAD/AGa19U4AAAADdFJOU/+A/1Jvh/UAAAALSURBVHicY2AAAQAABgAB/oxnyAAAABpmY1RMAAAAAAAAAAEAAAABAAAAAQAAAAEAAQAEAAA3GMmuAAAADmZkQVQAAAABeJxjYAQAAAMAAqAI8DsAAAAaZmNUTAAAAAIAAAABAAAAAQAAAAAAAAAAAAEABAAAvXfOMwAAAA5mZEFUAAAAA3icY2ACAAAEAANcdYz0AAAAAElFTkSuQmCC"))
        var noPalette = indexed
        let palette = try XCTUnwrap(indexed.range(of: Data("PLTE".utf8))?.lowerBound)
        noPalette.removeSubrange(palette - 4 ..< palette + 8 + Int(indexed[palette - 1]))
        XCTAssertNil(decode(client, noPalette, ImageDecodeOptions(frameIndex: 1, probeOnly: true)).result)
        for file in [rgb, indexed] {
            let red: [UInt8] = file == rgb ? Self.red : [128, 0, 0, 128]
            for probe in [true, false] {
                let result = try XCTUnwrap(decode(client, file, ImageDecodeOptions(probeOnly: probe)).result)
                XCTAssertEqual(result.frameCount, 2)
                let png = try XCTUnwrap(result.properties["{PNG}"] as? [String: Any])
                XCTAssertEqual((png["UnclampedDelayTime"] as? NSNumber)?.doubleValue, 0.25)
                if probe { XCTAssertNil(result.raster) } else {
                    XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA, Data(count: 12) + Data(red))
                }
            }
            let second = try XCTUnwrap(decode(client, file, ImageDecodeOptions(frameIndex: 1)).result?.raster)
            XCTAssertEqual(second.pixels?.premultipliedRGBA, Data(Self.green) + Data(count: 8) + Data(red))
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testAnimatedPNGChecksTheTableBeforeReadingPixels() throws {
        let client = makeClient(), file = Self.animatedPNG
        func changed(_ chunk: String, _ offset: Int, _ value: UInt8, repair: Bool = true) throws -> Data {
            var bytes = file
            let start = try XCTUnwrap(bytes.range(of: Data(chunk.utf8))?.lowerBound)
            let end = start + 4 + Int(bytes[start - 1])
            bytes[start + 4 + offset] = value
            if repair {
                var crc = PlatformCRC32()
                crc.update(Array(bytes[start ..< end]))
                for i in 0 ..< 4 { bytes[end + i] = UInt8(truncatingIfNeeded: crc.value >> (24 - 8 * i)) }
            }
            return bytes
        }
        let second = ImageDecodeOptions(frameIndex: 1)
        var reversed = file
        let control = file.subdata(in: 33 ..< 53)
        reversed.removeSubrange(33 ..< 53)
        reversed.insert(contentsOf: control, at: 71)
        XCTAssertEqual(decode(client, reversed, second).result?.frameCount, 4)
        var earlyEnd = file
        let image = try XCTUnwrap(file.range(of: Data("IDAT".utf8))?.lowerBound)
        earlyEnd.insert(contentsOf: file.suffix(12), at: image - 4)
        XCTAssertNil(decode(client, earlyEnd, ImageDecodeOptions(probeOnly: true)).result)
        let damaged = try [changed("fcTL", 3, 1), changed("fcTL", 15, 1), changed("acTL", 3, 3), changed("acTL", 4, 128),
                           changed("fcTL", 21, 3, repair: false), Data(file.dropLast(1))]
        for bytes in damaged {
            XCTAssertNil(decode(client, bytes, second).result)
            XCTAssertFalse(client.isPayloadPoisoned(bytes))
        }
        let fallback = try XCTUnwrap(decode(client, damaged[0], ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertEqual(fallback.frameCount, 1)
        XCTAssertNil(fallback.properties["{PNG}"])
        let incremental = try XCTUnwrap(decode(client, file, ImageDecodeOptions(incremental: true, probeOnly: true)).result)
        XCTAssertEqual(incremental.frameCount, 1)
        XCTAssertNil(incremental.properties["{PNG}"])
        XCTAssertNil(decode(client, file, ImageDecodeOptions(frameIndex: 1, incremental: true)).result)
        var session = ImageDecodeOptions()
        session.gifSession = true
        XCTAssertNil(decode(client, file, session).result)
        session.gifSession = false
        session.webPSession = true
        XCTAssertNil(decode(client, file, session).result)
        XCTAssertNil(decode(client, file, ImageDecodeOptions(format: .webP)).result)
        let broken = try changed("fdAT", 4, 0)
        let probe = try XCTUnwrap(decode(client, broken, ImageDecodeOptions(frameIndex: 1, probeOnly: true)).result)
        XCTAssertEqual(probe.frameCount, 4)
        XCTAssertNil(probe.raster)
        XCTAssertNil(decode(client, broken, second).result)
        XCTAssertNil(decode(client, file, ImageDecodeOptions(frameIndex: 4)).result)
        for repair in [false, true] {
            let tooMany = try changed("acTL", 2, 16, repair: repair)
            for only in [false, true] { XCTAssertNil(decode(client, tooMany, ImageDecodeOptions(probeOnly: only)).result) }
        }
        for only in [false, true] {
            let plugin = ImageDecodeOptions(maxPixelSize: 1024, probeOnly: only, format: .pluginPNG)
            XCTAssertNotNil(decode(client, PictureSample.png, plugin).result)
            XCTAssertNil(decode(client, file, plugin).result)
        }
        XCTAssertNotNil(decode(client, file, second).result?.raster)
        XCTAssertEqual(backend.launches, 1)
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
