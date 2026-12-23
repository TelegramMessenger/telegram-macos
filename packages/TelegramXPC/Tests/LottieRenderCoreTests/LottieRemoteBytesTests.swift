import Foundation
import LottieRenderCore
import LottieRenderHelper
@testable import LottieRenderXPC
import PlatformServices
import XCTest

final class LottieRemoteBytesTests: XCTestCase {
    private final class Animation: LottieAnimationRendering {
        let lottieTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30)
        private var tint: UInt8 = 0
        func setColor(_ color: LottieColorValue) { tint = UInt8(color.red * 100) }
        func draw(_ batch: LottieFrameBatch, onto surface: AnyObject) -> Bool { false }
        func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
            Data(repeating: tint + UInt8(index), count: Int(height) * Int(bytesPerRow))
        }
    }

    func testSteppedFramesReuseBytesUntilRecolorAndRecoverAfterLoss() throws {
        let helpers = HeadlessIsolatedHelpers(carriesAttachments: false), name = IsolatedHelper.lottieRender.name
        let core = LottieHelperCore(load: { _ in Animation() }, inflateGzip: { _, _ in nil })
        helpers.handle(name) { request, answer in
            if request.operation == LottieOperation.render.id, case let .render(_, batch, _, _)? = LottiePayload(.render, body: request.payload), batch.frame == 16 {
                return answer(.crash)
            }
            switch core.answer(request) {
            case let .success(bytes): answer(.reply(bytes))
            case let .failure(code): answer(.failure(code))
            }
        }
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers)
        let pool = LottieRenderPool(client: LottieIsolatedClient { service })
        pool.isMainThread = { false }
        let renderer = try XCTUnwrap(pool.makeRenderer(data: Data("animation".utf8)))
        var pixels = [UInt8](repeating: 255, count: 33)
        func render(_ index: Int32, _ expected: UInt8) {
            XCTAssertTrue(renderer.renderFrameIfPossible(with: index, pixels: &pixels, width: 3, height: 2, bytesPerRow: 16))
            XCTAssertEqual(pixels, [UInt8](repeating: expected, count: 32) + [255])
        }
        render(0, 0)
        render(2, 2)
        let sent = helpers.receivedPayloads(of: name).count
        render(6, 6)
        XCTAssertEqual(helpers.receivedPayloads(of: name).count, sent)
        renderer.setColor(keyPath: "**", red: 1, green: 0, blue: 0)
        render(8, 108)
        renderer.setColor(keyPath: "**", red: 1, green: 0, blue: 0)
        render(10, 110)
        XCTAssertEqual(helpers.receivedPayloads(of: name).count, sent + 1)
        XCTAssertFalse(renderer.renderFrameIfPossible(with: 16, pixels: &pixels, width: 3, height: 2, bytesPerRow: 16))
        XCTAssertEqual(pixels, [UInt8](repeating: 110, count: 32) + [255])
        render(12, 112)
        XCTAssertEqual(helpers.launchCount(of: name), 2)
    }
}
