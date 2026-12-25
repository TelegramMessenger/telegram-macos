import Foundation
import ImageDecodeXPC
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import XCTest

final class TruevisionTargaProcessTests: XCTestCase {
    #if os(Windows)
    private static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    private static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif

    private let backend = CountingBackend(programs: TruevisionTargaProcessTests.programs)

    private func makeClient() -> ImageDecodeClient {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }

    private func decode(_ client: ImageDecodeClient, _ data: Data, _ options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeOutcome {
        let done = expectation(description: "TGA answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: 6) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

    private func targa(_ pixels: [UInt8], width: Int = 3, height: Int = 2,
                       bits: UInt8 = 24, descriptor: UInt8 = 0x20, rle: Bool = false, grayscale: Bool = false,
                       id: [UInt8] = [], footer: Bool = true) -> Data {
        var header = [UInt8](repeating: 0, count: 18)
        header[0] = UInt8(id.count)
        header[2] = (grayscale ? 3 : 2) + (rle ? 8 : 0)
        header[12] = UInt8(truncatingIfNeeded: width)
        header[13] = UInt8(truncatingIfNeeded: width >> 8)
        header[14] = UInt8(truncatingIfNeeded: height)
        header[15] = UInt8(truncatingIfNeeded: height >> 8)
        header[16] = bits
        header[17] = descriptor
        let end = footer ? [UInt8](repeating: 0, count: 8) + Array("TRUEVISION-XFILE.\0".utf8) : []
        return Data(header + id + pixels + end)
    }

    func testTGAFileThroughConfinedHelper() throws {
        let client = makeClient()
        let red: [UInt8] = [0, 0, 255], green: [UInt8] = [0, 255, 0], blue: [UInt8] = [255, 0, 0]
        let white: [UInt8] = [255, 255, 255], black: [UInt8] = [0, 0, 0], yellow: [UInt8] = [0, 255, 255]
        let colors = [red, green, blue, white, black, yellow]
        let expected = Data(colors.flatMap { Array($0.reversed()) + [255] })
        for (descriptor, order) in [(0x20, [0, 1, 2, 3, 4, 5]), (0x30, [2, 1, 0, 5, 4, 3]),
                                    (0, [3, 4, 5, 0, 1, 2]), (0x10, [5, 4, 3, 2, 1, 0])] {
            let pixels = order.flatMap { colors[$0] }
            for footer in [true, false] {
                let data = targa(pixels, descriptor: UInt8(descriptor), id: [65, 66], footer: footer)
                let probe = try XCTUnwrap(decode(client, data, ImageDecodeOptions(probeOnly: true)).result)
                XCTAssertEqual(probe.typeIdentifier, "com.truevision.tga-image")
                XCTAssertEqual(probe.originalSize, CGSize(width: 3, height: 2))
                XCTAssertEqual(probe.frameCount, 1)
                XCTAssertNil(probe.raster)
                XCTAssertEqual(probe.orientation, 1)
                for transform in [true, false] {
                    var options = ImageDecodeOptions(thumbnail: false, transform: transform)
                    options.preserveSourceColorSpace = true
                    let image = try XCTUnwrap(decode(client, data, options).result?.raster)
                    XCTAssertEqual(image.pixels?.premultipliedRGBA, expected)
                    XCTAssertEqual(image.pixels?.colorSpace, PlatformColorSpace.sRGB)
                }
                let thumbnail = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 2)).result)
                XCTAssertEqual(thumbnail.originalSize, probe.originalSize)
                XCTAssertEqual([thumbnail.raster?.width, thumbnail.raster?.height], [2, 1])
            }
        }

        let rle = targa([2] + red + green + blue + [0x82] + white, rle: true)
        let rleImage = try XCTUnwrap(decode(client, rle).result?.raster)
        XCTAssertEqual(rleImage.pixels?.premultipliedRGBA, Data([red, green, blue, white, white, white].flatMap { Array($0.reversed()) + [255] }))
        let alpha = targa(red + [128] + green + [0] + blue + [255] + white + [64] + black + [17] + yellow + [255],
                          bits: 32, descriptor: 0x28)
        let translucent = try XCTUnwrap(decode(client, alpha).result?.raster)
        XCTAssertEqual(translucent.pixels?.premultipliedRGBA, Data([128, 0, 0, 128, 0, 0, 0, 0, 0, 0, 255, 255, 64, 64, 64, 64, 0, 0, 0, 17, 255, 255, 0, 255]))
        let unused = targa(red + [0] + green + [1], width: 2, height: 1, bits: 32)
        XCTAssertEqual(try XCTUnwrap(decode(client, unused).result?.raster).pixels?.premultipliedRGBA, Data([255, 0, 0, 255, 0, 255, 0, 255]))
        var color = ImageDecodeOptions()
        color.displayColorSpace = .displayP3
        let converted = try XCTUnwrap(decode(client, alpha, color).result?.raster)
        XCTAssertEqual(converted.pixels?.colorSpace, PlatformColorSpace.displayP3)
        XCTAssertEqual(converted.pixels?.premultipliedRGBA, translucent.pixels?.converted(to: .displayP3)?.premultipliedRGBA)
        XCTAssertEqual(backend.launches, 1)
    }

