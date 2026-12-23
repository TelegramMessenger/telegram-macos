import XCTest
import CoreGraphics
import IOSurface
import ImageDecodeCore
import IsolatedBulk
import PlatformServices
@testable import ImageDecodeXPC
@testable import ImageDecodeServer
@testable import ImageDecodeTransport

final class ImageDecodeHostileMessageTests: XCTestCase {
    private func head(_ message: IsolatedMessage) throws -> Data { Data(try XCTUnwrap(IsolatedBulkMessage(message)).head) }

    private func richReply() -> ImageDecodeReply {
        var reply = ImageDecodeReply(width: 2, height: 1)
        (reply.pixelWidth, reply.pixelHeight, reply.rowBytes, reply.type, reply.pixels) = (2, 1, 8, "public.png", Data(0 ..< 8))
        reply.properties = ["flag": true, "count": 3, "delay": 0.5, "name": "x", "{GIF}": ["DelayTime": 0.1], "list": [1, "a", ["k": 2]] as [Any]]
        return reply
    }

    func testRequestsRoundTripAndEveryTruncationIsRefused() throws {
        var options = ImageDecodeOptions(maxPixelSize: 77, frameIndex: 3, thumbnail: false, transform: false, incremental: true, format: .svgNano)
        options.size = CGSize(width: 10, height: 20); options.scale = 2; options.stickerSide = 5; options.opaque = true
        options.backgroundRGBA = [0, 0.5, 1, 1]; options.foregroundRGBA = [1, 0, 0, 1]
        options.svgSlots = [try XCTUnwrap(ImageDecodeSVGSlot(image: try makeBitmap(width: 4), pattern: true))]
        options.displayColorSpace = .displayP3
        let request = ImageDecodeRequest(Data([1, 2, 3]), options: options, restrictsFormats: true, session: 9, endedSessions: [4, 5])
        let decoded = try XCTUnwrap(ImageDecodeRequest(request.message))
        XCTAssertEqual(decoded.source, request.source); XCTAssertEqual(decoded.profile, ImageDecodeColorSpace.displayP3.profile)
        XCTAssertTrue(decoded.restrictsFormats); XCTAssertEqual(decoded.session, 9); XCTAssertEqual(decoded.endedSessions, [4, 5])
        options.displayColorSpace = nil
        XCTAssertEqual(decoded.options, options)

        let whole = try head(request.message)
        for count in 0 ..< whole.count { XCTAssertNil(ImageDecodeRequest(IsolatedMessage(head: whole.prefix(count), bulk: Data([1]))), "\(count)") }
        XCTAssertNil(ImageDecodeRequest(IsolatedMessage(head: whole + Data([0]), bulk: Data([1]))))
        XCTAssertNil(ImageDecodeRequest(IsolatedMessage(head: whole, bulk: Data())))
        for change: (inout ImageDecodeRequest) -> Void in [{ $0.options.maxPixelSize = 0 }, { $0.options.maxPixelSize = ImageDecodeLimits.maximumSide + 1 }, { $0.options.frameIndex = -1 },
                                                          { $0.options.backgroundRGBA = [0, 0, 0, 0, 0] }, { $0.endedSessions = Array(repeating: 1, count: 17) },
                                                          { $0.profile = Data(count: ImageDecodeLimits.maximumColorSpaceBytes + 1) }] {
            var bad = request
            change(&bad)
            XCTAssertNil(ImageDecodeRequest(bad.message))
        }
    }

    func testRepliesRoundTripAndEveryTruncationIsRefused() throws {
        let reply = richReply(), decoded = try XCTUnwrap(ImageDecodeReply(reply.message))
        XCTAssertEqual(decoded.properties as NSDictionary, reply.properties as NSDictionary)
        XCTAssertEqual(CFGetTypeID(decoded.properties["flag"] as CFTypeRef), CFBooleanGetTypeID())
        XCTAssertEqual(decoded.copyPixels(), reply.pixels); XCTAssertEqual(decoded.type, "public.png")
        let whole = try head(reply.message)
        for count in 0 ..< whole.count { XCTAssertNil(ImageDecodeReply(IsolatedMessage(head: whole.prefix(count), bulk: Data())), "\(count)") }
        XCTAssertNil(ImageDecodeReply(IsolatedMessage(head: whole + Data([0]), bulk: Data())))
        var random = SystemRandomNumberGenerator()
        for _ in 0 ..< 4000 {
            var bytes = whole
            for _ in 0 ..< Int.random(in: 1 ... 4, using: &random) { bytes[Int.random(in: 0 ..< bytes.count, using: &random)] = UInt8.random(in: 0 ... 255, using: &random) }
            guard let changed = ImageDecodeReply(IsolatedMessage(head: bytes, bulk: Data(0 ..< 8))), let result = ImageDecodeResult(changed) else { continue }
            XCTAssertTrue((1 ... 8).contains(result.orientation)); XCTAssertLessThanOrEqual(result.properties.count, 128)
            if let image = result.image { XCTAssertLessThanOrEqual(image.bytesPerRow * image.height, 8) }
        }
    }

