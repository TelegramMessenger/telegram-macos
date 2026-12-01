import XCTest
import AppKit
import IOSurface
import SwiftSignalKit
import ImageDecodeXPC
import ProductionAdapter

private final class PreparedPixelService: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    private var requests: [NSDictionary] = []

    var options: [NSDictionary] {
        lock.lock()
        defer { lock.unlock() }
        return requests
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        lock.lock()
        connections.append(connection)
        lock.unlock()
        connection.resume()
        return true
    }

    func close() {
        lock.lock()
        let connections = self.connections
        self.connections = []
        lock.unlock()
        connections.forEach { $0.invalidate() }
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func setVisibleConsumer(_ visible: Bool) {}
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        lock.lock()
        requests.append(options)
        lock.unlock()
        let side = data.first == 0 ? 320 : 64
        let height = side == 320 ? 240 : 64
        let row = ImageDecodeLimits.bytesPerRow(width: side)
        var pixels = Data(count: row * height)
        pixels.withUnsafeMutableBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for y in 0 ..< height {
                for x in 0 ..< side {
                    bytes[y * row + x * 4] = 40
                    bytes[y * row + x * 4 + 1] = 120
                    bytes[y * row + x * 4 + 2] = 200
                    bytes[y * row + x * 4 + 3] = 255
                }
            }
        }
        reply(nil, pixels, ["width": side, "height": height, "count": 1, "orientation": 1, "pixelWidth": side, "pixelHeight": height, "rowBytes": row, "properties": [:]])
    }
}

final class ProductionAdapterTests: XCTestCase {
    func testProductionThumbnailsAndAvatarsRenderBeforeReadiness() throws {
        for space in [CGColorSpace(name: CGColorSpace.sRGB)!, CGColorSpace(name: CGColorSpace.displayP3)!] {
            let service = PreparedPixelService()
            let listener = NSXPCListener.anonymous()
            listener.delegate = service
            listener.resume()
            let endpoint = listener.endpoint
            let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
            CurrentProductionAdapter.configure(client: client, screenColorSpace: space, backingScale: 2)
            let completed = expectation(description: "prepared and rendered")
            completed.expectedFulfillmentCount = 60
            var subscriptions: [Disposable] = []
            let lock = NSLock()
            var images: [Int: CGImage] = [:]
            for index in 0 ..< 60 {
                let receive: (CGImage?) -> Void = { image in
                    XCTAssertFalse(Thread.isMainThread)
                    if let image {
                        CurrentProductionAdapter.validateOutput(image)
                        lock.lock()
                        images[index] = image
                        lock.unlock()
                    }
                    completed.fulfill()
                }
                let data = Data([index < 30 ? 0 : 1, UInt8(index)])
                if index < 30 {
                    subscriptions.append(CurrentProductionAdapter.thumbnail(data: data, width: 320, height: 240, completion: receive))
                } else {
                    subscriptions.append(CurrentProductionAdapter.avatar(data: data, side: 64, completion: receive))
                }
            }
            wait(for: [completed], timeout: 20)
            subscriptions.forEach { $0.dispose() }
            XCTAssertEqual(images.count, 60)
            XCTAssertEqual(service.options.count, 60, "preparation must make exactly one service request per image")
            for request in service.options {
                XCTAssertNil(request["colorSpace"])
                XCTAssertTrue([64, 320].contains(request["maximum"] as? Int ?? 0))
                XCTAssertEqual(request["transform"] as? Bool, false)
            }
            for (index, image) in images {
                XCTAssertEqual(image.width, index < 30 ? 320 : 64)
                XCTAssertEqual(image.height, index < 30 ? 240 : 64)
                XCTAssertTrue(image.shouldInterpolate)
                let bytes = try XCTUnwrap(image.dataProvider?.data) as Data
                XCTAssertEqual(bytes[3], index < 30 ? 255 : 0)
                XCTAssertEqual(bytes[(image.height / 2) * image.bytesPerRow + (image.width / 2) * 4 + 3], 255)
                XCTAssertTrue(CFEqual(try XCTUnwrap(image.colorSpace), space))
            }
            service.close()
            listener.invalidate()
        }
    }
}
