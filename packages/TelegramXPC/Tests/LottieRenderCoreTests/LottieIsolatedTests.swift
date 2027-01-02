import Foundation
import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

final class LottieIsolatedTests: XCTestCase {
    private final class Locked<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var value: T?
        func set(_ v: T?) { lock.withLock { value = v } }
        func get() -> T? { lock.withLock { value } }
    }

    private final class Animation: FakeLottieAnimation {
        var failing: Int32?
        var colors: [String] = []
        let lottieTiming: (start: Int32, end: Int32, fps: Int32)
        let lottieSize: (width: Int32, height: Int32) = (512, 256)

        init(end: Int32 = 30) { lottieTiming = (0, end, 30) }
        func setColor(_ color: LottieColorValue) { colors.append(color.keyPath) }

        func renderedFrame(_ index: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
            index == failing ? nil : Data(repeating: UInt8(index), count: Int(height) * Int(bytesPerRow))
        }
    }

    private let helperName = IsolatedHelper.lottieRender.name
    private let lock = NSLock()
    private var helpers = HeadlessIsolatedHelpers()
    private var cores: [FakeLottieHelper] = []
    private var animations: [Animation] = []
    private var renderCost: TimeInterval = 0.01
    private var ticks: TimeInterval = 0
    private var animationEnd: Int32 = 30
    private var openCount = 0
    private var renderCount = 0
    private var override: ((IsolatedHelperRequest) -> HeadlessIsolatedHelpers.Answer)?
    private var intercept: ((IsolatedHelperRequest, @escaping (HeadlessIsolatedHelpers.Answer) -> Void) -> Bool)?

    private func core() -> FakeLottieHelper {
        lock.withLock {
            while cores.count < helpers.launchCount(of: helperName) {
                let end = animationEnd
                cores.append(FakeLottieHelper(load: { [unowned self] in
                    guard $0.hasPrefix("animation") else { return nil }
                    let animation = Animation(end: end)
                    lock.withLock { animations.append(animation) }
                    return animation
                }, clock: { [unowned self] in
                    lock.withLock {
                        defer { ticks += renderCost }
                        return ticks
                    }
                }))
            }
            return cores[cores.count - 1]
        }
    }

    private func serve(_ request: IsolatedHelperRequest, _ answer: @escaping (HeadlessIsolatedHelpers.Answer) -> Void) {
        if let intercept = lock.withLock({ intercept }), intercept(request, answer) { return }
        if let override = lock.withLock({ override }) { return answer(override(request)) }
        lock.withLock {
            if request.operation == LottieOperation.open.id { openCount += 1 }
            if request.operation == LottieOperation.render.id { renderCount += 1 }
        }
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
                        colors: [LottieColorValue] = []) -> Result<([Data], TimeInterval), IsolatedServiceError> {
        let req = batch(frame, count, step)
        return wait { client.renderBytes(animation, req, colors: colors, completion: $0) }.map { (LottieRenderReply.frames($0.0, batch: req), $0.1) }
    }

    private func raw(_ payload: LottiePayload, on service: IsolatedService) -> Result<Data, IsolatedServiceError> {
        wait { service.submit(payload.operation.id, payload: payload.encode(), timeout: 5, completion: $0) }
    }

    func testBatchesRoundTripWithTheirRenderTime() throws {
        let (client, _) = makeClient()
        let animation = try open(client)
        XCTAssertEqual([animation.start, animation.end, animation.fps, animation.width, animation.height], [0, 30, 30, 512, 256])
        let batch = try render(client, animation, frame: 2, count: 3, step: 2).get()
        XCTAssertEqual(batch.0, [2, 4, 6].map { Data(repeating: $0, count: 32) })
        XCTAssertEqual(batch.1, 0.01, accuracy: 1e-6)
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
        var oversized = LottiePayload.render(id: animation.id, batch: batch(), colors: []).encode()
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
        XCTAssertEqual(error(raw(.render(id: closed.id, batch: batch(), colors: []), on: service)),
                       .rejected(.malformedInput))
        XCTAssertEqual(error(raw(.close(id: closed.id), on: service)), .rejected(.malformedInput))

        let first = try open(client)
        override = { _ in .crash }
        XCTAssertEqual(error(render(client, first)), .connectionLost)
        XCTAssertFalse(client.isLive(first))
        override = nil
        XCTAssertEqual(error(render(client, first)), .invalidRequest)
        XCTAssertEqual(error(raw(.render(id: first.id, batch: batch(), colors: []), on: service)),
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
            let (compromised, source, _) = makeSource()
            let other = try open(compromised)
            override = { _ in .unchecked(body) }
            XCTAssertEqual(error(render(compromised, other)), .invalidReply)
            XCTAssertFalse(compromised.isLive(other))
            XCTAssertEqual(source.block(other.key)?.isTerminal, true)
            override = nil
            let opens = openCount
            XCTAssertNil(makeSession(source, "again", Data("animation".utf8)))
            XCTAssertEqual(openCount, opens)
        }
    }

    func testACrashDisablesOnlyTheAnimationThatCausedIt() throws {
        let (client, source, _) = makeSource()
        let culprit = try open(client)
        override = { _ in .blamedCrash }
        XCTAssertEqual(error(render(client, culprit)), .crashed)
        XCTAssertFalse(client.isLive(culprit))
        override = nil
        XCTAssertNil(makeSession(source, "again", Data("animation".utf8)))
        XCTAssertEqual([openCount, helpers.launchCount(of: helperName)], [1, 1])
        XCTAssertNotNil(makeSession(source, "other"))
        XCTAssertEqual([openCount, helpers.launchCount(of: helperName)], [2, 2])
        XCTAssertEqual(notes, ["animation \(culprit.key) disabled for this session after attributed service failure while drawing it"])
    }

    func testABlamedFileIsNotOpenedAgainForItsNextLargeFrame() throws {
        let (client, source, sink) = makeSource()
        let reg = try XCTUnwrap(register(source, "large"))
        source.open(reg.key)
        XCTAssertTrue(sink.wait(.opened(reg.key)))
        let held = Locked<(HeadlessIsolatedHelpers.Answer) -> Void>(), sent = DispatchSemaphore(value: 0)
        interceptRenders { _, answer in
            held.set(answer)
            sent.signal()
        }
        defer { lock.withLock { intercept = nil } }
        for request: UInt64 in 1 ... 2 { source.frames(request, key: reg.key, first: Int(request), count: 1, step: 1, width: 4096, height: 2560) }
        XCTAssertEqual(sent.wait(timeout: .now() + 10), .success)
        try XCTUnwrap(held.get())(.blamedCrash)
        for request: UInt64 in 1 ... 2 { XCTAssertTrue(sink.wait(.framesFailed(request, .loadFailed)), "\(request)") }
        source.frames(3, key: reg.key, first: 0, count: 1, step: 1, width: 2, height: 2)
        XCTAssertTrue(sink.wait(.framesFailed(3, .loadFailed)))
        XCTAssertNoThrow(try wait { client.warmUp(completion: $0) }.get())
        XCTAssertEqual(lock.withLock { openCount }, 1)
        withExtendedLifetime(reg) {}
    }

    func testAHelperThatCannotStartIsNotHeldAgainstTheFile() throws {
        var limits = IsolatedHelper.lottieRender.limits
        limits.failedStartDelay = 0.05
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers, limits: limits), client = LottieIsolatedClient { service }
        let source = LottieFrameSource(client: client, maxInFlight: 16), data = Data("animation-early".utf8)
        client.log = { [unowned self] text in lock.withLock { logged.append(text) } }
        XCTAssertNil(makeSession(source, "early", data))
        XCTAssertEqual(notes, [])
        helpers.handle(helperName) { [unowned self] in serve($0, $1) }
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertNotNil(makeSession(source, "late", data))
    }

    func testBlamedCrashOnOpenAndCloseDisablesAnimation() throws {
        let (client, source, _) = makeSource()
        let openData = Data("animation-blame-open".utf8)
        override = { _ in .blamedCrash }
        XCTAssertEqual(error(wait { client.open(openData, completion: $0) }), .crashed)
        override = nil
        XCTAssertNil(makeSession(source, "again/open", openData))
        XCTAssertEqual(openCount, 0)

        let opened = try open(client, "animation-blame-close")
        override = { _ in .blamedCrash }
        XCTAssertEqual(error(wait { client.close(opened, completion: $0) }), .crashed)
        override = nil
        XCTAssertNil(makeSession(source, "again/close", Data("animation-blame-close".utf8)))
        XCTAssertEqual(openCount, 1)
        let keys = [LottieIsolatedClient.policyKey(for: openData), opened.key]
        XCTAssertEqual(notes, zip(keys, ["opening it", "closing it"]).map {
            "animation \($0) disabled for this session after attributed service failure while \($1)"
        })
    }

    func testOneLossIsASuspicionPerAnimation() throws {
        let (client, source, _) = makeSource()
        for text in ["was busy when the service died, while drawing it", "busy in 2 service crashes, last while drawing it (1)"] {
            let animation = try open(client)
            override = { _ in .crash }
            XCTAssertEqual(error(render(client, animation)), .connectionLost)
            override = nil
            XCTAssertEqual(notes.last, "animation \(animation.key) \(text)")
            XCTAssertEqual(source.block(animation.key)?.isPoisoned, false)
        }
        XCTAssertEqual(notes.count, 2)
    }

    func testOpenFinishingAfterDisableClosesHandle() throws {
        final class HoldOneOpen: IsolatedService {
            private let base: IsolatedService
            private let lock = NSLock()
            private var holdNext = false
            private var deferred: (() -> Void)?
            let held = DispatchSemaphore(value: 0)

            init(_ base: IsolatedService) { self.base = base }
            func holdNextOpen() { lock.withLock { holdNext = true } }
            func release() {
                let pending = lock.withLock { () -> (() -> Void)? in
                    defer { deferred = nil }
                    return deferred
                }
                pending?()
            }

            func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                        progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
                let isHeld = operation == LottieOperation.open.id && lock.withLock {
                    guard holdNext else { return false }
                    holdNext = false
                    deferred = {
                        _ = self.base.submit(operation, message: message, timeout: timeout, priority: priority, progress: progress, completion: completion)
                    }
                    return true
                }
                if isHeld {
                    held.signal()
                    return base.submit(.echo, message: IsolatedMessage(Data()), timeout: 0, priority: .user) { _ in }
                }
                return base.submit(operation, message: message, timeout: timeout, priority: priority, progress: progress, completion: completion)
            }

            func lease(onLoss: @escaping () -> Void) -> IsolatedLease { base.lease(onLoss: onLoss) }
            func endIfIdle() { base.endIfIdle() }
        }

        helpers.handle(helperName) { [unowned self] in serve($0, $1) }
        let gate = HoldOneOpen(service)
        let client = LottieIsolatedClient { gate }
        let source = LottieFrameSource(client: client, maxInFlight: 16), sink = Sink()
        source.attach(sink)
        let data = Data("animation-late-open".utf8)
        let culprit = try open(client, "animation-late-open")
        let closeDone = DispatchSemaphore(value: 0)
        lock.withLock {
            intercept = { [unowned self] req, ans in
                if helpers.launchCount(of: helperName) == 1, req.operation == LottieOperation.render.id {
                    ans(.blamedCrash)
                    return true
                }
                guard helpers.launchCount(of: helperName) == 2, req.operation == LottieOperation.close.id else { return false }
                switch core().answer(req) {
                case let .success(payload): ans(.reply(payload))
                case let .failure(code): ans(.failure(code))
                }
                closeDone.signal()
                return true
            }
        }
        defer { lock.withLock { intercept = nil } }

        let late = try XCTUnwrap(source.register(FrameSourceDescriptor(contentId: "late/open")) { done in
            done(FrameSourceLoaded(data: data))
            return nil
        })
        gate.holdNextOpen()
        source.open(late.key)
        XCTAssertEqual(gate.held.wait(timeout: .now() + 10), .success)
        XCTAssertEqual(error(render(client, culprit)), .crashed)
        gate.release()

        XCTAssertTrue(sink.wait(.openFailed(late.key, .loadFailed)))
        XCTAssertFalse(sink.events.contains(.opened(late.key)))
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
        XCTAssertEqual(closeDone.wait(timeout: .now() + 30), .success)
        XCTAssertEqual(cores.last?.instanceCount, 0)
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
        func awaitSent(_ expected: Int, inFlight: Int = 3) {
            sent.withLock { while count < expected, sent.wait(until: Date(timeIntervalSinceNow: 10)) {} }
            XCTAssertEqual(sent.withLock { [count, answers.count] }, [expected, inFlight])
        }
        let results = animations.map { _ in expectation(description: "answered") }
        var errors = [IsolatedServiceError?](repeating: nil, count: animations.count)
        for (index, animation) in animations.enumerated() {
            client.renderBytes(animation, large) { [self] result in
                sent.withLock { errors[index] = error(result) }
                results[index].fulfill()
            }
        }
        awaitSent(3)
        reply(.reply(renderReply(Data(count: large.byteCount), duration: 0)))
        awaitSent(4)
        reply(.failure(.internalError))
        awaitSent(5)
        client.close(animations[5])
        reply(.failure(.cancelled))
        awaitSent(6)
        reply(.crash)
        wait(for: results, timeout: 10)
        XCTAssertEqual(errors, [nil, .rejected(.internalError), .rejected(.cancelled), .connectionLost, .connectionLost, .invalidRequest, .connectionLost, .invalidRequest, .invalidRequest])
        sent.withLock { answers.removeAll() }
        awaitSent(6, inFlight: 0)
        sent.withLock { isHeld = false }
        let next = try open(client)
        let tooLarge = try XCTUnwrap(LottieFrameBatch(frame: 2, count: 1, step: 1, width: 4096, height: 4097, bytesPerRow: 16384))
        XCTAssertEqual(error(wait { client.renderBytes(next, tooLarge, completion: $0) }), .invalidRequest)
        XCTAssertEqual(try wait { client.renderBytes(next, large, completion: $0) }.get().0, Data(repeating: 2, count: large.byteCount))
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

    private final class Sink: FrameSourceSink {
        enum Event: Equatable {
            case opened(String)
            case openFailed(String, FrameSourceFailure)
            case frames(UInt64, Data)
            case framesFailed(UInt64, FrameSourceFailure)
        }

        private let cond = NSCondition()
        var events: [Event] = []

        func opened(_ key: String, info: FrameSourceInfo) { push(.opened(key)) }
        func openFailed(_ key: String, reason: FrameSourceFailure) { push(.openFailed(key, reason)) }
        var onFrame: (() -> Void)?
        func frames(_ request: UInt64, pixels: FrameSourcePixels) {
            push(.frames(request, pixels.bytes))
            onFrame?()
        }
        func framesFailed(_ request: UInt64, reason: FrameSourceFailure) { push(.framesFailed(request, reason)) }

        private func push(_ event: Event) {
            cond.withLock {
                events.append(event)
                cond.broadcast()
            }
        }

        func wait(_ expected: Event, timeout: TimeInterval = 5) -> Bool {
            let limit = Date(timeIntervalSinceNow: timeout)
            return cond.withLock {
                while !events.contains(expected) { if !cond.wait(until: limit) { return events.contains(expected) } }
                return true
            }
        }
    }

    private var logged: [String] = []
    private var notes: [String] { lock.withLock { logged } }

    private func makeSource(end: Int32 = 30) -> (LottieIsolatedClient, LottieFrameSource, Sink) {
        animationEnd = end
        let (client, _) = makeClient()
        client.log = { [unowned self] text in lock.withLock { logged.append(text) } }
        let source = LottieFrameSource(client: client, maxInFlight: 16)
        let sink = Sink()
        source.attach(sink)
        return (client, source, sink)
    }

    private func register(_ source: LottieFrameSource, _ id: String, mirror: Bool = false) -> FrameSourceRegistration? {
        let bytes = Data("animation-\(id)".utf8)
        return source.register(FrameSourceDescriptor(contentId: id, mirror: mirror)) { done in
            done(FrameSourceLoaded(data: bytes))
            return nil
        }
    }

    private func makeSession(
        _ source: LottieFrameSource,
        _ id: String,
        _ data: Data? = nil,
        colors: [FrameSourceKeyPathColor] = [],
        cache: Bool = false,
        maxOut: Int = 8 * 1024 * 1024,
        timeout: TimeInterval = 5,
        main: Bool = true
    ) -> LottieFrameSourceSession? {
        LottieFrameSourceSession(
            source: source,
            descriptor: FrameSourceDescriptor(contentId: id, keyPathColors: colors),
            data: data ?? Data("animation-\(id)".utf8),
            cache: cache,
            maximumOutputSize: maxOut,
            timeout: timeout,
            allowMainThread: main
        )
    }

    private func interceptRenders(_ limit: Int? = nil, _ handle: @escaping (IsolatedHelperRequest, @escaping (HeadlessIsolatedHelpers.Answer) -> Void) -> Void) {
        var remaining = limit
        lock.withLock {
            intercept = { [unowned self] req, ans in
                guard req.operation == LottieOperation.render.id else { return false }
                let allowed = lock.withLock { () -> Bool in
                    guard let left = remaining else { return true }
                    guard left > 0 else { return false }
                    remaining = left - 1
                    return true
                }
                guard allowed else { return false }
                handle(req, ans)
                return true
            }
        }
    }

    func testFrameSourceBorderOpenMultiSinkCacheParkTwentyByteReplyAndInstall() throws {
        let (_, source, sink) = makeSource(end: 2)
        let legacyReg = try XCTUnwrap(register(source, "legacy/20"))
        lock.withLock {
            override = { _ in
                let legacy = IsolatedWriter.write { w in
                    w.put(Int64(1))
                    for v in [Int32(0), Int32(30), Int32(30)] { w.put(v) }
                }
                XCTAssertEqual(legacy.count, 20)
                return .unchecked(legacy)
            }
        }
        source.open(legacyReg.key)
        XCTAssertTrue(sink.wait(.openFailed(legacyReg.key, .invalidReply)))
        lock.withLock { override = nil }

        let second = Sink()
        source.attach(second)
        let reg = try XCTUnwrap(register(source, "border/cache"))
        XCTAssertNil(LottieFrameSourceSession(source: source, descriptor: FrameSourceDescriptor(contentId: "main"), data: Data("animation-main".utf8)))
        source.open(reg.key)
        source.open(reg.key)
        XCTAssertTrue(sink.wait(.opened(reg.key)) && second.wait(.opened(reg.key)))
        XCTAssertEqual(lock.withLock { openCount }, 1)
        let expected = Data(repeating: 0, count: 12) + Data(repeating: 1, count: 12)
        source.frames(1, key: reg.key, first: 0, count: 2, step: 1, width: 3, height: 1, cache: false)
        XCTAssertTrue(sink.wait(.frames(1, expected)) && second.wait(.frames(1, expected)))
        source.detach(second)
        let session = try XCTUnwrap(makeSession(source, "border/session-cache", cache: true))
        var buf = [UInt8](repeating: 0, count: 12)
        XCTAssertTrue(session.render(frame: 0, pixels: &buf, width: 3, height: 1, bytesPerRow: 12))
        session.park()
        let rendersBefore = lock.withLock { renderCount }
        XCTAssertTrue(session.render(frame: 0, pixels: &buf, width: 3, height: 1, bytesPerRow: 12))
        XCTAssertEqual(lock.withLock { renderCount }, rendersBefore)
        XCTAssertEqual(second.events.count, 2)

        let previous = FrameSource.shared
        defer { FrameSource.install(previous) }
        FrameSource.install(nil)
        let pool = LottieRenderPool.install()
        XCTAssertTrue(FrameSource.shared === pool.frameSource)
        withExtendedLifetime((legacyReg, reg)) {}
    }

    func testAMirroredFrameIsTurnedOnceAndStaysTurnedInTheCache() throws {
        let (_, source, sink) = makeSource(end: 2)
        interceptRenders { _, answer in answer(.reply(renderReply(Data(0 ..< 48), duration: 0.01))) }
        let turned = Data([2, 1, 0, 5, 4, 3, 8, 7, 6, 11, 10, 9].flatMap { pixel in (0 ..< 4).map { UInt8(pixel * 4 + $0) } })
        for (request, cache) in [(UInt64(1), false), (2, true)] {
            let reg = try XCTUnwrap(register(source, "mirror/\(cache)", mirror: true))
            source.open(reg.key)
            XCTAssertTrue(sink.wait(.opened(reg.key)))
            source.frames(request, key: reg.key, first: 0, count: 2, step: 1, width: 3, height: 2, cache: cache)
            XCTAssertTrue(sink.wait(.frames(request, turned)))
            var pixels = [UInt8](repeating: 0, count: 24)
            XCTAssertEqual(source.readCachedFrame(key: reg.key, frame: 1, width: 3, height: 2, into: &pixels), cache)
            if cache { XCTAssertEqual(Data(pixels), turned.suffix(24)) }
        }
    }

    func testFrameSourceCleanLoopAndTemporaryPoison() throws {
        var now: TimeInterval = 100, request: UInt64 = 0
        let (_, source, sink) = makeSource(end: 2)
        source.clock = { now }
        let reg = try XCTUnwrap(register(source, "a3/clean")), key = LottieIsolatedClient.policyKey(for: Data("animation-a3/clean".utf8))
        source.open(reg.key)
        XCTAssertTrue(sink.wait(.opened(reg.key)))
        let session = try XCTUnwrap(makeSession(source, "a3/session", Data("animation-a3/clean".utf8)))
        var pixels = [UInt8](repeating: 0, count: 16)
        func draw(_ frame: Int, cost: TimeInterval = 0.015625, isBlocked: Bool = false) -> Bool {
            request += 1
            renderCost = cost
            source.frames(request, key: reg.key, first: frame, count: 1, step: 1, width: 2, height: 2)
            return sink.wait(isBlocked ? .framesFailed(request, .helperLost) : .frames(request, Data(repeating: UInt8(frame), count: 16)))
        }
        XCTAssertTrue(draw(1, cost: 0.625))
        now += 1
        for frame in [0, 1, 0] { XCTAssertTrue(draw(frame)) }
        for _ in 1 ... 3 { XCTAssertTrue(draw(1, cost: 0.625)) }
        XCTAssertEqual(notes, ["slow render 625 ms for 1 frames (1)", "slow render 625 ms for 1 frames (1)", "slow render 625 ms for 1 frames (2)",
                               "blocked for 15 s after 3 failures, last: slow render 625 ms for 1 frames"].map { "animation \(key) \($0)" })
        for (wait, isBlocked) in [(0.0, true), (14.9, true), (0.1, false)] {
            now += wait
            XCTAssertEqual(source.isPoisoned(key: reg.key), isBlocked)
            XCTAssertFalse(source.hasTerminalFailure(key: reg.key))
            let opens = openCount
            XCTAssertTrue(draw(0, isBlocked: isBlocked))
            XCTAssertEqual(openCount, isBlocked ? opens : opens + 1)
            XCTAssertEqual(session.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8), !isBlocked)
            XCTAssertFalse(session.hasTerminalFailure)
        }
    }

    func testTwoSizesRefusedAtOnceCountAsOneFailure() throws {
        let (_, source, sink) = makeSource()
        let reg = try XCTUnwrap(register(source, "sizes")), key = LottieIsolatedClient.policyKey(for: Data("animation-sizes".utf8))
        source.open(reg.key)
        XCTAssertTrue(sink.wait(.opened(reg.key)))
        var held: [(HeadlessIsolatedHelpers.Answer) -> Void] = []
        let sent = DispatchSemaphore(value: 0)
        interceptRenders(2) { [unowned self] _, answer in
            lock.withLock { held.append(answer) }
            sent.signal()
        }
        defer { lock.withLock { intercept = nil } }
        for request: UInt64 in 1 ... 2 { source.frames(request, key: reg.key, first: 0, count: 1, step: 1, width: 2 * Int32(request), height: 2) }
        for _ in 1 ... 2 { XCTAssertEqual(sent.wait(timeout: .now() + 10), .success) }
        for answer in lock.withLock({ held }) { answer(.failure(.internalError)) }
        for request: UInt64 in 1 ... 2 { XCTAssertTrue(sink.wait(.framesFailed(request, .helperLost)), "\(request)") }
        XCTAssertEqual(notes, ["animation \(key) render refused after open (1)"])
        withExtendedLifetime(reg) {}
    }

    func testFrameSourceIdleHelperLossReopensOnceWhileLiveInvalidRequestDoesNotRetry() throws {
        let (_, source, sink) = makeSource()
        let regA = try XCTUnwrap(register(source, "idle/a"))
        source.open(regA.key)
        XCTAssertTrue(sink.wait(.opened(regA.key)))
        helpers.crash(helperName)
        let deadline = Date(timeIntervalSinceNow: 2)
        while helpers.isRunning(helperName) && Date() < deadline { Thread.sleep(forTimeInterval: 0.005) }
        Thread.sleep(forTimeInterval: 0.02)
        let opensBefore = lock.withLock { openCount }
        source.frames(2, key: regA.key, first: 0, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(sink.wait(.frames(2, Data(repeating: 0, count: 32))))
        XCTAssertEqual(lock.withLock { openCount }, opensBefore + 1)
        source.frames(3, key: regA.key, first: 99, count: 1, step: 1, width: 4, height: 2)
        XCTAssertTrue(sink.wait(.framesFailed(3, .invalidRequest)))
        XCTAssertEqual(lock.withLock { openCount }, opensBefore + 1)
        withExtendedLifetime(regA) {}
    }

    func testSource5ProtocolViolationAndRenderRefusalReopenWithoutPermanentDeath() throws {
        let (_, source, _) = makeSource(end: 30)
        let dataA = Data("animation-pvA".utf8)
        let dataB = Data("animation-pvB".utf8)
        let keyA = LottieIsolatedClient.policyKey(for: dataA)
        let sA = try XCTUnwrap(makeSession(source, "s5/pvA", dataA, colors: [FrameSourceKeyPathColor(keyPath: "**", color: FrameSourceColor(red: 0.1, green: 0.5, blue: 0.9))]))
        let sB = try XCTUnwrap(makeSession(source, "s5/pvB", dataB))
        var pixels = [UInt8](repeating: 0, count: 16)
        defer { lock.withLock { intercept = nil } }

        XCTAssertTrue(sA.render(frame: 5, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        lock.withLock { override = { _ in .crash } }
        XCTAssertFalse(sA.render(frame: 9, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertEqual(helpers.launchCount(of: helperName), 1)
        XCTAssertEqual(notes, ["animation \(keyA) was busy when the service died, while drawing it"])
        lock.withLock { override = nil }
        XCTAssertTrue(sA.render(frame: 5, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)

        interceptRenders(1) { _, ans in ans(.bytes(Data([0xff, 0xff, 0xff, 0xff]))) }
        XCTAssertFalse(sA.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertFalse(sA.hasTerminalFailure)
        XCTAssertEqual(notes.dropFirst(), ["animation \(keyA) busy in 2 service crashes, last while drawing it (1)"])
        XCTAssertEqual(helpers.launchCount(of: helperName), 2)
        XCTAssertTrue(sA.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertEqual(helpers.launchCount(of: helperName), 3)
        XCTAssertTrue(sB.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertFalse(sB.hasTerminalFailure)

        for code: IsolatedFailureCode in [.internalError, .malformedInput] {
            let opensBefore = lock.withLock { openCount }
            interceptRenders(1) { _, ans in ans(.failure(code)) }
            let frame: Int32 = code == .internalError ? 1 : 10
            XCTAssertFalse(sA.render(frame: frame, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
            XCTAssertFalse(sA.hasTerminalFailure)
            XCTAssertTrue(sA.render(frame: frame, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
            XCTAssertEqual(lock.withLock { openCount }, opensBefore + 1)
        }

        let freshData = Data("animation-fresh-refuse".utf8)
        let freshKey = LottieIsolatedClient.policyKey(for: freshData)
        let fresh = try XCTUnwrap(makeSession(source, "s5/fresh", freshData))
        interceptRenders(1) { _, ans in ans(.failure(.internalError)) }
        XCTAssertFalse(fresh.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        XCTAssertEqual(notes.dropFirst(2), ["animation \(freshKey) render refused after open (1)"])
        XCTAssertTrue(fresh.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
    }

    func testRepeatedLossesStopTheHelperForTheMinuteThroughFrameSource() throws {
        let (_, source, _) = makeSource(end: 30)
        let limit = IsolatedHelper.lottieRender.limits.maximumLossesPerMinute
        var pixels = [UInt8](repeating: 0, count: 16)
        let renderers = try (0 ... limit).map { try XCTUnwrap(makeSession(source, "lim/\($0)", timeout: 0.2)) }
        interceptRenders { _, ans in ans(.crash) }
        defer { lock.withLock { intercept = nil } }
        for index in 0 ..< limit {
            XCTAssertFalse(renderers[index].render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0.2), "round \(index)")
        }
        XCTAssertEqual(helpers.launchCount(of: helperName), limit)
        XCTAssertFalse(renderers[limit].render(frame: 1, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0.2))
        XCTAssertNil(makeSession(source, "lim/new", timeout: 0.2))
        XCTAssertEqual(helpers.launchCount(of: helperName), limit)
        XCTAssertEqual(source.block(LottieIsolatedClient.policyKey(for: Data("animation-lim/\(limit)".utf8)))?.isPoisoned, false)
    }

    func testSource5UncachedSessionBatchesUpToFourFramesAndAttachNil() throws {
        let (_, source, _) = makeSource(end: 30)
        let session = try XCTUnwrap(makeSession(source, "s5/batch"))
        var pixels = [UInt8](repeating: 0, count: 16)
        let beforeRenders = lock.withLock { renderCount }
        for frame: Int32 in 0 ..< 5 {
            XCTAssertTrue(session.render(frame: frame, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
            XCTAssertEqual(pixels[0], UInt8(frame))
        }
        XCTAssertEqual(lock.withLock { renderCount } - beforeRenders, 2)

        source.attach(nil)
        XCTAssertTrue(session.render(frame: 6, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0.5))
        XCTAssertEqual(pixels[0], 6)
    }

    private func holdOpen() -> (Locked<() -> Void>, DispatchSemaphore) {
        let release = Locked<() -> Void>(), closed = DispatchSemaphore(value: 0)
        lock.withLock {
            intercept = { [unowned self] request, answer in
                guard case let .success(body) = core().answer(request) else { return false }
                if request.operation == LottieOperation.open.id { release.set { answer(.reply(body)) } }
                else {
                    answer(.reply(body))
                    if request.operation == LottieOperation.close.id { closed.signal() }
                }
                return true
            }
        }
        return (release, closed)
    }

    func testCancelledRunningOpenClosesLateHandleWithoutStrike() throws {
        let (_, source, _) = makeSource()
        let (release, closed) = holdOpen()
        XCTAssertNil(makeSession(source, "late", timeout: 0.5))
        try XCTUnwrap(release.get())()
        XCTAssertEqual(closed.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(core().instanceCount, 0)
        XCTAssertEqual(notes, [])
    }

    func testSource5RenderWaitingRetriesDeadlineLateFrameMainThreadAndCloseDuringLoad() throws {
        let (_, source, sink) = makeSource(end: 30)
        XCTAssertNil(makeSession(source, "s5/limit", Data("animation-oversized".utf8), maxOut: 4))
        let session = try XCTUnwrap(makeSession(source, "s5/wait", Data("animation-wait".utf8), cache: true, maxOut: 1024))
        interceptRenders(2) { _, ans in ans(.failure(.resourceLimit)) }
        defer { lock.withLock { intercept = nil } }
        var pixels = [UInt8](repeating: 0, count: 16)
        XCTAssertTrue(session.renderWaiting(frame: 1, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 2))
        XCTAssertEqual(pixels[0], 1)

        interceptRenders { _, ans in ans(.failure(.resourceLimit)) }
        let tDeadline = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(session.renderWaiting(frame: 2, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0.08))
        let elapsed = ProcessInfo.processInfo.systemUptime - tDeadline
        XCTAssertGreaterThanOrEqual(elapsed, 0.06)
        XCTAssertLessThan(elapsed, 0.5)

        let late = Locked<() -> Void>()
        let delivered = DispatchSemaphore(value: 0)
        sink.onFrame = { delivered.signal() }
        interceptRenders(1) { [unowned self] req, ans in late.set { self.serve(req, ans) } }
        XCTAssertFalse(session.render(frame: 3, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0.1))
        lock.withLock { intercept = nil }
        try XCTUnwrap(late.get())()
        XCTAssertEqual(delivered.wait(timeout: .now() + 5), .success)
        XCTAssertTrue(session.render(frame: 3, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 0))
        XCTAssertEqual(pixels[0], 3)
        XCTAssertTrue(session.render(frame: 4, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 2))
        XCTAssertEqual(pixels[0], 4)

        for frame in 0 ..< session.endFrame() {
            XCTAssertTrue(session.render(frame: frame, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8))
        }
        session.park()
        let (resume, _) = holdOpen()
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(session.renderWaiting(frame: 20, pixels: &pixels, width: 1, height: 1, bytesPerRow: 4, timeout: 0.3))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.6)
        lock.withLock { intercept = nil }
        try XCTUnwrap(resume.get())()

        let bgSession = Locked<LottieFrameSourceSession>()
        let openedOnBg = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            bgSession.set(self.makeSession(source, "s5/main", Data("animation-main-guard".utf8), cache: true, main: false))
            openedOnBg.signal()
        }
        XCTAssertEqual(openedOnBg.wait(timeout: .now() + 30), .success)
        let mainGuarded = try XCTUnwrap(bgSession.get())
        let rendersBeforeMain = lock.withLock { renderCount }
        let tMain = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(mainGuarded.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 5))
        XCTAssertFalse(mainGuarded.renderWaiting(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 5))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - tMain, 0.05)
        XCTAssertEqual(lock.withLock { renderCount }, rendersBeforeMain)

        let cachedOnBg = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            var buf = [UInt8](repeating: 0, count: 16)
            _ = mainGuarded.render(frame: 0, pixels: &buf, width: 2, height: 2, bytesPerRow: 8, timeout: 2)
            cachedOnBg.signal()
        }
        XCTAssertEqual(cachedOnBg.wait(timeout: .now() + 30), .success)
        XCTAssertTrue(mainGuarded.render(frame: 0, pixels: &pixels, width: 2, height: 2, bytesPerRow: 8, timeout: 5))

        let bytesBefore = source.pendingLoadCounts.bytes
        let resolveEntered = DispatchSemaphore(value: 0)
        let resolveRelease = DispatchSemaphore(value: 0)
        source.resolve("late") { _ in
            resolveEntered.signal()
            _ = resolveRelease.wait(timeout: .now() + 30)
            return FrameSourceResolved(descriptor: FrameSourceDescriptor(contentId: "late/pic")) { done in
                done(FrameSourceLoaded(data: Data("animation-late".utf8)))
                return nil
            }
        }
        source.open("late.pic")
        XCTAssertEqual(resolveEntered.wait(timeout: .now() + 30), .success)
        source.close("late.pic")
        resolveRelease.signal()

        let loadEntered = DispatchSemaphore(value: 0)
        let loadRelease = DispatchSemaphore(value: 0)
        let loadReg = try XCTUnwrap(source.register(FrameSourceDescriptor(contentId: "s5/closeload")) { done in
            loadEntered.signal()
            DispatchQueue.global().async {
                _ = loadRelease.wait(timeout: .now() + 30)
                done(FrameSourceLoaded(data: Data("animation-closeload".utf8)))
            }
            return nil
        })
        source.open(loadReg.key)
        XCTAssertEqual(loadEntered.wait(timeout: .now() + 30), .success)
        source.close(loadReg.key)
        loadRelease.signal()
        Thread.sleep(forTimeInterval: 0.05)
        XCTAssertEqual(source.pendingLoadCounts.resolved, 0)
        XCTAssertEqual(source.pendingLoadCounts.bytes, bytesBefore)
        withExtendedLifetime(loadReg) {}
    }
}
