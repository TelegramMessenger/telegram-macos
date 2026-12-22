import Foundation
import LottieRenderCore
import LottieRenderHelper
@testable import LottieRenderServer
import PlatformServices
import TLottie
import XCTest

final class LottieIsolatedHelperTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers()
    private let lock = NSLock()
    private var cores: [LottieHelperCore] = []

    private func makeClient() -> LottieIsolatedClient {
        let name = IsolatedHelper.lottieRender.name
        helpers.handle(name) { [unowned self] request, answer in
            let core = lock.withLock { () -> LottieHelperCore in
                while cores.count < helpers.launchCount(of: name) { cores.append(.tlottie()) }
                return cores[cores.count - 1]
            }
            switch core.answer(request) {
            case let .success(payload): answer(.reply(payload))
            case let .failure(code): answer(.failure(code))
            }
        }
        let service = Platform.headless(isolatedHelpers: helpers).isolatedService(.lottieRender)
        return LottieIsolatedClient { service }
    }

    private func wait<T>(_ body: (@escaping (Result<T, IsolatedServiceError>) -> Void) -> Void) -> Result<T, IsolatedServiceError> {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<T, IsolatedServiceError> = .failure(.unavailable)
        body { outcome = $0; done.signal() }
        XCTAssertEqual(done.wait(timeout: .now() + 20), .success)
        return outcome
    }

    private func localFrame(_ bridge: TLottieBridge, _ frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) throws -> Data {
        try XCTUnwrap(bridge.frameData(index: frame, width: w, height: h, bytesPerRow: bpr))
    }

    func testAReferenceAnimationMatchesTheLocalRendererAtTwoFrames() throws {
        let client = makeClient()
        let compressed = try Data(contentsOf: LottieTestAssets.root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        let local = try XCTUnwrap(TLottieBridge(json: try LottieTestAssets.animation("menu_bookmark")))
        let animation = try wait { client.open(compressed, completion: $0) }.get()
        XCTAssertEqual([animation.start, animation.end, animation.fps], [local.startFrame(), local.endFrame(), local.fps()])
        let w: Int32 = 48, h: Int32 = 40, bpr: Int32 = 208
        let middle = (animation.start + animation.end) / 2
        let first = try wait { client.render(animation, frame: animation.start, count: 1, step: 1, width: w, height: h, bytesPerRow: bpr, completion: $0) }.get()
        let pair = try wait { client.render(animation, frame: middle, count: 2, step: 2, width: w, height: h, bytesPerRow: bpr, completion: $0) }.get()
        XCTAssertEqual(first.frames, [try localFrame(local, animation.start, w, h, bpr)])
        XCTAssertEqual(pair.frames, [try localFrame(local, middle, w, h, bpr), try localFrame(local, middle + 2, w, h, bpr)])
        XCTAssertNotEqual(first.frames[0], pair.frames[0])
        XCTAssertTrue(first.duration >= 0 && first.duration < LottieRenderLimits.renderWatchdog)
        XCTAssertNoThrow(try wait { client.setColor(animation, keyPath: "**", red: 1, green: 0, blue: 0, completion: $0) }.get())
        let recolored = try wait { client.render(animation, frame: middle, count: 1, step: 1, width: w, height: h, bytesPerRow: bpr, completion: $0) }.get()
        XCTAssertNotEqual(recolored.frames, [pair.frames[0]])
        XCTAssertNoThrow(try wait { client.close(animation, completion: $0) }.get())
        XCTAssertEqual(cores.first?.instanceCount, 0)
    }

    func testMalformedAnimationsAreRejectedInTheHelper() throws {
        let client = makeClient()
        let compressed = try Data(contentsOf: LottieTestAssets.root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        for input in [Data("{".utf8), Data("not lottie".utf8), compressed.dropLast(), compressed + compressed, Data(#"{"v":"5","fr":0,"ip":0,"op":10,"w":1,"h":1,"layers":[]}"#.utf8)] {
            let result = wait { client.open(input, completion: $0) }
            guard case let .failure(error) = result else { return XCTFail("opened \(input.count) bytes") }
            XCTAssertTrue([.rejected(.malformedInput), .rejected(.unsupportedInput)].contains(error), "\(error)")
        }
        let small = LottieRenderOptions(maximumOutputSize: 64)
        XCTAssertEqual(wait { client.open(compressed, options: small, completion: $0) }.map { _ in }.failureValue, .rejected(.malformedInput))
        XCTAssertNoThrow(try wait { client.open(compressed, completion: $0) }.get())
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.lottieRender.name), 1)
    }
}

private extension Result {
    var failureValue: Failure? {
        if case let .failure(error) = self { return error }
        return nil
    }
}
