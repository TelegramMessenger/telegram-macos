import Foundation
import LottieRenderCore
import LottieRenderHelper
import PlatformServices
import XCTest

final class LottieIsolatedTests: XCTestCase {
    private final class Animation: LottieAnimationRendering {
        var failing: Int32?
        var colors: [String] = []
        var drawn: [ObjectIdentifier] = []
        let lottieTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30)

        func setColor(_ color: LottieColorValue) { colors.append(color.keyPath) }
        func draw(_ batch: LottieFrameBatch, onto surface: AnyObject) -> Bool {
            drawn.append(ObjectIdentifier(surface))
            return batch.render(start: 0, end: 30) { index, _ in index != failing }
        }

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

    private func batch(_ frame: Int32 = 2, _ count: Int32 = 1, _ step: Int32 = 1) -> LottieFrameBatch {
        LottieFrameBatch(frame: frame, count: count, step: step, width: 3, height: 2, bytesPerRow: 16)!
    }

    private func render(_ client: LottieIsolatedClient, _ animation: LottieIsolatedAnimation, frame: Int32 = 2, count: Int32 = 1, step: Int32 = 1,
                        colors: [LottieColorValue] = []) -> Result<LottieRenderedFrames, IsolatedServiceError> {
        wait { client.render(animation, batch(frame, count, step), colors: colors, completion: $0) }
    }

    private func draw(_ client: LottieIsolatedClient, _ animation: LottieIsolatedAnimation, onto surface: AnyObject?) -> Result<TimeInterval, IsolatedServiceError> {
        wait { client.draw(animation, batch(), colors: [], onto: surface, completion: $0) }
    }

