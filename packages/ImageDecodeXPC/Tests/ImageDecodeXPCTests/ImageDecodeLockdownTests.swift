import XCTest
import ImageIO
import ImageDecodeCore
import PlatformServices
@testable import ImageDecodeXPC
@testable import ImageDecodeServer
@testable import ImageDecodeTransport

final class ImageDecodeLockdownTests: XCTestCase {
    private func isolated(_ method: String, body: () throws -> Void) throws {
        guard #available(macOS 14.2, *) else { throw XCTSkip("ImageIO allowlists require macOS 14.2") }
        let key = "IMAGE_DECODE_LOCKDOWN_TEST_CHILD"
        if ProcessInfo.processInfo.environment[key] == method { try body(); return }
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
        try makeEncodedImage(type, width: 4, height: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue, red: 1, green: 1, blue: 1)
    }

    func testAppImagePolicyIsForwardedAtStartupAndWhenEnablingLockdown() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for path in ["Telegram-Mac/app/main.swift", "Telegram-Mac/packages-integration/hooks/LoomUIContextExtensions.swift"] {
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
            let core = ImageDecodeHelperCore()
            func decode(_ data: Data, restricted: Bool, incremental: Bool = false, probe: Bool = false) -> ImageDecodeReply? {
                let options = ImageDecodeOptions(maxPixelSize: 4, incremental: incremental, probeOnly: probe)
                let request = ImageDecodeRequest(data, options: options, restrictsFormats: restricted)
                let answer = core.decode(request.message)
                return (try? answer.get()).flatMap { ImageDecodeReply($0) }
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
            let bmp = try encoded("com.microsoft.bmp"), png = try encoded("public.png")
            let options = ImageDecodeOptions(maxPixelSize: 4)
            XCTAssertFalse(ImageDecodeRequest(png, options: options).restrictsFormats)
            let service = ImageDecodeService.headless(), client = ImageDecodeClient { service }
            let uncached = client.uncached()
            func decode(_ data: Data, using client: ImageDecodeClient) -> ImageDecodeResult? {
                let done = expectation(description: "reply"); var result: ImageDecodeResult?
                client.decode(data, options: options) { result = $0; done.fulfill() }
                wait(for: [done], timeout: 5)
                return result
            }
            XCTAssertNotNil(decode(bmp, using: client)?.image)
            XCTAssertNotNil(client.decodeSynchronously(bmp, options: options)?.image)
            ImageDecodeImageIOPolicy.restrictFormats()
            XCTAssertTrue(ImageDecodeRequest(png, options: options).restrictsFormats)
            XCTAssertNil(client.decodeSynchronously(bmp, options: options))
            XCTAssertNil(decode(bmp, using: client))
            XCTAssertNil(decode(bmp, using: uncached))
            XCTAssertNotNil(decode(png, using: client)?.image)
            let restarted = ImageDecodeService.headless(), reconnected = ImageDecodeClient { restarted }
            XCTAssertNil(decode(bmp, using: reconnected))
            XCTAssertNotNil(decode(png, using: reconnected)?.image)
        }
    }

    func testPreLockdownReplyCannotPopulateRestrictedCache() throws {
        try isolated(#function.replacingOccurrences(of: "()", with: "")) {
            let bmp = try encoded("com.microsoft.bmp")
            let options = ImageDecodeOptions(maxPixelSize: 4)
            let result = try XCTUnwrap(ImageDecodeEngine.reply(bmp, options: options))
            let received = expectation(description: "received"), completed = expectation(description: "delivered")
            let service = FakeImageDecodeService()
            service.onDecode = { [weak service] _, _, reply in
                service?.hold(reply, .message(result.message))
                received.fulfill()
            }
            withFakeClient(service, cachesResults: true) { client, service in
                client.decode(bmp, options: options) { XCTAssertNotNil($0?.image); completed.fulfill() }
                wait(for: [received], timeout: 5)
                ImageDecodeImageIOPolicy.restrictFormats()
                service.releaseHeld()
                wait(for: [completed], timeout: 5)
                XCTAssertNil(client.decodeSynchronously(bmp, options: options))
            }
        }
    }
}
