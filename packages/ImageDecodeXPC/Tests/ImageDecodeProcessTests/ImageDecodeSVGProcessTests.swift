import Foundation
import ImageDecodeXPC
import IsolatedProcess
import IsolatedServiceChecks
import PlatformServices
import Svg
import XCTest

private final class ImageDecodeSVGBackend: IsolatedBackend {
    private let lock = NSLock()
    private var count = 0

    var launches: Int { lock.withLock { count } }

    func launch(_ helper: IsolatedHelper, events: @escaping (IsolatedConnectionEvent) -> Void) throws -> IsolatedConnection {
        let connection = try ProcessIsolatedBackend(directory: ImageDecodeSVGProcessTests.programs).launch(helper, events: events)
        lock.withLock { count += 1 }
        return connection
    }
}

final class ImageDecodeSVGProcessTests: XCTestCase {
    #if os(Windows)
    fileprivate static let programs = try! IsolatedHelperFolder.make([IsolatedHelper.imageDecode.name: IsolatedHelper.imageDecode.name])

    override class func tearDown() { IsolatedHelperFolder.remove(programs) }
    #else
    fileprivate static let programs = URL(fileURLWithPath: CommandLine.arguments[0]).deletingLastPathComponent()
    #endif
    private let backend = ImageDecodeSVGBackend()

    private func client() -> ImageDecodeClient {
        let service = Platform.headless(isolatedHelpers: backend).isolatedService(.imageDecode)
        return ImageDecodeClient(cachesResults: false) { service }
    }

    private func decode(_ client: ImageDecodeClient, _ data: Data, _ options: ImageDecodeOptions) -> ImageDecodeOutcome {
        let done = expectation(description: "answer")
        var outcome = ImageDecodeOutcome.unavailable
        let task = client.decodeWithStatus(data, options: options, timeout: 6) {
            outcome = $0
            done.fulfill()
        }
        wait(for: [done], timeout: 30)
        return withExtendedLifetime(task) { outcome }
    }

    private var svg: Data {
        Data("<svg width=\"8\" height=\"8\"><rect width=\"8\" height=\"8\" fill=\"#ff0000\"/></svg>".utf8)
    }

    private func pixel(_ raster: PlatformImage, _ x: Int, _ y: Int) throws -> [UInt8] {
        let pixels = try XCTUnwrap(raster.pixels?.premultipliedRGBA)
        let index = (y * raster.width + x) * 4
        return Array(pixels[index ..< index + 4])
    }

    func testSVGComesThroughTheIsolatedProcess() throws {
        let options = ImageDecodeOptions(maxPixelSize: 64, format: .svg)
        var configured = options
        configured.size = CGSize(width: 8, height: 8)
        configured.scale = 2
        configured.opaque = true
        configured.backgroundRGBA = [0, 0, 1, 1]
        configured.foregroundRGBA = [1, 0, 0, 1]
        guard case let .success(result) = decode(client(), svg, configured) else { return XCTFail("svg was refused") }
        XCTAssertEqual(result.typeIdentifier, "public.svg-image")
        XCTAssertEqual(result.originalSize, CGSize(width: 16, height: 16))
        XCTAssertEqual([result.raster?.width, result.raster?.height], [16, 16])
        XCTAssertEqual(try pixel(XCTUnwrap(result.raster), 8, 8), [255, 0, 0, 255])
        XCTAssertEqual(try pixel(XCTUnwrap(result.raster), 0, 0), [255, 0, 0, 255])
        XCTAssertEqual(result.raster?.pixels?.premultipliedRGBA.count, 16 * 16 * 4)
        var probeOptions = configured
        probeOptions.probeOnly = true
        guard case let .success(probe) = decode(client(), svg, probeOptions) else { return XCTFail("svg probe was refused") }
        XCTAssertNil(probe.raster)
        XCTAssertEqual(probe.originalSize, CGSize(width: 16, height: 16))
        var downscaled = configured
        downscaled.size = CGSize(width: 100, height: 100)
        downscaled.scale = 1
        downscaled.maxPixelSize = 64
        guard case let .success(small) = decode(client(), Data("<svg width=\"100\" height=\"100\"><rect width=\"100\" height=\"100\" fill=\"#ff0000\"/></svg>".utf8), downscaled) else { return XCTFail("svg downscale was refused") }
        XCTAssertEqual(small.originalSize, CGSize(width: 100, height: 100))
        XCTAssertEqual([small.raster?.width, small.raster?.height], [64, 64])
        XCTAssertEqual(try pixel(XCTUnwrap(small.raster), 32, 32), [255, 0, 0, 255])
        var transparent = configured
        transparent.opaque = false
        transparent.backgroundRGBA = [0, 0, 0, 0]
        guard case let .success(alpha) = decode(client(), Data("<svg width=\"8\" height=\"8\"><rect width=\"4\" height=\"8\" fill=\"#ff000080\"/></svg>".utf8), transparent) else { return XCTFail("transparent svg was refused") }
        XCTAssertEqual(try pixel(XCTUnwrap(alpha.raster), 15, 15)[3], 0)
        XCTAssertFalse(alpha.raster == nil)
    }

