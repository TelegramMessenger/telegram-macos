import IsolatedBulk
@testable import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

private final class ScriptedLottie {
    typealias Answer = HeadlessIsolatedHelpers.Answer
    enum Mode { case answer(duration: TimeInterval = 0.01, delay: TimeInterval = 0), hold, raw(Answer) }

    let helpers = HeadlessIsolatedHelpers()
    private let lock = NSLock()
    private var nextID: Int64 = 1000
    private var names: [Int64: String] = [:]
    private var timing: (Int32, Int32, Int32) = (0, 30, 30)
    private var openMode = Mode.answer()
    private var modes: [String: Mode] = [:]
    private var closeModes: [String: Mode] = [:]
    private var held: [(Answer) -> Void] = []
    private(set) var opened: [String] = []
    private(set) var closed: [String] = []
    private(set) var batches: [LottieFrameBatch] = []
    private(set) var attaches = 0

    init() { helpers.handle(name) { [weak self] in self?.serve($0, $1) } }

    private let name = IsolatedHelper.lottieRender.name
    var launches: Int { helpers.launchCount(of: name) }
    func read<T>(_ body: (ScriptedLottie) -> T) -> T { lock.withLock { body(self) } }
    func setTiming(_ start: Int32, _ end: Int32, _ fps: Int32) { lock.withLock { timing = (start, end, fps) } }
    func setOpen(_ mode: Mode) { lock.withLock { openMode = mode } }
    func set(_ name: String, _ mode: Mode) { lock.withLock { modes[name] = mode } }
    func setClose(_ name: String, _ mode: Mode) { lock.withLock { closeModes[name] = mode } }
    func clear() { lock.withLock { (opened, closed, batches, attaches) = ([], [], [], 0) } }
    var heldCount: Int { read { $0.held.count } }

    func release(_ answer: Answer) {
        let waiting = lock.withLock { () -> [(Answer) -> Void] in
            defer { held = [] }
            return held
        }
        waiting.forEach { $0(answer) }
    }

    func makePool(timeout: TimeInterval = 5) -> LottieRenderPool {
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers, frameSurface: XPCFrameSurface.self)
        let pool = LottieRenderPool(client: LottieIsolatedClient { service })
        pool.isMainThread = { false }
        pool.timeout = timeout
        return pool
    }

    private func serve(_ request: IsolatedHelperRequest, _ answer: @escaping (Answer) -> Void) {
        guard let payload = LottieOperation(request.operation).flatMap({ LottiePayload($0, body: request.payload) }) else { return answer(.failure(.malformedInput)) }
        let (mode, reply) = lock.withLock { () -> (Mode, (TimeInterval) -> Answer) in
            switch payload {
            case let .open(input, _):
                let text = String(decoding: input, as: UTF8.self)
                nextID += 1
                names[nextID] = text
                opened.append(text)
                var body = IsolatedWriter()
                body.put(nextID)
                for value in [timing.0, timing.1, timing.2] { body.put(value) }
                return (openMode, { _ in .unchecked(body.data) })
            case let .render(id, batch, _, target):
                batches.append(batch)
                if target == .newSurface { attaches += 1 }
                return (names[id].map { modes[$0] ?? .answer() } ?? .raw(.failure(.malformedInput)), { .unchecked(LottieRenderReply.encode(Data(), duration: $0)) })
            case let .close(id):
                let text = names[id] ?? ""
                closed.append(text)
                return (closeModes[text] ?? .answer(), { _ in .reply(Data()) })
            default:
                return (.answer(), { _ in .reply(Data()) })
            }
        }
        switch mode {
        case let .answer(duration, delay):
            DispatchQueue.global().asyncAfter(deadline: .now() + delay) { answer(reply(duration)) }
        case .hold: lock.withLock { held.append(answer) }
        case let .raw(value): answer(value)
        }
    }
}

