import Foundation
import XCTest
import LottieRenderCore
import LottieRenderHelper

final class LottiePayloadTests: XCTestCase {
    private let batch = LottieFrameBatch(frame: 2, count: 2, step: 1, width: 3, height: 2, bytesPerRow: 16)!
    private let color = LottieColorValue(keyPath: "звезда.**", red: 0.1, green: 0.2, blue: 7)!
    private func render(id: Int64 = 1, colors: [LottieColorValue] = []) -> LottiePayload {
        .render(id: id, batch: batch, colors: colors)
    }

    func testOperationBodiesRoundTripFromSlices() throws {
        let requests: [LottiePayload] = [
            .open(input: Data([0x1f, 0x8b, 0]), options: Data([1, 2])), render(colors: [color]),
            .identify(Data([1, 2])), render(id: .max, colors: [color, color]), .warmUp, .close(id: 0x0102030405060708)
        ]
        for request in requests {
            let body = try XCTUnwrap(request.encode())
            XCTAssertEqual(LottiePayload(request.operation, body: (Data([0]) + body).dropFirst()), request)
        }
        XCTAssertEqual(requests.last?.encode(), Data(1 ... 8))
        XCTAssertEqual(color.blue, 1)
        let words: [UInt8] = [0, 1, 2, 2, 1, 3, 2, 16, 0]
        XCTAssertEqual(render().encode(), Data(words.flatMap { [0, 0, 0, $0] }))
    }

    func testRejectsTruncationTrailingBytesAndInvalidFields() throws {
        for request in [render(colors: [color]), .identify(Data([1])), .close(id: 1), .open(input: Data([1]), options: Data([2]))] {
            let body = try XCTUnwrap(request.encode())
            for length in 0 ..< body.count { XCTAssertNil(LottiePayload(request.operation, body: body.prefix(length))) }
            XCTAssertNil(LottiePayload(request.operation, body: body + Data([0])))
        }
        XCTAssertNil(LottiePayload(.warmUp, body: Data([0])))
        XCTAssertNil(LottiePayload(.close, body: Data(repeating: 255, count: 8)))
        XCTAssertNil(LottiePayload(.open, body: Data([255, 255, 255, 255, 1])))
        XCTAssertNil(LottiePayload.open(input: Data(), options: Data()).encode())
        XCTAssertNil(LottiePayload.open(input: Data([1]), options: Data(count: 1025)).encode())
        XCTAssertNil(render(id: 0).encode())
        XCTAssertNil(render(colors: Array(repeating: color, count: LottieRenderLimits.maximumColors + 1)).encode())
        XCTAssertNil(LottieColorValue(keyPath: "**", red: .infinity, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: "", red: 0, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: String(repeating: "a", count: 1025), red: 0, green: 0, blue: 0))
        let colored = try XCTUnwrap(render(colors: [try XCTUnwrap(LottieColorValue(keyPath: "*", red: 0, green: 0, blue: 0))]).encode())
        for (index, value): (Int, UInt8) in [(40, 255), (39, 0), (41, 0x7f), (35, 2)] {
            var body = colored
            body[index] = value
            if index == 41 { body[42] = 0xff }
            XCTAssertNil(LottiePayload(.render, body: body), "\(index)")
        }
        var body = try XCTUnwrap(render().encode())
        body[15] = 5
        XCTAssertNil(LottiePayload(.render, body: body))
    }

    func testABatchTooLargeForAReplyIsRejected() throws {
        let large = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 1, step: 1, width: 4096, height: 4097, bytesPerRow: 16384))
        XCTAssertNil(LottiePayload.render(id: 1, batch: large, colors: []).encode())
    }

    func testRepliesMustMatchTheRequest() throws {
        let identify = LottiePayload.identify(Data([1]))
        XCTAssertNil(LottiePayload.identify(Data(count: 17)).encode())
        XCTAssertTrue(identify.acceptsReply(Data([1])))
        for bytes: [UInt8] in [[], [3], [255], [0, 1]] { XCTAssertFalse(identify.acceptsReply(Data(bytes))) }
        let open = LottiePayload.open(input: Data([1]), options: Data())
        let reply = try XCTUnwrap(LottieIsolatedAnimation(id: 1, start: 0, end: 2, fps: 30, width: 64, height: 64))
        XCTAssertEqual(reply.encode().count, 28)
        XCTAssertEqual(LottieIsolatedAnimation(reply.encode()), reply)
        XCTAssertTrue(open.acceptsReply(reply.encode()))
        XCTAssertFalse(open.acceptsReply(reply.encode().prefix(20)))
        XCTAssertNil(LottieIsolatedAnimation(Data(reply.encode().prefix(20))))
        XCTAssertFalse(open.acceptsReply(reply.encode().dropLast()))
        XCTAssertFalse(open.acceptsReply(reply.encode() + Data([0])))
        var invalid = reply.encode()
        invalid[19] = 0
        XCTAssertFalse(open.acceptsReply(invalid))
        XCTAssertNil(LottieIsolatedAnimation(id: 0, start: 0, end: 1, fps: 30, width: 64, height: 64))
        XCTAssertNil(LottieIsolatedAnimation(id: 1, start: 0, end: 1, fps: 30, width: 0, height: 64))
        XCTAssertNil(LottieIsolatedAnimation(id: 1, start: 0, end: 1, fps: 30, width: 64, height: LottieRenderLimits.maximumSide + 1))
        XCTAssertTrue(render().acceptsReply(Data(count: 72)))
        XCTAssertFalse(render().acceptsReply(Data(count: 64) + Data([0xff, 0, 0, 0, 0, 0, 0, 0])))
        for length in [0, 8, 48, 63, 64, 65, 71, 73] { XCTAssertFalse(render().acceptsReply(Data(count: length))) }
        for request in [LottiePayload.close(id: 1), .warmUp] {
            XCTAssertTrue(request.acceptsReply(Data()))
            XCTAssertFalse(request.acceptsReply(Data([0])))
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
