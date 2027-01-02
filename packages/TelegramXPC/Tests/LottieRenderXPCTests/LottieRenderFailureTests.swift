@testable import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

private func bigEndian<Value: FixedWidthInteger>(_ value: Value) -> Data {
    Data(stride(from: Value.bitWidth - 8, through: 0, by: -8).map { UInt8(truncatingIfNeeded: value >> $0) })
}

final class LottieRenderFailureTests: XCTestCase {
    func testRepeatedLossesStopTheHelperForTheMinute() throws {
        let helpers = HeadlessIsolatedHelpers()
        let name = IsolatedHelper.lottieRender.name
        let lock = NSLock()
        var nextID: Int64 = 100
        var crashRender = false
        helpers.handle(name) { request, answer in
            switch LottieOperation(request.operation) {
            case .open:
                let id = lock.withLock { () -> Int64 in
                    nextID += 1
                    return nextID
                }
                let reply = [Int32(0), 30, 30, 64, 64].reduce(bigEndian(id)) { $0 + bigEndian($1) }
                answer(.reply(reply))
            case .render:
                if lock.withLock({ crashRender }) { return answer(.crash) }
                answer(.reply(Data(count: 32 * 128) + bigEndian(UInt64(10_000_000))))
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
        XCTAssertEqual(pool.frameSource.block(LottieIsolatedClient.policyKey(for: Data("\(limit)".utf8)))?.isPoisoned, false)
    }

    func testInstallKeepsOnePoolSoItsBlocksSurvive() {
        let first = LottieRenderPool.install()
        first.frameSource.blame(-1, .crashed, crash: 0, while: "opening it")
        XCTAssertTrue(LottieRenderPool.install() === first && LottieRenderPool.shared === first)
        XCTAssertEqual(LottieRenderPool.shared?.frameSource.block(-1)?.isTerminal, true)
    }
}