    private func rleRows(_ rows: [[[UInt8]]]) -> [UInt8] {
        var bytes: [UInt8] = []
        for row in rows {
            var start = 0
            while start < row.count {
                var run = 1
                while start + run < row.count && row[start] == row[start + run] { run += 1 }
                if run > 1 {
                    bytes += [UInt8(0x80 | (run - 1))] + row[start]
                    start += run
                } else {
                    var count = 1
                    while start + count < row.count {
                        let next = start + count
                        if next + 1 < row.count && row[next] == row[next + 1] { break }
                        count += 1
                    }
                    bytes += [UInt8(count - 1)] + row[start ..< start + count].flatMap { $0 }
                    start += count
                }
            }
        }
        return bytes
    }

    func testTGAGrayscaleAndPackedRGB555ThroughConfinedHelper() throws {
        let client = makeClient()
        let gray: [[UInt8]] = [[0, 0, 85, 255], [170, 255, 255, 85], [255, 170, 0, 0]]
        let alpha: [[UInt8]] = [[255, 255, 128, 64], [255, 0, 0, 255], [64, 255, 255, 255]]
        for withAlpha in [false, true] {
            let rows = gray.enumerated().map { y, row in
                row.enumerated().map { x, value in withAlpha ? [value, alpha[y][x]] : [value] }
            }
            let expected = Data(rows.flatMap { $0 }.flatMap { value -> [UInt8] in
                let a = withAlpha ? value[1] : 255
                let luma = UInt8((Int(value[0]) * Int(a) + 127) / 255)
                return [luma, luma, luma, a]
            })
            for rle in [false, true] {
                let pixels = rle ? rleRows(rows) : rows.flatMap { $0 }.flatMap { $0 }
                let data = targa(pixels, width: 4, height: 3, bits: withAlpha ? 16 : 8,
                                 descriptor: withAlpha ? 0x28 : 0x20, rle: rle, grayscale: true)
                let result = try XCTUnwrap(decode(client, data).result)
                XCTAssertEqual(result.typeIdentifier, "com.truevision.tga-image")
                XCTAssertEqual(result.originalSize, CGSize(width: 4, height: 3))
                XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA, expected)
                let small = try XCTUnwrap(decode(client, data, ImageDecodeOptions(maxPixelSize: 2)).result)
                XCTAssertEqual([small.raster?.width, small.raster?.height], [2, 1])
            }
        }