    private func raw(_ payload: LottiePayload, on service: IsolatedService) -> Result<Data, IsolatedServiceError> {
        wait { service.submit(payload.operation.id, payload: payload.encode()!, timeout: 5, completion: $0) }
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
        let colors = ["a.**", "b"].compactMap { LottieColorValue(keyPath: $0, red: 2, green: 0, blue: 0) }
        for used in [Array(colors.prefix(1)), Array(colors.prefix(1)), colors] { XCTAssertNoThrow(try render(client, animation, colors: used).get()) }
        XCTAssertEqual(animations.first?.colors, ["a.**", "a.**", "b"])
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
        for (frame, count, step): (Int32, Int32, Int32) in [(29, 2, 2), (31, 1, 1)] {
            XCTAssertEqual(error(render(client, animation, frame: frame, count: count, step: step)), .invalidRequest)
        }
        XCTAssertEqual(helpers.receivedPayloads(of: helperName).count, sent)
        var oversized = LottiePayload.render(id: animation.id, batch: batch(), colors: [], target: .reply).encode()!
        oversized[15] = 5
        XCTAssertEqual(error(wait { service.submit(LottieOperation.render.id, payload: oversized, timeout: 5, completion: $0) }), .invalidRequest)
        XCTAssertEqual(error(wait { service.submit(LottieOperation.open.id, payload: Data(count: LottieRenderLimits.maximumJSONSize + 1033), timeout: 5, completion: $0) }),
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
        XCTAssertEqual(error(raw(.render(id: closed.id, batch: batch(), colors: [], target: .reply), on: service)),
                       .rejected(.malformedInput))
        XCTAssertEqual(error(raw(.close(id: closed.id), on: service)), .rejected(.malformedInput))

        let first = try open(client)
        override = { _ in .crash }
        XCTAssertEqual(error(render(client, first)), .connectionLost)
        XCTAssertFalse(client.isLive(first))
        override = nil
        XCTAssertEqual(error(render(client, first)), .invalidRequest)
        XCTAssertEqual(error(raw(.render(id: first.id, batch: batch(), colors: [], target: .reply), on: service)),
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

        for body in [Data(count: 32), Data(count: 32) + Data([0xff, 0, 0, 0, 0, 0, 0, 0]), Data(count: 41)] {
            helpers = HeadlessIsolatedHelpers()
            cores = []
            let (compromised, _) = makeClient()
            let other = try open(compromised)
            override = { _ in .unchecked(body) }
            XCTAssertEqual(error(render(compromised, other)), .invalidReply)
            XCTAssertFalse(compromised.isLive(other))
            XCTAssertTrue(compromised.policy.hasTerminalFailure(other.key))
            override = nil
            XCTAssertEqual(error(wait { compromised.open(Data("animation".utf8), completion: $0) }), .invalidRequest)
        }
    }

    func testAnAnimationKeepsTheSurfaceItWasGiven() throws {
        let (client, service) = makeClient(), animation = try open(client), first = NSObject(), second = NSObject()
        XCTAssertEqual(error(draw(client, animation, onto: nil)), .rejected(.unsupportedInput))
        XCTAssertTrue(client.isLive(animation))
        for surface in [first, nil, second, nil] { XCTAssertNoThrow(try draw(client, animation, onto: surface).get()) }
        XCTAssertEqual(animations[0].drawn, [first, first, second, second].map(ObjectIdentifier.init))
        animations[0].failing = 2
        XCTAssertEqual(error(draw(client, animation, onto: nil)), .rejected(.internalError))
        let body = LottiePayload.render(id: animation.id, batch: batch(), colors: [], target: .newSurface).encode()!
        for surfaces in [[], [first, second]] {
            let message = IsolatedMessage(body, attachments: IsolatedAttachments(surfaces: surfaces))
            XCTAssertEqual(error(wait { service.submit(LottieOperation.drawOnto.id, message: message, timeout: 5, priority: .user, completion: $0) }), .invalidRequest)
        }
    }

    func testACrashDisablesOnlyTheAnimationThatCausedIt() throws {
        let (client, _) = makeClient(), culprit = try open(client)
        override = { _ in .blamedCrash }
        XCTAssertEqual(error(render(client, culprit)), .crashed)
        XCTAssertTrue(client.policy.hasTerminalFailure(culprit.key))
        XCTAssertFalse(client.isLive(culprit))
        override = nil
        XCTAssertEqual(error(wait { client.open(Data("animation".utf8), completion: $0) }), .invalidRequest)
        XCTAssertNoThrow(try wait { client.warmUp(completion: $0) }.get())
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
    }

    func testOneLossIsASuspicionPerAnimation() throws {
        let (client, _) = makeClient()
        for round in 1...2 {
            let animation = try open(client)
            override = { _ in .crash }
            XCTAssertEqual(error(render(client, animation)), .connectionLost)
            override = nil
            XCTAssertEqual([client.policy.suspicionCount(animation.key), client.policy.failureCount(animation.key)], round == 1 ? [1, 0] : [0, 1])
        }
    }

    func testLargeFramesWaitInTheClientAndEveryWayOutMakesRoom() throws {
        let sent = NSCondition(), large = try XCTUnwrap(LottieFrameBatch(frame: 2, count: 1, step: 1, width: 2048, height: 2560, bytesPerRow: 8192))
        var answers: [(HeadlessIsolatedHelpers.Answer) -> Void] = [], count = 0, isHeld = true
        helpers.handle(helperName) { [unowned self] request, answer in
            guard request.operation == LottieOperation.render.id, sent.withLock({ isHeld }) else { return serve(request, answer) }
            sent.withLock { answers.append(answer); count += 1; sent.broadcast() }
        }
        func reply(_ answer: HeadlessIsolatedHelpers.Answer) { sent.withLock { answers.removeFirst() }(answer) }
        let service = self.service, client = LottieIsolatedClient { service }, animations = try (0 ..< 9).map { _ in try open(client) }
        func awaitSent(_ expected: Int, inFlight: Int = 3, waiting: Int) {
            sent.withLock { while count < expected, sent.wait(until: Date(timeIntervalSinceNow: 10)) {} }
            XCTAssertEqual([client.frameUsage.inFlight, client.frameUsage.waiting], [inFlight * large.byteCount, waiting])
            XCTAssertEqual(sent.withLock { [count, answers.count] }, [expected, inFlight])
        }
        let results = animations.map { _ in expectation(description: "answered") }
        var errors = [IsolatedServiceError?](repeating: nil, count: animations.count)
        for (index, animation) in animations.enumerated() {
            client.render(animation, large) { [self] result in
                sent.withLock { errors[index] = error(result) }
                results[index].fulfill()
            }
        }
        awaitSent(3, waiting: 6)
        reply(.reply(LottieRenderReply.encode(Data(count: large.byteCount), duration: 0)))
        awaitSent(4, waiting: 5)
        reply(.failure(.internalError))
        awaitSent(5, waiting: 4)
        client.close(animations[5])
        reply(.failure(.cancelled))
        awaitSent(6, waiting: 2)
        reply(.crash)
        wait(for: results, timeout: 10)
        XCTAssertEqual(errors, [nil, .rejected(.internalError), .rejected(.cancelled), .connectionLost, .connectionLost, .invalidRequest, .connectionLost, .invalidRequest, .invalidRequest])
        sent.withLock { answers.removeAll() }
        awaitSent(6, inFlight: 0, waiting: 0)
        sent.withLock { isHeld = false }
        let next = try open(client)
        let tooLarge = try XCTUnwrap(LottieFrameBatch(frame: 2, count: 1, step: 1, width: 4096, height: 4097, bytesPerRow: 16384))
        XCTAssertEqual(error(wait { client.render(next, tooLarge, completion: $0) }), .invalidRequest)
        XCTAssertEqual(try wait { client.render(next, large, completion: $0) }.get().frames, [Data(repeating: 2, count: large.byteCount)])
    }

    func testOpenAnimationsKeepTheirHelper() throws {
        helpers.handle(helperName) { [unowned self] in serve($0, $1) }
        let helper = IsolatedHelper.lottieRender
        var limits = helper.limits
        limits.idleTime = 0.05
        let service = IsolatedTransport(helper: helper, backend: helpers, limits: limits), client = LottieIsolatedClient { service }
        let animation = try open(client)
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNoThrow(try render(client, animation).get())
        XCTAssertEqual(helpers.launchCount(of: helperName), 1)
        XCTAssertNoThrow(try wait { client.close(animation, completion: $0) }.get())
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertNoThrow(try wait { client.warmUp(completion: $0) }.get())
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
    }
}
