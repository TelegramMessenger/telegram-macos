import Foundation
import LottieRenderCore
import LottieRenderHelper
import PlatformServices
import XCTest

final class LottieIsolatedTests: XCTestCase {
    private final class Animation: LottieAnimationRendering {
        var failing: Int32?
        var colors: [String] = []
        let lottieTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30)

        func setColor(keyPath: String, red: Double, green: Double, blue: Double) { colors.append(keyPath) }

        func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
            index == failing ? nil : Data(repeating: UInt8(index), count: Int(height) * Int(bytesPerRow))
        }
    }

    private let helperName = IsolatedHelper.lottieRender.name
    private let lock = NSLock()
    private var helpers = HeadlessIsolatedHelpers()
    private var cores: [LottieHelperCore] = []
    private var animations: [Animation] = []
    private var renderCost: TimeInterval = 0.01
    private var ticks: TimeInterval = 0
    private var override: ((IsolatedHelperRequest) -> HeadlessIsolatedHelpers.Answer)?

    private func core() -> LottieHelperCore {
        lock.withLock {
            while cores.count < helpers.launchCount(of: helperName) {
                cores.append(LottieHelperCore(load: { [unowned self] in
                    guard $0 == "animation" else { return nil }
                    let animation = Animation()
                    lock.withLock { animations.append(animation) }
                    return animation
                }, inflateGzip: { _, _ in nil }, clock: { [unowned self] in
                    lock.withLock {
                        defer { ticks += renderCost }
                        return ticks
                    }
                }))
            }
            return cores[cores.count - 1]
        }
    }

    private func serve(_ request: IsolatedHelperRequest, _ answer: (HeadlessIsolatedHelpers.Answer) -> Void) {
        if let override = lock.withLock({ override }) { return answer(override(request)) }
        switch core().answer(request) {
        case let .success(payload): answer(.reply(payload))
        case let .failure(code): answer(.failure(code))
        }
    }

    private var service: IsolatedService { Platform.headless(isolatedHelpers: helpers).isolatedService(.lottieRender) }

    private func makeClient() -> (LottieIsolatedClient, IsolatedService) {
        helpers.handle(helperName) { [unowned self] in serve($0, $1) }
        let service = self.service
        return (LottieIsolatedClient { service }, service)
    }

    private func wait<T>(_ body: (@escaping (Result<T, IsolatedServiceError>) -> Void) -> Void) -> Result<T, IsolatedServiceError> {
        let done = DispatchSemaphore(value: 0)
        var outcome: Result<T, IsolatedServiceError> = .failure(.unavailable)
        body { outcome = $0; done.signal() }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        return outcome
    }

    private func error<T>(_ result: Result<T, IsolatedServiceError>) -> IsolatedServiceError? {
        if case let .failure(error) = result { return error }
        return nil
    }

    private func open(_ client: LottieIsolatedClient, _ text: String = "animation") throws -> LottieIsolatedAnimation {
        try wait { client.open(Data(text.utf8), completion: $0) }.get()
    }

    private func render(_ client: LottieIsolatedClient, _ animation: LottieIsolatedAnimation, frame: Int32 = 2, count: Int32 = 1, step: Int32 = 1,
                        width: Int32 = 3, height: Int32 = 2, bytesPerRow: Int32 = 16) -> Result<LottieRenderedFrames, IsolatedServiceError> {
        wait { client.render(animation, frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: bytesPerRow, completion: $0) }
    }

    private func raw(_ payload: LottiePayload, on service: IsolatedService) -> Result<Data, IsolatedServiceError> {
        let (operation, body) = payload.encode()!
        return wait { service.submit(operation.id, payload: body, timeout: 5, completion: $0) }
    }

    func testBatchesRoundTripWithTheirRenderTime() throws {
        let (client, _) = makeClient()
        let animation = try open(client)
        XCTAssertEqual([animation.start, animation.end, animation.fps], [0, 30, 30])
        let batch = try render(client, animation, frame: 2, count: 3, step: 2).get()
        XCTAssertEqual(batch.frames, [2, 4, 6].map { Data(repeating: $0, count: 32) })
        XCTAssertEqual(batch.duration, 0.01, accuracy: 1e-6)
        XCTAssertFalse(batch.isSlow)
        renderCost = 2
        let slow = try render(client, animation, count: 3).get()
        XCTAssertEqual(slow.duration, 2, accuracy: 1e-6)
        XCTAssertTrue(slow.isSlow)
        XCTAssertNoThrow(try wait { client.setColor(animation, keyPath: "a.**", red: 2, green: 0, blue: 0, completion: $0) }.get())
        XCTAssertEqual(animations.first?.colors, ["a.**"])
        XCTAssertNoThrow(try wait { client.close(animation, completion: $0) }.get())
        XCTAssertEqual(cores.first?.instanceCount, 0)
    }

    func testMalformedInputAndOversizedBatchesAreRefused() throws {
        let (client, service) = makeClient()
        for input in [Data("{".utf8), Data([0xff, 0xfe, 0x00])] {
            XCTAssertEqual(error(wait { client.open(input, completion: $0) }), .rejected(.malformedInput))
        }
        XCTAssertEqual(error(wait { client.open(Data(), completion: $0) }), .invalidRequest)
        XCTAssertEqual(error(wait { client.open(Data([1]), options: LottieRenderOptions(fitzModifier: 9), completion: $0) }), .invalidRequest)
        XCTAssertEqual(error(raw(.open(input: Data("animation".utf8), options: Data("{".utf8)), on: service)), .rejected(.malformedInput))
        let animation = try open(client)
        let sent = helpers.receivedPayloads(of: helperName).count
        for (frame, count, step, width, height, bytesPerRow): (Int32, Int32, Int32, Int32, Int32, Int32) in [
            (0, 5, 1, 3, 2, 16), (0, 2, 1, 512, 513, 2048), (0, 1, 1, 4096, 4097, 16384), (29, 2, 2, 3, 2, 16), (0, 1, 3, 3, 2, 16),
            (0, 1, 1, 3, 2, 10), (0, 0, 1, 3, 2, 16),
        ] {
            let result = render(client, animation, frame: frame, count: count, step: step, width: width, height: height, bytesPerRow: bytesPerRow)
            XCTAssertEqual(error(result), .invalidRequest)
        }
        XCTAssertEqual(helpers.receivedPayloads(of: helperName).count, sent)
        var oversized = LottiePayload.render(id: animation.id, frame: 0, count: 1, step: 1, width: 3, height: 2, bytesPerRow: 16).encode()!.body
        oversized[15] = 5
        XCTAssertEqual(error(wait { service.submit(.lottieRender, payload: oversized, timeout: 5, completion: $0) }), .invalidRequest)
        XCTAssertEqual(error(wait { service.submit(.lottieOpen, payload: Data(count: LottieRenderLimits.maximumJSONSize + 1030), timeout: 5, completion: $0) }),
                       .invalidRequest)
        XCTAssertEqual(helpers.receivedPayloads(of: helperName).count, sent)
        XCTAssertNoThrow(try render(client, animation).get())
        XCTAssertEqual(helpers.launchCount(of: helperName), 1)
    }

    func testStaleHandlesAfterCloseAndReconnectAreRejected() throws {
        let (client, service) = makeClient()
        let closed = try open(client)
        XCTAssertNoThrow(try wait { client.close(closed, completion: $0) }.get())
        XCTAssertFalse(client.isLive(closed))
        XCTAssertEqual(error(render(client, closed)), .invalidRequest)
        XCTAssertEqual(error(wait { client.close(closed, completion: $0) }), .invalidRequest)
        XCTAssertEqual(error(raw(.render(id: closed.id, frame: 0, count: 1, step: 1, width: 3, height: 2, bytesPerRow: 16), on: service)),
                       .rejected(.malformedInput))
        XCTAssertEqual(error(raw(.close(id: closed.id), on: service)), .rejected(.malformedInput))

        let first = try open(client)
        override = { _ in .crash }
        XCTAssertEqual(error(render(client, first)), .connectionLost)
        XCTAssertFalse(client.isLive(first))
        override = nil
        XCTAssertEqual(error(render(client, first)), .invalidRequest)
        XCTAssertEqual(error(raw(.render(id: first.id, frame: 0, count: 1, step: 1, width: 3, height: 2, bytesPerRow: 16), on: service)),
                       .rejected(.malformedInput))
        let second = try open(client)
        XCTAssertNoThrow(try render(client, second).get())
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
        XCTAssertEqual(cores.map(\.instanceCount), [1, 1])
    }

    func testAFailedBatchPublishesNoFrames() throws {
        let (client, _) = makeClient()
        let animation = try open(client)
        animations[0].failing = 3
        XCTAssertEqual(error(render(client, animation, frame: 2, count: 2)), .rejected(.internalError))
        XCTAssertTrue(client.isLive(animation))
        XCTAssertNoThrow(try render(client, animation, frame: 4, count: 2).get())

        override = { _ in .reply(Data(count: 32 + 8)) }
        XCTAssertEqual(error(render(client, animation, count: 2)), .rejected(.internalError))
        override = nil

        helpers = HeadlessIsolatedHelpers()
        let (compromised, _) = makeClient()
        for body in [Data(count: 32), Data(count: 32) + Data([0xff, 0, 0, 0, 0, 0, 0, 0]), Data(count: 41)] {
            let other = try open(compromised)
            override = { _ in .unchecked(body) }
            XCTAssertEqual(error(render(compromised, other)), .invalidReply)
            XCTAssertFalse(compromised.isLive(other))
            override = nil
        }
    }
}