        let colors: [[UInt16]] = [[0x7c00, 0x7c00, 0x7c1f, 0x03ff], [0x7fff, 0x7fe0, 0x7fe0, 0x03e0], [0x03ff, 0, 0x001f, 0x001f]]
        let opaque = Data(colors.flatMap { $0 }.flatMap { value -> [UInt8] in
            let red = UInt8((Int(value) >> 10 & 31) * 255 / 31)
            let green = UInt8((Int(value) >> 5 & 31) * 255 / 31)
            let blue = UInt8((Int(value) & 31) * 255 / 31)
            return [red, green, blue, 255]
        })
        for rle in [false, true] {
            let rows = colors.enumerated().map { y, row in
                row.enumerated().map { x, value -> [UInt8] in
                    let stored = value | (alpha[y][x] >= 128 ? 0x8000 : 0)
                    return [UInt8(truncatingIfNeeded: stored), UInt8(stored >> 8)]
                }
            }
            let bytes = rle ? rleRows(rows) : rows.flatMap { $0 }.flatMap { $0 }
            let plain = targa(bytes, width: 4, height: 3, bits: 16, rle: rle)
            let result = try XCTUnwrap(decode(client, plain).result)
            XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA, opaque)
            var oneBit = [UInt8](opaque)
            for (index, a) in alpha.flatMap({ $0 }).enumerated() where a < 128 {
                oneBit.replaceSubrange(index * 4 ..< index * 4 + 4, with: [0, 0, 0, 0])
            }
            let translucent = targa(bytes, width: 4, height: 3, bits: 16, descriptor: 0x21, rle: rle)
            XCTAssertEqual(try XCTUnwrap(decode(client, translucent).result?.raster).pixels?.premultipliedRGBA, Data(oneBit))
        }
        XCTAssertEqual(backend.launches, 1)
    }

    func testTGARejectsDamagedAndAmbiguousFiles() throws {
        let client = makeClient(), valid = targa([UInt8](repeating: 42, count: 18))
        let legacy = targa([UInt8](repeating: 42, count: 18), footer: false)
        var damaged = (1 ..< legacy.count).map { Data(legacy.prefix($0)) }
        for (offset, value) in [(0, 255), (1, 1), (2, 3), (3, 1), (7, 24), (12, 0), (14, 0), (16, 8), (17, 0x40), (17, 0x21)] {
            var bytes = valid
            bytes[offset] = UInt8(value)
            damaged.append(bytes)
        }
        for index in legacy.count ..< valid.count where index != legacy.count {
            damaged.append(Data(valid.prefix(index)))
        }
        var badFooter = valid
        badFooter[legacy.count] = 1
        damaged += [badFooter, valid + Data([0]), legacy + Data([0]), targa([], width: 65535, height: 65535),
                    targa([0x86, 0, 0, 0], rle: true), targa([5, 0, 1, 2], rle: true),
                    targa([0x85, 0, 1], rle: true), targa([0x84, 0, 0, 0], rle: true)]
        for bytes in damaged {
            for options in [ImageDecodeOptions(), ImageDecodeOptions(probeOnly: true)] {
                guard case .terminalFailure = decode(client, bytes, options) else { return XCTFail("Accepted invalid TGA of \(bytes.count) bytes") }
            }
            XCTAssertFalse(client.isPayloadPoisoned(bytes))
        }
        for format in [ImageDecodeFormat.webP, .pluginPNG, .pluginJPEG] {
            XCTAssertNil(decode(client, valid, ImageDecodeOptions(format: format)).result)
        }
        XCTAssertNil(decode(client, valid, ImageDecodeOptions(frameIndex: 1)).result)
        XCTAssertNil(decode(client, valid, ImageDecodeOptions(incremental: true)).result)
        var gif = ImageDecodeOptions(), webP = ImageDecodeOptions()
        gif.gifSession = true
        webP.webPSession = true
        for options in [gif, webP] { XCTAssertNil(decode(client, valid, options).result) }
        XCTAssertNotNil(decode(client, valid).result?.raster)
        XCTAssertNotNil(decode(client, PictureSample.png).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }

    func testTGALockdownPersistsInTheHelper() throws {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        let client = ImageDecodeClient(cachesResults: false) { service }
        let data = targa([UInt8](repeating: 42, count: 18))
        XCTAssertNotNil(decode(client, data).result?.raster)
        let request = ImageDecodeRequest(data, options: ImageDecodeOptions(), restrictsFormats: true)
        let done = expectation(description: "TGA policy rejection")
        service.submit(ImageDecodeOperation.decode.id, message: request.message, timeout: 6, priority: .user) {
            defer { done.fulfill() }
            guard case .failure(.rejected(.unsupportedInput)) = $0 else { return XCTFail("Expected policy rejection") }
        }
        wait(for: [done], timeout: 10)
        XCTAssertNil(decode(client, data).result)
        XCTAssertNil(decode(client, data, ImageDecodeOptions(probeOnly: true)).result)
        XCTAssertNotNil(decode(client, PictureSample.png).result?.raster)
        XCTAssertEqual(backend.launches, 1)
    }
}
