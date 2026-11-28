import XCTest
import AppKit
import ImageIO
import IOSurface
@testable import ImageDecodeXPC
@testable import ImageDecodeServer

private final class DelayedLockdownReply: NSObject, NSXPCListenerDelegate, ImageDecodeServiceXPC {
    let received: () -> Void
    let result: (IOSurface?, Data?, NSDictionary)
    private let lock = NSLock()
    private var pending: (() -> Void)?
    private var connection: NSXPCConnection?

    init(result: (IOSurface?, Data?, NSDictionary), received: @escaping () -> Void) {
        self.result = result
        self.received = received
    }

    func ping(reply: @escaping (Bool) -> Void) { reply(true) }
    func memory(reply: @escaping (UInt64) -> Void) { reply(0) }
    func loadedFrameworks(reply: @escaping ([String], [String]) -> Void) { reply([], []) }
    func attachBoard(_ board: IOSurface) {}

    func decode(_ data: Data, options: NSDictionary, slot: Int32, reply: @escaping (IOSurface?, Data?, NSDictionary?) -> Void) {
        lock.lock()
        pending = { reply(self.result.0, self.result.1, self.result.2) }
        lock.unlock()
        received()
    }

    func releaseReply() {
        lock.lock()
        let pending = self.pending
        self.pending = nil
        lock.unlock()
        pending?()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        self.connection = connection
        connection.exportedInterface = ImageDecodeLimits.interface()
        connection.exportedObject = ImageDecodeServiceTransport(self)
        connection.resume()
        return true
    }

    func close() { connection?.invalidate() }
}

