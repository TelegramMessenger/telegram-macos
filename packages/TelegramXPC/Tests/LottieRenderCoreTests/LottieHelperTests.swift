import Foundation
import LottieRenderCore
@testable import PlatformServices
import XCTest

final class LottieHelperTests: XCTestCase {
    private let token: [UInt8] = [0, 0, 0, 0, 0, 0, 0, 7]

    private func request(_ payload: LottiePayload) -> IsolatedHelperRequest {
        IsolatedHelperRequest(id: 1, operation: payload.operation.id, payload: payload.encode(), timeLimit: 8)
    }

    func testACancelledCallIsDrivenToItsEndWithTheCancelFlag() {
        var sent: [[UInt8]] = [], isCancelled = false
        var replies = [[2] + token + [1], [2] + token + [0], [1, 4]]
        let helper = LottieHelper(step: {
            sent.append($0)
            isCancelled = true
            return replies.removeFirst()
        })
        XCTAssertEqual(helper.answer(request(.close(id: 3)), isCancelled: { isCancelled }), .failure(.cancelled))
        XCTAssertEqual(sent.first, [44] + [UInt8](repeating: 0, count: 8) + [0, 0, 0, 0, 4] + [0, 0, 0, 0, 0, 0, 0, 3])
        XCTAssertEqual(Array(sent.dropFirst()), [[44] + token + [1], [44] + token + [1]])
    }

    func testAnAnswerEndsTheCallAndABrokenOneIsAnInternalError() {
        var replies: [[UInt8]?] = [[0, 8, 9], nil, [], [9], [2, 1], [1]]
        let helper = LottieHelper(step: { _ in replies.removeFirst() })
        XCTAssertEqual(helper.answer(request(.warmUp)), .success(Data([8, 9])))
        for _ in 0 ..< 5 { XCTAssertEqual(helper.answer(request(.warmUp)), .failure(.internalError)) }
    }

    func testTheRustHelperOpensDrawsABatchAndCloses() throws {
        let helper = LottieHelper()
        let json = Data(#"{"v":"5","fr":30,"ip":0,"op":10,"w":64,"h":64,"layers":[]}"#.utf8)
        let opened = try helper.answer(request(.open(input: json, options: JSONEncoder().encode(LottieRenderOptions())))).get()
        let id = try XCTUnwrap(LottieIsolatedAnimation(opened)).id
        let batch = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 4, step: 1, width: 8, height: 8, bytesPerRow: 32))
        let frames = try helper.answer(request(.render(id: id, batch: batch, colors: []))).get()
        XCTAssertEqual(frames.count, batch.byteCount + LottieRenderReply.timingBytes)
        XCTAssertEqual(helper.answer(request(.render(id: id, batch: batch, colors: [])), isCancelled: { true }), .failure(.cancelled))
        XCTAssertEqual(try helper.answer(request(.close(id: id))).get(), Data())
        XCTAssertEqual(helper.answer(request(.close(id: id))), .failure(.malformedInput))
    }
}
