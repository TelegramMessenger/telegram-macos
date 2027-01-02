@testable import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

final class LottieRenderFailureTests: XCTestCase {
    func testRepeatedLossesStopTheHelperForTheMinute() throws {
        let helpers = HeadlessIsolatedHelpers()
        let name = IsolatedHelper.lottieRender.name
        let lock = NSLock()
        var nextID: Int64 = 100
        var crashRender = false
        helpers.handle(name) { request, answer in
            guard let payload = LottieOperation(request.operation).flatMap({ LottiePayload($0, body: request.payload) }) else {
                return answer(.failure(.malformedInput))
            }
            switch payload {
            case .open:
                let id = lock.withLock { () -> Int64 in
                    nextID += 1
                    return nextID
                }
                answer(.reply(LottieIsolatedAnimation(id: id, start: 0, end: 30, fps: 30, width: 64, height: 64)!.encode()))
            case .render:
                if lock.withLock({ crashRender }) { return answer(.crash) }
                answer(.reply(LottieRenderReply.encode(Data(count: 32 * 128), duration: 0.01)))
            default:
                answer(.reply(Data()))
            }
        }
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers)
        let pool = LottieRenderPool(client: LottieIsolatedClient { service })
        let limit = IsolatedHelper.lottieRender.limits.maximumLossesPerMinute
        func make(_ label: String) -> LottieFrameSourceSession? {
            LottieFrameSourceSession(
                source: pool.frameSource,
                descriptor: FrameSourceDescriptor(contentId: "rate/\(label)"),
                data: Data(label.utf8),
                timeout: 0.2,
                allowMainThread: true
            )
        }
        func render(_ renderer: LottieFrameSourceSession, _ frame: Int32) -> Bool {
            var pixels = [UInt8](repeating: 0, count: 32 * 128)
            return renderer.render(frame: frame, pixels: &pixels, width: 32, height: 32, bytesPerRow: 128, timeout: 0.2)
        }
        let renderers = try (0 ... limit).map { try XCTUnwrap(make("\($0)")) }
        lock.withLock { crashRender = true }
        for index in 0 ..< limit {
            XCTAssertFalse(render(renderers[index], 0), "round \(index)")
        }
        XCTAssertEqual(helpers.launchCount(of: name), limit)
        XCTAssertFalse(render(renderers[limit], 1))
        XCTAssertNil(make("new"))
        XCTAssertEqual(helpers.launchCount(of: name), limit)
        XCTAssertFalse(pool.client.isPoisoned(LottieIsolatedClient.policyKey(for: Data("\(limit)".utf8))))
    }

    func testInstallKeepsOnePoolSoItsBlocksSurvive() {
        let first = LottieRenderPool.install()
        first.client.recordFailure(-1, "test")
        XCTAssertTrue(LottieRenderPool.install() === first && LottieRenderPool.shared === first)
        XCTAssertEqual(LottieRenderPool.shared?.client.failureCount(-1), 1)
    }
}