    func testPropertyTreesAreBoundedInDepthCountAndSize() throws {
        func accepts(_ properties: [String: Any]) -> Bool {
            var reply = richReply()
            reply.properties = properties
            return ImageDecodeReply(reply.message).flatMap { ImageDecodeResult($0) } != nil
        }
        XCTAssertTrue(accepts(["a": ["b": ["c": 1]]]))
        var leaf = IsolatedWriter(), plain = richReply()
        plain.properties = [:]
        leaf.put(property: [String: Any]())
        let start = try head(plain.message).dropLast(leaf.data.count)
        for depth in [2, ImageDecodeLimits.maximumPropertyDepth + 1, 100_000] {
            for tag in [UInt8(4), 5] {
                var nested = IsolatedWriter()
                for level in 0 ..< depth {
                    nested.put(level == 0 ? 4 : tag)
                    nested.put([0]) { writer, _ in if level == 0 || tag == 4 { writer.put("n") } }
                }
                nested.put(property: 1)
                XCTAssertEqual(ImageDecodeReply(IsolatedMessage(head: start + nested.data, bulk: Data())) != nil, depth == 2, "\(depth) \(tag)")
            }
        }
        let row = Dictionary(uniqueKeysWithValues: (0 ..< 128).map { ("\($0)", 1) })
        XCTAssertFalse(accepts(Dictionary(uniqueKeysWithValues: (0 ..< 64).map { ("\($0)", row) })))
        XCTAssertFalse(accepts(Dictionary(uniqueKeysWithValues: (0 ..< 129).map { ("\($0)", 1) })))
        XCTAssertFalse(accepts(["list": Array(repeating: 1, count: 257)])); XCTAssertFalse(accepts(["text": String(repeating: "x", count: 1025)]))
        XCTAssertFalse(accepts([String(repeating: "k", count: 257): 1])); XCTAssertFalse(accepts(["bad": Double.infinity]))
    }

    func testRepliesThatDoNotAnswerTheirRequestAreBlamedAndNeverDelivered() throws {
        let surface = try XCTUnwrap(IOSurface(properties: [.width: 2, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x42475241]))
        let wrongFormat = try XCTUnwrap(IOSurface(properties: [.width: 2, .height: 1, .bytesPerElement: 4, .bytesPerRow: 64, .pixelFormat: 0x52474241]))
        func attached(_ surfaces: [IOSurface], pixels: Bool = false) -> IsolatedMessage {
            var reply = richReply()
            if !pixels { reply.pixels = nil }
            var message = reply.message
            message.attachments.surfaces += surfaces
            return message
        }
        var probe = ImageDecodeOptions(); probe.probeOnly = true
        var plugin = ImageDecodeOptions(maxPixelSize: 64, format: .pluginPNG); plugin.thumbnail = false
        var jpeg = richReply(); jpeg.type = "public.jpeg"
        let cases: [(String, IsolatedMessage, ImageDecodeOptions)] = [
            ("empty", IsolatedMessage(Data()), ImageDecodeOptions()), ("garbage", IsolatedMessage(Data(repeating: 0xFF, count: 200)), ImageDecodeOptions()),
            ("two surfaces", attached([surface, surface]), ImageDecodeOptions()), ("surface and pixels", attached([surface], pixels: true), ImageDecodeOptions()),
            ("wrong surface format", attached([wrongFormat]), ImageDecodeOptions()), ("pixels for a probe", richReply().message, probe),
            ("too large", richReply().message, ImageDecodeOptions(maxPixelSize: 1)), ("wrong plugin type", jpeg.message, plugin)
        ]
        for (name, message, options) in cases {
            let service = FakeImageDecodeService(), payload = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
            service.onDecode = { call, request, reply in reply(call == 1 ? .uncheckedMessage(message) : FakeImageDecodeService.onePixelReply(request)) }
            withFakeClient(service) { client, service in
                onBackground(timeout: 5) {
                    if case .terminalFailure = client.decodeSynchronouslyWithStatus(payload, options: options, timeout: 4) {} else { XCTFail(name) }
                    XCTAssertTrue(client.isPayloadPoisoned(payload), name)
                    XCTAssertNotNil(client.decodeSynchronously(Data([7])), name)
                }
                XCTAssertEqual(service.connectionCount, 2, name)
            }
        }
        withFakeClient(.fixed(.message(attached([surface])))) { client, _ in
            onBackground(timeout: 5) { XCTAssertEqual(client.decodeSynchronously(Data([1]))?.image?.width, 2) }
        }
    }

    func testEndedSourceSessionsAreReleasedByTheNextRequestAndStayBounded() throws {
        let core = ImageDecodeHelperCore(), data = try makeAnimatedWebP(canvas: 32, frames: 2)
        var options = ImageDecodeOptions(maxPixelSize: 32, probeOnly: true, format: .webP); options.webPSession = true
        func isAdmitted(_ session: UInt64, ending: [UInt64] = []) -> Bool {
            let request = ImageDecodeRequest(data, options: options, session: session, endedSessions: ending)
            return (try? core.decode(request.message).get()) != nil
        }
        for session in 1 ... 16 { XCTAssertTrue(isAdmitted(UInt64(session))) }
        XCTAssertFalse(isAdmitted(17)); XCTAssertTrue(isAdmitted(17, ending: [1, 2])); XCTAssertTrue(isAdmitted(18)); XCTAssertFalse(isAdmitted(19))
        let sessions = SourceSessions()
        for session in 1 ... 500 { _ = sessions.session(UInt64(session)) }
        XCTAssertLessThanOrEqual(sessions.count, SourceSessions.maximumCount)

        withFakeClient { client, service in
            var animated: ImageDecodeClient? = client.uncached()
            onBackground(timeout: 5) { XCTAssertNotNil(animated?.decodeSynchronously(Data([1]), options: options)) }
            animated = nil
            waitUntil { onBackground(timeout: 5) { _ = client.decodeSynchronously(Data([2])) }; return service.requests.last?.endedSessions.isEmpty == false }
            let used = service.requests[0].session
            XCTAssertNotEqual(used, 0); XCTAssertEqual(service.requests.flatMap(\.endedSessions), [used])
        }
    }
}
