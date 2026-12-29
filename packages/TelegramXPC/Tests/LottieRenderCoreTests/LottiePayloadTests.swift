import Foundation
import XCTest
import LottieRenderCore
import LottieRenderHelper

final class LottiePayloadTests: XCTestCase {
    private let batch = LottieFrameBatch(frame: 2, count: 2, step: 1, width: 3, height: 2, bytesPerRow: 16)!
    private let color = LottieColorValue(keyPath: "звезда.**", red: 0.1, green: 0.2, blue: 7)!
    private func render(_ target: LottieTarget, id: Int64 = 1, colors: [LottieColorValue] = []) -> LottiePayload {
        .render(id: id, batch: batch, colors: colors, target: target)
    }

    func testOperationBodiesRoundTripFromSlices() throws {
        let requests: [LottiePayload] = [
            .open(input: Data([0x1f, 0x8b, 0]), options: Data([1, 2])), render(.reply, colors: [color]), render(.attachedSurface),
            render(.newSurface, id: .max, colors: [color, color]), .warmUp, .close(id: 0x0102030405060708)
        ]
        for request in requests {
            let body = try XCTUnwrap(request.encode())
            XCTAssertEqual(LottiePayload(request.operation, body: (Data([0]) + body).dropFirst()), request)
        }
        XCTAssertEqual(requests.last?.encode(), Data(1 ... 8))
        XCTAssertEqual(color.blue, 1)
        let words: [UInt8] = [0, 1, 2, 2, 1, 3, 2, 16, 0]
        XCTAssertEqual(render(.reply).encode(), Data(words.flatMap { [0, 0, 0, $0] }))
    }

    func testRejectsTruncationTrailingBytesAndInvalidFields() throws {
        for request in [render(.reply, colors: [color]), render(.newSurface), .close(id: 1), .open(input: Data([1]), options: Data([2]))] {
            let body = try XCTUnwrap(request.encode())
            for length in 0 ..< body.count { XCTAssertNil(LottiePayload(request.operation, body: body.prefix(length))) }
            XCTAssertNil(LottiePayload(request.operation, body: body + Data([0])))
        }
        XCTAssertNil(LottiePayload(.warmUp, body: Data([0])))
        XCTAssertNil(LottiePayload(.close, body: Data(repeating: 255, count: 8)))
        XCTAssertNil(LottiePayload(.open, body: Data([255, 255, 255, 255, 1])))
        XCTAssertNil(LottiePayload.open(input: Data(), options: Data()).encode())
        XCTAssertNil(LottiePayload.open(input: Data([1]), options: Data(count: 1025)).encode())
        XCTAssertNil(render(.reply, id: 0).encode())
        XCTAssertNil(render(.reply, colors: Array(repeating: color, count: LottieRenderLimits.maximumColors + 1)).encode())
        XCTAssertNil(LottieColorValue(keyPath: "**", red: .infinity, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: "", red: 0, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: String(repeating: "a", count: 1025), red: 0, green: 0, blue: 0))
        let colored = try XCTUnwrap(render(.reply, colors: [try XCTUnwrap(LottieColorValue(keyPath: "*", red: 0, green: 0, blue: 0))]).encode())
        for (index, value): (Int, UInt8) in [(40, 255), (39, 0), (41, 0x7f), (35, 2)] {
            var body = colored
            body[index] = value
            if index == 41 { body[42] = 0xff }
            XCTAssertNil(LottiePayload(.render, body: body), "\(index)")
        }
        var body = try XCTUnwrap(render(.reply).encode())
        body[15] = 5
        for operation in [LottieOperation.render, .draw, .drawOnto] { XCTAssertNil(LottiePayload(operation, body: body)) }
    }

    func testABatchTooLargeForAReplyNeedsASurface() throws {
        let large = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 1, step: 1, width: 4096, height: 4097, bytesPerRow: 16384))
        XCTAssertNil(LottiePayload.render(id: 1, batch: large, colors: [], target: .reply).encode())
        XCTAssertNotNil(LottiePayload.render(id: 1, batch: large, colors: [], target: .newSurface).encode())
    }

    func testRepliesMustMatchTheRequest() throws {
        func acceptsReply(_ request: LottiePayload, _ body: Data) -> Bool { request.operation.validates(request.encode()!, reply: body) }
        let open = LottiePayload.open(input: Data([1]), options: Data())
        let reply = try XCTUnwrap(LottieOpenReply(id: 1, start: 0, end: 2, fps: 30))
        XCTAssertEqual(LottieOpenReply(reply.encode()), reply)
        XCTAssertTrue(acceptsReply(open, reply.encode()))
        XCTAssertFalse(acceptsReply(open, reply.encode().dropLast()))
        XCTAssertFalse(acceptsReply(open, reply.encode() + Data([0])))
        var invalid = reply.encode()
        invalid[19] = 0
        XCTAssertFalse(acceptsReply(open, invalid))
        XCTAssertNil(LottieOpenReply(id: 0, start: 0, end: 1, fps: 30))
        XCTAssertTrue(acceptsReply(render(.reply), Data(count: 72)))
        XCTAssertFalse(acceptsReply(render(.reply), Data(count: 64) + Data([0xff, 0, 0, 0, 0, 0, 0, 0])))
        for length in [0, 8, 48, 63, 64, 65, 71, 73] { XCTAssertFalse(acceptsReply(render(.reply), Data(count: length))) }
        for target in [LottieTarget.attachedSurface, .newSurface] {
            XCTAssertTrue(acceptsReply(render(target), Data(count: 8)))
            XCTAssertFalse(acceptsReply(render(target), Data(repeating: 0xff, count: 8)))
            for length in [0, 7, 9, 72] { XCTAssertFalse(acceptsReply(render(target), Data(count: length))) }
        }
        for request in [LottiePayload.close(id: 1), .warmUp] {
            XCTAssertTrue(acceptsReply(request, Data()))
            XCTAssertFalse(acceptsReply(request, Data([0])))
        }
    }

    func testDecodedHandleIsLocalToOneHelper() throws {
        var owner = LottieInstances<String>()
        let other = LottieInstances<String>()
        XCTAssertTrue(owner.beginOpen())
        let id = try XCTUnwrap(owner.finishOpen("animation"))
        guard case let .close(handle) = LottiePayload(.close, body: try XCTUnwrap(LottiePayload.close(id: id).encode())) else { return XCTFail() }
        XCTAssertNil(other[handle])
        XCTAssertEqual(owner.close(handle), "animation")
        XCTAssertNil(owner[handle])
        XCTAssertNil(owner.close(handle))
    }
}
