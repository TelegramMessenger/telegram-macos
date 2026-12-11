import XCTest
import IOSurface
@testable import ImageDecodeXPC

private final class ReplyService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    let surface: IOSurface?
    let pixels: Data?
    let metadata: NSDictionary
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []

    init(surface: IOSurface? = nil, pixels: Data?, metadata: NSDictionary) { self.surface = surface; self.pixels = pixels; self.metadata = metadata }
    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}
    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) { reply(surface, pixels, metadata) }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.resume()
        return true
    }

    func close() { lock.lock(); let connections = connections; lock.unlock(); connections.forEach { $0.invalidate() } }
}

final class ImageDecodeReplyTests: XCTestCase {
    private var metadata: [String: Any] {
        return ["width": 64, "height": 64, "count": 1, "orientation": 1, "pixelWidth": 64, "pixelHeight": 64, "rowBytes": 256, "type": "public.png", "properties": ["PixelWidth": Int.max, "PixelHeight": Int.max, "Orientation": Int.max]]
    }

    private func response(_ metadata: [String: Any], surface: IOSurface? = nil, pixels: Data?, options: ImageDecodeOptions = ImageDecodeOptions()) -> ImageDecodeResult? {
        let service = ReplyService(surface: surface, pixels: pixels, metadata: metadata as NSDictionary)
        let listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        defer { service.close(); listener.invalidate() }
        let endpoint = listener.endpoint
        let client = ImageDecodeClient(cachesResults: false) { NSXPCConnection(listenerEndpoint: endpoint) }
        let done = expectation(description: "adversarial reply checked")
        var result: ImageDecodeResult?
        client.decode(Data([1]), options: options) { result = $0; done.fulfill() }
        wait(for: [done], timeout: 5)
        withExtendedLifetime(client) {}
        return result
    }

    func testReplyDimensionsCannotExceedTheRequestedThumbnail() {
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256), options: ImageDecodeOptions(maxPixelSize: 16)))
    }

    func testReplyCannotSubstitutePixelsForProbeOrOmitRequestedPixels() {
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256), options: ImageDecodeOptions(probeOnly: true)))
        XCTAssertNil(response(metadata, pixels: nil))
    }

    func testDimensionalPropertiesUseValidatedValues() throws {
        let result = try XCTUnwrap(response(metadata, pixels: Data(count: 64 * 256)))
        XCTAssertEqual(result.properties["PixelWidth"] as? Int, 64)
        XCTAssertEqual(result.properties["PixelHeight"] as? Int, 64)
        XCTAssertEqual(result.properties["Orientation"] as? Int, 1)
    }

    func testAdversarialStrideDurationAndPropertiesAreRejected() {
        var metadata = self.metadata
        metadata["rowBytes"] = Int.max
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256)))
        metadata = self.metadata
        metadata["properties"] = ["duration": -1]
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256)))
        metadata["properties"] = ["{GIF}": ["DelayTime": Double.greatestFiniteMagnitude]]
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256)))
        metadata["properties"] = Array(repeating: 1, count: 10)
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256)))
        metadata["properties"] = ["large": Array(repeating: 1, count: 257)]
        XCTAssertNil(response(metadata, pixels: Data(count: 64 * 256)))
    }

    func testServiceValuesOnTheReplySurfaceAreNeverRead() throws {
        let surface = try XCTUnwrap(IOSurface(properties: [.width: 64, .height: 64, .bytesPerElement: 4, .bytesPerRow: 256, .pixelFormat: 0x42475241]))
        let hostile = Data(repeating: 0x41, count: 4096) as CFData
        IOSurfaceSetValue(surface, kIOSurfaceICCProfile, hostile)
        IOSurfaceSetValue(surface, kIOSurfaceColorSpace, hostile)
        IOSurfaceSetValue(surface, "IOSurfaceGammaLevel" as CFString, 4.0 as CFNumber)
        var metadata = self.metadata
        metadata.removeValue(forKey: "rowBytes")
        metadata.removeValue(forKey: "pixelWidth")
        metadata.removeValue(forKey: "pixelHeight")
        let result = try XCTUnwrap(response(metadata, surface: surface, pixels: nil))
        for key in [kIOSurfaceICCProfile, kIOSurfaceColorSpace, "IOSurfaceGammaLevel" as CFString] {
            XCTAssertNil(IOSurfaceCopyValue(surface, key))
        }
        let image = try XCTUnwrap(result.image)
        XCTAssertEqual(image.colorSpace?.name, CGColorSpace.sRGB)
        XCTAssertEqual(image.width, 64)
        XCTAssertEqual(image.height, 64)
    }
}