final class LottieRenderFailureTests: XCTestCase {
    func testAByteOnlyBackendDeclinesTheSurfaceType() {
        let helpers = HeadlessIsolatedHelpers(carriesAttachments: false)
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers, frameSurface: XPCFrameSurface.self)
        XCTAssertNil(service.frameSurface)
    }

    private let script = ScriptedLottie()

    private func make(_ pool: LottieRenderPool, _ name: String) -> LottieRemoteRenderer? { pool.makeRenderer(data: Data(name.utf8)) }
    private func key(_ name: String) -> Int { LottieRenderPolicy.key(for: Data(name.utf8)) }

    @discardableResult
    private func render(_ renderer: LottieRemoteRenderer, _ frame: Int32) -> Bool {
        var pixels = [UInt8](repeating: 0, count: 32 * 128)
        return renderer.renderFrameIfPossible(with: frame, pixels: &pixels, width: 32, height: 32, bytesPerRow: 128)
    }

    private func renderWaiting(_ renderer: LottieRemoteRenderer, _ frame: Int32, _ timeout: TimeInterval) -> Bool {
        var pixels = [UInt8](repeating: 0, count: 32 * 128)
        return renderer.renderFrameWaiting(with: frame, pixels: &pixels, width: 32, height: 32, bytesPerRow: 128, timeout: timeout)
    }

    private func waitUntil(_ timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + timeout
        while ProcessInfo.processInfo.systemUptime < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.005)
        }
        return condition()
    }

    private func onBackground<T>(_ body: @escaping () -> T) -> T {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { result = body(); done.signal() }
        done.wait()
        return result!
    }

    private func crash(_ renderers: [LottieRemoteRenderer], _ names: [String], _ answer: ScriptedLottie.Answer = .crash) {
        for name in names { script.set(name, .hold) }
        let done = DispatchGroup()
        for renderer in renderers { DispatchQueue.global().async(group: done) { XCTAssertFalse(self.render(renderer, 0)) } }
        XCTAssertTrue(waitUntil { script.heldCount == renderers.count })
        script.release(answer)
        XCTAssertEqual(done.wait(timeout: .now() + 3), .success)
        for name in names { script.set(name, .answer()) }
    }

    func testALateOpenIsClosedWithoutAStrike() {
        let pool = script.makePool(timeout: 0.1)
        script.setOpen(.answer(delay: 0.3))
        XCTAssertNil(make(pool, "late"))
        XCTAssertTrue(waitUntil { script.read { $0.closed } == Array(repeating: "late", count: LottieRenderPool.openAttempts) })
        XCTAssertEqual(pool.policy.failureCount(key("late")), 0)
    }

    func testAFullHelperIsNotTheAnimationsFault() {
        let pool = script.makePool()
        script.setOpen(.raw(.failure(.resourceLimit)))
        XCTAssertNil(make(pool, "full"))
        XCTAssertEqual(script.read { $0.opened }.count, 1)
        XCTAssertEqual(pool.policy.failureCount(key("full")), 0)
        script.setOpen(.answer())
        let renderer = make(pool, "full")
        script.set("full", .raw(.failure(.resourceLimit)))
        for frame: Int32 in 0 ..< 4 { XCTAssertEqual(renderer.map { render($0, frame) }, false) }
        script.set("full", .answer())
        XCTAssertEqual(renderer.map { render($0, 4) }, true)
        XCTAssertEqual(script.read { $0.opened }.count, 2)
        XCTAssertEqual(script.read { $0.closed }, [])
        XCTAssertEqual([pool.policy.failureCount(key("full")), pool.policy.suspicionCount(key("full"))], [0, 0])
    }

    func testInvalidTimingEndsTheHelperAndDisablesTheAnimation() throws {
        let last = LottieRenderLimits.maximumFrameIndex
        for (index, (start, end, fps)) in [(Int32.min, 30, 30), (-1, 30, 30), (0, .max, 30), (10, 5, 30), (0, last + 1, 30), (0, 30, 0), (0, 30, 241)].enumerated() as EnumeratedSequence<[(Int32, Int32, Int32)]> {
            let script = ScriptedLottie(), pool = script.makePool()
            script.setTiming(start, end, fps)
            XCTAssertNil(make(pool, "invalid \(index)"))
            XCTAssertEqual(script.read { $0.opened }.count, 1)
            XCTAssertTrue(pool.policy.hasTerminalFailure(key("invalid \(index)")))
        }
        script.setTiming(0, last, 240)
        let valid = try XCTUnwrap(make(script.makePool(), "valid"))
        XCTAssertEqual([valid.endFrame(), valid.fps()], [last, 240])
    }

    func testAnUnattributedCrashOnlySuspectsTheAnimationsItWasDrawing() throws {
        let pool = script.makePool(), busy = try XCTUnwrap(make(pool, "busy")), idle = try XCTUnwrap(make(pool, "idle"))
        crash([busy], ["busy"])
        XCTAssertEqual([pool.policy.suspicionCount(busy.key), pool.policy.suspicionCount(idle.key)], [1, 0])
        XCTAssertEqual([pool.policy.failureCount(busy.key), pool.policy.failureCount(idle.key)], [0, 0])
        XCTAssertTrue(render(busy, 1) && render(idle, 1))
        XCTAssertEqual(script.launches, 2)

        let trio = try ["a", "b", "c"].map { try XCTUnwrap(make(pool, $0)) }
        for renderer in trio {
            for _ in 1 ..< LottieRenderPolicy.failuresBeforePoisoned { pool.policy.recordFailure(renderer.key) }
            pool.policy.recordSuspicion(renderer.key, "earlier")
        }
        crash(trio, ["a", "b", "c"])
        XCTAssertEqual(trio.filter { pool.policy.isPoisoned($0.key) }.count, 1)
    }

    func testABlamedCrashDisablesEveryRendererOfThatAnimation() throws {
        let pool = script.makePool(), first = try XCTUnwrap(make(pool, "twin")), second = try XCTUnwrap(make(pool, "twin")), other = try XCTUnwrap(make(pool, "other"))
        XCTAssertTrue(render(second, 0) && render(second, 1))
        XCTAssertTrue(second.hasCachedBatch)
        let check = first.terminalFailureCheck
        XCTAssertFalse(check())
        crash([first], ["twin"], .blamedCrash)
        XCTAssertTrue(check() && first.hasTerminalFailure && second.hasTerminalFailure && !other.hasTerminalFailure)
        XCTAssertFalse(render(first, 1) || render(second, 2))
        XCTAssertNil(make(pool, "twin"))
        XCTAssertNil(pool.makeRenderer(data: Data("twin".utf8), options: LottieRenderOptions(fitzModifier: 3, color: [1, 0, 0])))
        XCTAssertTrue(render(other, 1))
    }

    func testACrashWhileOpeningOrClosingIsBlamedOnTheAnimation() throws {
        let pool = script.makePool()
        script.setOpen(.raw(.blamedCrash))
        XCTAssertNil(make(pool, "opening"))
        XCTAssertTrue(pool.policy.hasTerminalFailure(key("opening")))
        XCTAssertEqual(script.read { $0.opened }, ["opening"])
        script.setOpen(.answer())
        script.setClose("closing", .raw(.blamedCrash))
        XCTAssertNotNil(make(pool, "closing"))
        XCTAssertTrue(waitUntil { pool.policy.hasTerminalFailure(key("closing")) })
        XCTAssertNotNil(make(pool, "next"))
    }

    func testAHostileRenderReplyDisablesTheAnimation() throws {
        for body in [Data(), Data(count: 7), Data(repeating: 0xff, count: 8), Data(count: 9)] {
            let script = ScriptedLottie(), pool = script.makePool(), renderer = try XCTUnwrap(make(pool, "hostile"))
            script.set("hostile", .raw(.unchecked(body)))
            XCTAssertFalse(render(renderer, 0))
            XCTAssertEqual(renderer.hasTerminalFailure, body.count < 9)
            XCTAssertEqual(pool.policy.suspicionCount(renderer.key), body.count < 9 ? 0 : 1)
            XCTAssertNotNil(make(pool, "next"))
        }
    }

    func testAnOpenThatFinishesAfterItsAnimationWasDisabledIsClosed() {
        let pool = script.makePool()
        script.setOpen(.hold)
        let done = DispatchGroup()
        DispatchQueue.global().async(group: done) { XCTAssertNil(self.make(pool, "disabled")) }
        XCTAssertTrue(waitUntil { script.heldCount == 1 })
        pool.policy.recordCulprit(key("disabled"), "test")
        script.release(.reply(LottieOpenReply(id: 7, start: 0, end: 30, fps: 30)!.encode()))
        XCTAssertEqual(done.wait(timeout: .now() + 3), .success)
        XCTAssertTrue(waitUntil { script.read { $0.closed }.count == 1 })
        XCTAssertEqual(script.read { $0.opened }.count, 1)
    }

    func testSlowRendersAreStrikesButQueueTimeIsNot() throws {
        let pool = script.makePool(), slow = try XCTUnwrap(make(pool, "slow")), queued = try XCTUnwrap(make(pool, "queued"))
        script.set("slow", .answer(duration: LottieRenderLimits.slowFrame * 2))
        script.set("queued", .answer(delay: LottieRenderLimits.slowFrame * 1.5))
        XCTAssertTrue(render(slow, 0) && render(queued, 0))
        XCTAssertEqual([pool.policy.failureCount(slow.key), pool.policy.failureCount(queued.key)], [1, 0])
    }

    func testATimedOutRenderIsAdoptedWhenItArrives() throws {
        let pool = script.makePool(timeout: 0.1), renderer = try XCTUnwrap(make(pool, "stalled"))
        script.set("stalled", .answer(delay: 0.4))
        for frame in Int32(0) ..< 5 { XCTAssertFalse(render(renderer, frame * 3)) }
        XCTAssertEqual(script.read { [$0.batches.count, $0.attaches] }, [1, 1])
        XCTAssertTrue(waitUntil { renderer.hasCachedBatch })
        XCTAssertTrue(render(renderer, 0))
        script.set("stalled", .answer())
        XCTAssertTrue(render(renderer, 20))
        XCTAssertEqual(script.read { [$0.batches.count, $0.attaches] }, [2, 1])
        XCTAssertEqual(pool.policy.failureCount(renderer.key), 0)
        XCTAssertEqual(script.launches, 1)
    }

    func testABlockedAnimationIsClosedAndNotReopened() throws {
        let pool = script.makePool(), renderer = try XCTUnwrap(make(pool, "blocked"))
        XCTAssertTrue(render(renderer, 0))
        for _ in 0 ..< LottieRenderPolicy.failuresBeforePoisoned { pool.policy.recordFailure(renderer.key) }
        XCTAssertFalse(render(renderer, 10) || render(renderer, 20))
        XCTAssertTrue(waitUntil { script.read { $0.closed } == ["blocked"] })
        XCTAssertEqual(script.read { [$0.batches.count, $0.opened.count] }, [1, 1])
    }

    func testARefusedRenderReopensTheAnimation() throws {
        let pool = script.makePool()
        for code in [IsolatedFailureCode.internalError, .unsupportedInput] {
            script.clear()
            let renderer = try XCTUnwrap(make(pool, "refused"))
            script.set("refused", .raw(.failure(code)))
            XCTAssertFalse(render(renderer, 0))
            XCTAssertFalse(renderer.hasCachedBatch)
            XCTAssertTrue(waitUntil { script.read { $0.closed } == ["refused"] })
            XCTAssertEqual(pool.policy.failureCount(renderer.key), 0)
            script.set("refused", .answer())
            XCTAssertTrue(render(renderer, 1))
            XCTAssertEqual(script.read { $0.opened }.count, 2)
        }
        let renderer = try XCTUnwrap(make(pool, "again"))
        script.set("again", .raw(.failure(.internalError)))
        XCTAssertFalse(render(renderer, 0) || render(renderer, 1))
        XCTAssertEqual(pool.policy.failureCount(renderer.key), 1)
    }

    func testAnAnimationThatReopensDifferentlyIsRefused() throws {
        let pool = script.makePool(), renderer = try XCTUnwrap(make(pool, "changing"))
        crash([renderer], ["changing"])
        script.setTiming(0, 10, 30)
        XCTAssertFalse(render(renderer, 0))
        XCTAssertEqual(pool.policy.failureCount(renderer.key), 1)
        script.setTiming(0, 30, 30)
        XCTAssertTrue(render(renderer, 0))
    }

    func testRejectedFramesDoNotReachTheHelper() throws {
        script.setTiming(3, 10, 30)
        let renderer = try XCTUnwrap(make(script.makePool(), "bounded"))
        for frame: Int32 in [.min, 2, 11, .max] { XCTAssertFalse(render(renderer, frame)) }
        XCTAssertTrue(render(renderer, 3))
        XCTAssertEqual(script.read { $0.batches.map(\.frame) }, [3])
    }

    func testCleanPassPlaybackRulesAndBatchBounds() throws {
        let pool = script.makePool(), policy = pool.policy, renderer = try XCTUnwrap(make(pool, "loop")), end = renderer.endFrame()
        let play: ([Int32]) -> Void = { for frame in $0 { XCTAssertTrue(self.render(renderer, frame)) } }
        policy.recordFailure(renderer.key)
        policy.recordFailure(renderer.key)
        play(Array(0 ... end - 2) + [0])
        XCTAssertEqual(policy.failureCount(renderer.key), 2)
        play([0, end - 2, end - 1, end, 0])
        XCTAssertEqual(policy.failureCount(renderer.key), 2)
        play(Array(0 ... end))
        XCTAssertEqual(policy.failureCount(renderer.key), 2)
        play(Array(0 ... 5))
        XCTAssertEqual(policy.failureCount(renderer.key), 0)
        policy.recordFailure(renderer.key)
        play(Array(6 ... end) + [0])
        XCTAssertEqual(policy.failureCount(renderer.key), 1)
        play(Array(1 ... end) + [0])
        XCTAssertEqual(policy.failureCount(renderer.key), 0)

        let stepTwo = try XCTUnwrap(make(pool, "step two"))
        policy.recordFailure(stepTwo.key)
        for _ in 0 ..< 2 { for frame in stride(from: Int32(0), through: end, by: 2) { XCTAssertTrue(render(stepTwo, frame)) } }
        XCTAssertEqual(policy.failureCount(stepTwo.key), 1)

        script.clear()
        let bounded = try XCTUnwrap(make(pool, "bounds"))
        for _ in 0 ..< 2 { for frame in 0 ..< end { XCTAssertTrue(render(bounded, frame)) } }
        for frame in stride(from: Int32(0), to: end, by: 2) { XCTAssertTrue(render(bounded, frame)) }
        XCTAssertTrue(script.read { $0.batches.allSatisfy { $0.lastFrame < end } })
        XCTAssertTrue(script.read { $0.batches.contains { $0.count == LottieRenderLimits.maximumBatchFrames && $0.step == 2 } })
    }

    func testRepeatedLossesStopTheHelperForTheMinute() throws {
        let pool = script.makePool(timeout: 0.2), limit = IsolatedHelper.lottieRender.limits.maximumLossesPerMinute
        let renderers = try (0 ... limit).map { try XCTUnwrap(make(pool, "\($0)")) }
        for index in 0 ..< limit { crash([renderers[index]], ["\(index)"]) }
        XCTAssertEqual(script.launches, limit)
        XCTAssertFalse(render(renderers[limit], 1))
        XCTAssertNil(make(pool, "new"))
        XCTAssertEqual(script.launches, limit)
        XCTAssertFalse(pool.policy.isPoisoned(renderers[limit].key))
    }

    func testAWaitingRenderKeepsItsDeadline() throws {
        let pool = script.makePool(timeout: 0.05), renderer = try XCTUnwrap(make(pool, "export"))
        script.set("export", .answer(delay: 0.2))
        for frame in Int32(0) ..< 6 { XCTAssertTrue(renderWaiting(renderer, frame, 3)) }
        script.set("export", .hold)
        var started = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(renderWaiting(renderer, 20, 0.3))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 1)

        script.release(.crash)
        let slow = script.makePool(), lost = try XCTUnwrap(make(slow, "deadline"))
        crash([lost], ["deadline"])
        script.setOpen(.hold)
        started = ProcessInfo.processInfo.systemUptime
        XCTAssertFalse(renderWaiting(lost, 0, 0.3))
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - started, 0.6)
    }

    func testTheMainThreadNeverWaitsForTheHelper() throws {
        let pool = script.makePool()
        pool.isMainThread = { Thread.isMainThread }
        XCTAssertNil(make(pool, "main"))
        XCTAssertEqual(script.launches, 0)
        let renderer = try XCTUnwrap(onBackground { self.make(pool, "hung") })
        func longestBlock(_ count: Int32) -> TimeInterval {
            var longest: TimeInterval = 0
            for index in 0 ..< count {
                let start = ProcessInfo.processInfo.systemUptime
                XCTAssertFalse(render(renderer, index % 30))
                longest = max(longest, ProcessInfo.processInfo.systemUptime - start)
                Thread.sleep(forTimeInterval: 0.002)
            }
            return longest
        }
        script.set("hung", .hold)
        XCTAssertLessThan(longestBlock(200), 0.02)
        XCTAssertEqual(script.read { $0.batches.count }, 1)
        script.setOpen(.hold)
        script.release(.crash)
        XCTAssertTrue(waitUntil { render(renderer, 0) || script.read { $0.opened }.count == 2 })
        XCTAssertLessThan(longestBlock(200), 0.02)
        XCTAssertEqual(script.read { $0.opened }.count, 2)

        script.setOpen(.answer())
        script.set("later", .answer(delay: 0.05))
        let later = try XCTUnwrap(onBackground { self.make(pool, "later") })
        XCTAssertFalse(render(later, 0))
        XCTAssertTrue(waitUntil { render(later, 0) })
        XCTAssertEqual(script.read { $0.batches.filter { $0.frame == 0 }.count }, 2)
    }

    func testInstallKeepsOnePoolSoItsBlocksSurvive() {
        let first = LottieRenderPool.install()
        first.policy.recordCulprit(-1, "test")
        XCTAssertTrue(LottieRenderPool.install() === first && LottieRenderPool.shared === first)
        XCTAssertTrue(LottieRenderPool.shared?.policy.hasTerminalFailure(-1) == true)
    }
}
