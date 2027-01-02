import Foundation
import LottieRenderCore
import XCTest

final class LottiePayloadTests: XCTestCase {
    private let batch = LottieFrameBatch(frame: 2, count: 2, step: 1, width: 3, height: 2, bytesPerRow: 16)!
    private let color = LottieColorValue(keyPath: "звезда.**", red: 0.1, green: 0.2, blue: 7)!
    private func render(id: Int64 = 1, colors: [LottieColorValue] = []) -> LottiePayload {
        .render(id: id, batch: batch, colors: colors)
    }

    private func accepted(_ operation: LottieOperation, _ body: Data) -> Bool { LottieRow.request(operation, body) != nil }

    private func accepted(_ request: LottiePayload) -> Bool { accepted(request.operation, request.encode()) }

    private func accepts(_ request: LottiePayload, _ reply: Data) -> Bool {
        LottieRow.accepts(request.operation, reply: reply, request: request.encode())
    }

    func testOperationBodiesAreAcceptedFromSlices() throws {
        let requests: [LottiePayload] = [
            .open(input: Data([0x1f, 0x8b, 0]), options: Data([1, 2])), render(colors: [color]),
            .identify(Data([1, 2])), render(id: .max, colors: [color, color]), .warmUp, .close(id: 0x0102030405060708)
        ]
        for request in requests {
            XCTAssertTrue(accepted(request.operation, (Data([0]) + request.encode()).dropFirst()), "\(request.operation)")
        }
        XCTAssertEqual(requests.last?.encode(), Data(1 ... 8))
        XCTAssertEqual(color.blue, 1)
        let words: [UInt8] = [0, 1, 2, 2, 1, 3, 2, 16, 0]
        XCTAssertEqual(render().encode(), Data(words.flatMap { [0, 0, 0, $0] }))
    }

    func testRejectsTruncationTrailingBytesAndInvalidFields() throws {
        for request in [render(colors: [color]), .identify(Data([1])), .close(id: 1), .open(input: Data([1]), options: Data([2]))] {
            let body = request.encode()
            for length in 0 ..< body.count { XCTAssertFalse(accepted(request.operation, body.prefix(length))) }
            XCTAssertFalse(accepted(request.operation, body + Data([0])))
        }
        XCTAssertFalse(accepted(.warmUp, Data([0])))
        XCTAssertFalse(accepted(.close, Data(repeating: 255, count: 8)))
        XCTAssertFalse(accepted(.open, Data([255, 255, 255, 255, 1])))
        XCTAssertFalse(accepted(.open(input: Data(), options: Data())))
        XCTAssertFalse(accepted(.open(input: Data([1]), options: Data(count: 1025))))
        XCTAssertFalse(accepted(render(id: 0)))
        XCTAssertFalse(accepted(render(colors: Array(repeating: color, count: LottieRenderLimits.maximumColors + 1))))
        XCTAssertNil(LottieColorValue(keyPath: "**", red: .infinity, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: "", red: 0, green: 0, blue: 0))
        XCTAssertNil(LottieColorValue(keyPath: String(repeating: "a", count: 1025), red: 0, green: 0, blue: 0))
        let colored = render(colors: [try XCTUnwrap(LottieColorValue(keyPath: "*", red: 0, green: 0, blue: 0))]).encode()
        for (index, value): (Int, UInt8) in [(40, 255), (39, 0), (41, 0x7f), (35, 2)] {
            var body = colored
            body[index] = value
            if index == 41 { body[42] = 0xff }
            XCTAssertFalse(accepted(.render, body), "\(index)")
        }
        var body = render().encode()
        body[15] = 5
        XCTAssertFalse(accepted(.render, body))
    }

    func testABatchTooLargeForAReplyIsRejected() throws {
        let large = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 1, step: 1, width: 4096, height: 4097, bytesPerRow: 16384))
        XCTAssertFalse(accepted(.render(id: 1, batch: large, colors: [])))
    }

    func testRepliesMustMatchTheRequest() throws {
        let identify = LottiePayload.identify(Data([1]))
        XCTAssertFalse(accepted(.identify(Data(count: 17))))
        XCTAssertTrue(accepts(identify, Data([1])))
        for bytes: [UInt8] in [[], [3], [255], [0, 1]] { XCTAssertFalse(accepts(identify, Data(bytes))) }
        let open = LottiePayload.open(input: Data([1]), options: Data())
        let reply = openReply(1, end: 2)
        XCTAssertEqual(reply.count, 28)
        let read = try XCTUnwrap(LottieIsolatedAnimation(reply))
        XCTAssertEqual([read.id, Int64(read.start), Int64(read.end), Int64(read.fps), Int64(read.width), Int64(read.height)], [1, 0, 2, 30, 64, 64])
        XCTAssertTrue(accepts(open, reply))
        XCTAssertFalse(accepts(open, reply.prefix(20)))
        XCTAssertNil(LottieIsolatedAnimation(Data(reply.prefix(20))))
        XCTAssertFalse(accepts(open, reply.dropLast()))
        XCTAssertFalse(accepts(open, reply + Data([0])))
        var invalid = reply
        invalid[19] = 0
        XCTAssertFalse(accepts(open, invalid))
        XCTAssertNil(LottieIsolatedAnimation(openReply(0, end: 1)))
        XCTAssertNil(LottieIsolatedAnimation(openReply(1, end: 1, width: 0)))
        XCTAssertNil(LottieIsolatedAnimation(openReply(1, end: 1, height: Int32(LottieRenderLimits.maximumSide + 1))))
        XCTAssertTrue(accepts(render(), Data(count: 72)))
        XCTAssertFalse(accepts(render(), Data(count: 64) + Data([0xff, 0, 0, 0, 0, 0, 0, 0])))
        for length in [0, 8, 48, 63, 64, 65, 71, 73] { XCTAssertFalse(accepts(render(), Data(count: length))) }
        for request in [LottiePayload.close(id: 1), .warmUp] {
            XCTAssertTrue(accepts(request, Data()))
            XCTAssertFalse(accepts(request, Data([0])))
        }
    }
}