    func testSVGConvertsToDisplayP3() throws {
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svg)
        options.size = CGSize(width: 8, height: 8)
        options.displayColorSpace = .displayP3
        options.foregroundRGBA = [1, 0, 0, 1]
        let data = Data("<svg width=\"8\" height=\"8\"><rect width=\"8\" height=\"8\" fill=\"#ff0000\"/></svg>".utf8)
        let result = try XCTUnwrap(decode(client(), data, options).result)
        let raster = try XCTUnwrap(result.raster)
        XCTAssertEqual(raster.pixels?.colorSpace, PlatformColorSpace.displayP3)
        XCTAssertEqual(raster.pixels?.premultipliedRGBA.count, 8 * 8 * 4)
        let found = try pixel(raster, 4, 4), expected: [UInt8] = [234, 51, 35, 255]
        XCTAssertTrue(zip(found, expected).allSatisfy { abs(Int($0) - Int($1)) <= 3 }, "\(found)")
    }

    func testPreparedSVGComesThroughTheIsolatedProcess() throws {
        let prepared = try XCTUnwrap(prepareSvgImage(svg))
        var options = ImageDecodeOptions(maxPixelSize: 64, format: .svgPrepared)
        options.size = CGSize(width: 8, height: 8)
        options.scale = 2
        guard case let .success(result) = decode(client(), prepared, options) else { return XCTFail("prepared svg was refused") }
        XCTAssertEqual(result.typeIdentifier, "public.svg-image")
        XCTAssertEqual([result.raster?.width, result.raster?.height], [16, 16])
        XCTAssertEqual(try pixel(XCTUnwrap(result.raster), 8, 8), [255, 255, 255, 255])
    }

    func testSVGSlotsPropertiesRoundTripThroughTheIsolatedProcess() throws {
        let data = Data("<svg width=\"100\" height=\"100\"><g id=\"GiftPatterns\"><rect x=\"10\" y=\"10\" width=\"20\" height=\"20\" fill=\"#ff00ff\"/></g></svg>".utf8)
        var options = ImageDecodeOptions(maxPixelSize: 100, format: .svgSlots)
        options.size = CGSize(width: 100, height: 100)
        guard case let .success(result) = decode(client(), data, options) else { return XCTFail("svg slots were refused") }
        XCTAssertEqual(result.typeIdentifier, "public.svg-image")
        XCTAssertNil(result.raster)
        let slots = try XCTUnwrap(result.properties["slots"] as? [[String: Any]])
        XCTAssertEqual((result.properties["version"] as? NSNumber)?.intValue, 1)
        XCTAssertEqual(slots.count, 1)
        XCTAssertEqual((slots[0]["i"] as? NSNumber)?.intValue, 0)
        let pixel = try XCTUnwrap(slots[0]["pixel"] as? [String: Any])
        XCTAssertEqual((pixel["x"] as? NSNumber)?.doubleValue, 10)
        XCTAssertEqual((pixel["y"] as? NSNumber)?.doubleValue, 70)
        XCTAssertEqual((pixel["w"] as? NSNumber)?.doubleValue, 20)
        XCTAssertEqual((pixel["h"] as? NSNumber)?.doubleValue, 20)
        let imageSize = try XCTUnwrap(result.properties["imageSize"] as? [String: Any])
        XCTAssertEqual((imageSize["w"] as? NSNumber)?.doubleValue, 100)
        XCTAssertEqual((imageSize["h"] as? NSNumber)?.doubleValue, 100)
        XCTAssertEqual((result.properties["scale"] as? NSNumber)?.doubleValue, 1)
        let offset = try XCTUnwrap(result.properties["offset"] as? [String: Any])
        XCTAssertEqual((offset["x"] as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((offset["y"] as? NSNumber)?.doubleValue, 0)
    }

    func testInvalidSVGInputsAreRejectedAndTheHelperStaysAlive() throws {
        let client = client()
        let options = ImageDecodeOptions(maxPixelSize: 64, format: .svg)
        for data in [Data("<!DOCTYPE svg><svg/>".utf8), Data([60, 0, 62]), Data("<?xml version=\"1.0\" encoding=\"utf-16\"?><svg/>".utf8)] {
            guard case .terminalFailure = decode(client, data, options) else { return XCTFail("invalid svg was accepted") }
            XCTAssertFalse(client.isPayloadPoisoned(data))
        }
        var prepared = options
        prepared.format = .svgPrepared
        let invalidPrepared = Data([0, 1, 2, 3])
        guard case .terminalFailure = decode(client, invalidPrepared, prepared) else { return XCTFail("invalid prepared svg was accepted") }
        XCTAssertFalse(client.isPayloadPoisoned(invalidPrepared))
        let oversized = Data(repeating: 60, count: 16 * 1024 * 1024 + 1)
        guard case .terminalFailure = decode(client, oversized, options) else { return XCTFail("oversized svg was accepted") }
        XCTAssertFalse(client.isPayloadPoisoned(oversized))
        var oversizedOutput = options
        oversizedOutput.size = CGSize(width: 8193, height: 1)
        guard case .terminalFailure = decode(client, svg, oversizedOutput) else { return XCTFail("oversized output was accepted") }
        var invalidScale = options
        invalidScale.scale = 5
        guard case .terminalFailure = decode(client, svg, invalidScale) else { return XCTFail("invalid svg scale was accepted") }
        XCTAssertEqual(backend.launches, 1)
    }

    func testSVGNanoRemainsRejected() throws {
        let options = ImageDecodeOptions(maxPixelSize: 64, format: .svgNano)
        guard case .terminalFailure = decode(client(), svg, options) else { return XCTFail("svgNano was accepted") }
    }
}