final class ImageDecodeLockdownTests: XCTestCase {
    private func isolated(_ method: String, body: () throws -> Void) throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("ImageIO allowlists require macOS 14.2") }
        let key = "IMAGE_DECODE_LOCKDOWN_TEST_CHILD"
        if ProcessInfo.processInfo.environment[key] == method {
            try body()
            return
        }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: ProcessInfo.processInfo.arguments[0])
        process.arguments = ["-XCTest", "ImageDecodeXPCTests.ImageDecodeLockdownTests/\(method)", Bundle(for: Self.self).bundleURL.path]
        var environment = ProcessInfo.processInfo.environment
        environment[key] = method
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        process.standardError = output
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0, String(data: data, encoding: .utf8) ?? "Subprocess failed")
    }

    private func encoded(_ type: String) throws -> Data {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        memset(bitmap.bitmapData, 255, bitmap.bytesPerRow * bitmap.pixelsHigh)
        let data = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(data, type as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try XCTUnwrap(bitmap.cgImage), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return data as Data
    }

    func testAppImagePolicyIsForwardedAtStartupAndWhenEnablingLockdown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Telegram-Mac/app/main.swift", "packages/SettingsUI/Sources/SettingsUI/LockdownSettingsController.swift"] {
            let source = try String(contentsOf: root.appendingPathComponent(path))
            XCTAssertTrue(source.contains("if LockdownMode.restrictImageFormats() { ImageDecodeImageIOPolicy.restrictFormats() }"), path)
        }
        let source = try String(contentsOf: root.appendingPathComponent("packages/LockdownMode/Sources/LockdownMode/LockdownImageIO.swift"))
        let declaration = try XCTUnwrap(source.components(separatedBy: "\n").first { $0.contains("static let allowedImageTypes") })
        let types = declaration.components(separatedBy: "\"").enumerated().filter { $0.offset % 2 == 1 }.map { $0.element }
        XCTAssertEqual(ImageDecodeImageIOPolicy.allowedTypes, types)
    }

    func testRestrictedServiceRejectsBMPBeforeImageIOParsing() throws {
        try isolated(#function.replacingOccurrences(of: "()", with: "")) {
            let bmp = try encoded("com.microsoft.bmp")
            let supported = try ["public.jpeg", "public.png", "com.compuserve.gif", "public.tiff"].map { try encoded($0) }
            let service = ImageDecodeService()
            service.requiresSandbox = false
            let listener = NSXPCListener.anonymous()
            listener.delegate = service
            listener.resume()
            defer { service.invalidateAll(); listener.invalidate() }
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            connection.remoteObjectInterface = ImageDecodeLimits.interface()
            connection.resume()
            defer { connection.invalidate() }
            let proxy = connection.remoteObjectProxyWithErrorHandler { XCTFail("Service connection failed: \($0)") } as! ImageDecodeServiceXPC
            func decode(_ data: Data, restricted: Bool, incremental: Bool = false, probe: Bool = false) -> NSDictionary? {
                let completed = expectation(description: "Image policy reply")
                var result: NSDictionary?
                let options = ImageDecodeOptions(maxPixelSize: 4, incremental: incremental, probeOnly: probe).dictionary.mutableCopy() as! NSMutableDictionary
                options["restrictImageFormats"] = restricted
                proxy.decode(data, options: options, slot: 0) { _, _, metadata in
                    result = metadata
                    completed.fulfill()
                }
                wait(for: [completed], timeout: 5)
                return result
            }
            XCTAssertNotNil(decode(bmp, restricted: false))
            XCTAssertNil(decode(bmp, restricted: true))
            XCTAssertNil(CGImageSourceCreateWithData(bmp as CFData, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            XCTAssertNil(decode(bmp, restricted: true, incremental: true))
            XCTAssertNil(decode(bmp, restricted: true, probe: true))
            XCTAssertNil(decode(bmp, restricted: false))
            for data in supported {
                XCTAssertNotNil(decode(data, restricted: true))
                XCTAssertNotNil(decode(data, restricted: true, probe: true))
            }
        }
    }

    func testClientPolicyChangesCacheKeysAndSurvivesNewConnections() throws {
        try isolated(#function.replacingOccurrences(of: "()", with: "")) {
            let bmp = try encoded("com.microsoft.bmp")
            let png = try encoded("public.png")
            let options = ImageDecodeOptions(maxPixelSize: 4)
            XCTAssertNil(options.dictionary["restrictImageFormats"])
            let service = ImageDecodeService()
            service.requiresSandbox = false
            let listener = NSXPCListener.anonymous()
            listener.delegate = service
            listener.resume()
            defer { service.invalidateAll(); listener.invalidate() }
            let endpoint = listener.endpoint
            let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
            let uncached = client.uncached()
            func decode(_ data: Data, using client: ImageDecodeClient) -> ImageDecodeResult? {
                let completed = expectation(description: "Client image policy reply")
                var result: ImageDecodeResult?
                client.decode(data, options: options) { result = $0; completed.fulfill() }
                wait(for: [completed], timeout: 5)
                return result
            }
            XCTAssertNotNil(decode(bmp, using: client)?.image)
            XCTAssertNotNil(client.decodeSynchronously(bmp, options: options)?.image)
            ImageDecodeImageIOPolicy.restrictFormats()
            XCTAssertEqual(options.dictionary["restrictImageFormats"] as? Bool, true)
            XCTAssertNil(client.decodeSynchronously(bmp, options: options))
            XCTAssertNil(decode(bmp, using: client))
            XCTAssertNil(decode(bmp, using: uncached))
            XCTAssertNotNil(decode(png, using: client)?.image)
            let reconnected = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
            XCTAssertNil(decode(bmp, using: reconnected))
            XCTAssertNotNil(decode(png, using: reconnected)?.image)
        }
    }

    func testPreLockdownReplyCannotPopulateRestrictedCache() throws {
        try isolated(#function.replacingOccurrences(of: "()", with: "")) {
            let bmp = try encoded("com.microsoft.bmp")
            let options = ImageDecodeOptions(maxPixelSize: 4)
            let result = try XCTUnwrap(ImageDecodeEngine.decode(bmp, options: options))
            let received = expectation(description: "Unrestricted request received")
            let completed = expectation(description: "Unrestricted reply delivered")
            let service = DelayedLockdownReply(result: result) { received.fulfill() }
            let listener = NSXPCListener.anonymous()
            listener.delegate = service
            listener.resume()
            defer { service.close(); listener.invalidate() }
            let endpoint = listener.endpoint
            let client = ImageDecodeClient { NSXPCConnection(listenerEndpoint: endpoint) }
            client.decode(bmp, options: options) { result in
                XCTAssertNotNil(result?.image)
                completed.fulfill()
            }
            wait(for: [received], timeout: 5)
            ImageDecodeImageIOPolicy.restrictFormats()
            service.releaseReply()
            wait(for: [completed], timeout: 5)
            XCTAssertNil(client.decodeSynchronously(bmp, options: options))
        }
    }
}
