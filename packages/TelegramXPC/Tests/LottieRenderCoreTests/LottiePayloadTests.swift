import Foundation
import XCTest
import LottieRenderCore
import LottieRenderHelper

final class LottiePayloadTests: XCTestCase {
    private let render = LottiePayload.render(id: 1, frame: 2, count: 2, step: 1, width: 3, height: 2, bytesPerRow: 16)

    func testOperationBodiesRoundTripFromSlices() throws {
        let requests: [LottiePayload] = [
            .open(input: Data([0x1f, 0x8b, 0]), options: Data([1, 2])),
            .setColor(id: .max, keyPath: "звезда.**", red: 0.1, green: 0.2, blue: 1),
            render, .close(id: 0x0102030405060708)
        ]
        for request in requests {
            let (operation, body) = try XCTUnwrap(request.encode())
            let slice = (Data([0]) + body).dropFirst()
            XCTAssertEqual(LottiePayload(operation, body: slice), request)
        }
        XCTAssertEqual(requests.last?.encode()?.body, Data(1 ... 8))
        let words: [UInt8] = [0, 1, 2, 2, 1, 3, 2, 16]
        XCTAssertEqual(render.encode()?.body, Data(words.flatMap { [0, 0, 0, $0] }))
    }

    func testRejectsTruncationTrailingBytesAndInvalidFields() throws {
        for request in [render, .close(id: 1)] {
            let (operation, body) = try XCTUnwrap(request.encode())
            for length in 0 ..< body.count {
                XCTAssertNil(LottiePayload(operation, body: body.prefix(length)))
            }
            XCTAssertNil(LottiePayload(operation, body: body + Data([0])))
        }
        XCTAssertNil(LottiePayload(.close, body: Data(repeating: 255, count: 8)))
        XCTAssertNil(LottiePayload(.open, body: Data([0, 0, 0, 1, 1])))
        XCTAssertNil(LottiePayload(.open, body: Data([255, 255, 255, 255, 1])))
        XCTAssertNil(LottiePayload.open(input: Data([1]), options: Data(count: 1025)).encode())
        XCTAssertNil(LottiePayload.setColor(id: 1, keyPath: "**", red: .infinity, green: 0, blue: 0).encode())
        var color = try XCTUnwrap(LottiePayload.setColor(id: 1, keyPath: "*", red: 0, green: 0, blue: 0).encode()?.body)
        color[32] = 255
        XCTAssertNil(LottiePayload(.setColor, body: color))
        var bytes = try XCTUnwrap(render.encode()?.body)
        bytes[15] = 5
        XCTAssertNil(LottiePayload(.render, body: bytes))
    }

    func testRepliesMustMatchTheRequest() throws {
        let open = LottiePayload.open(input: Data([1]), options: Data())
        let reply = try XCTUnwrap(LottieOpenReply(id: 1, start: 0, end: 2, fps: 30))
        XCTAssertEqual(LottieOpenReply(reply.encode()), reply)
        XCTAssertTrue(open.acceptsReply(reply.encode()))
        XCTAssertFalse(open.acceptsReply(reply.encode().dropLast()))
        XCTAssertFalse(open.acceptsReply(reply.encode() + Data([0])))
        var invalid = reply.encode()
        invalid[19] = 0
        XCTAssertFalse(open.acceptsReply(invalid))
        XCTAssertNil(LottieOpenReply(id: 0, start: 0, end: 1, fps: 30))
        XCTAssertTrue(render.acceptsReply(Data(count: 72)))
        XCTAssertFalse(render.acceptsReply(Data(count: 64) + Data([0xff, 0, 0, 0, 0, 0, 0, 0])))
        for length in [0, 32, 48, 63, 64, 65, 71, 73] {
            XCTAssertFalse(render.acceptsReply(Data(count: length)))
        }
        XCTAssertTrue(LottiePayload.close(id: 1).acceptsReply(Data()))
        XCTAssertFalse(LottiePayload.close(id: 1).acceptsReply(Data([0])))
    }

    func testDecodedHandleIsLocalToOneConnection() throws {
        var owner = LottieInstances<String>()
        let other = LottieInstances<String>()
        let token = try XCTUnwrap(owner.beginOpen())
        let id = try XCTUnwrap(owner.finishOpen(token) { "animation" })
        let body = try XCTUnwrap(LottiePayload.close(id: id).encode()?.body)
        guard case let .close(handle) = LottiePayload(.close, body: body) else { return XCTFail() }
        XCTAssertNil(other[handle])
        XCTAssertEqual(owner.close(handle), "animation")
        XCTAssertNil(owner[handle])
        XCTAssertNil(owner.close(handle))
    }
}
