import XCTest
import IOSurface
@testable import LottieRenderXPC

private final class ScriptedLottieService: NSObject, NSXPCListenerDelegate {
    enum RenderMode {
        case answer(duration: Double, delay: TimeInterval)
        case hold(mark: UInt32?)
        case refuse
    }

    final class Session: NSObject, LottieRenderServiceXPC {
        let index: Int
        weak var owner: ScriptedLottieService?
        var board: IOSurface?
        var instances = Set<Int64>()

        init(index: Int, owner: ScriptedLottieService) {
            self.index = index
            self.owner = owner
        }

        func ping(reply: @escaping (Bool) -> Void) {
            reply(true)
        }

        func attachBoard(_ board: IOSurface) {
            owner?.lock.lock()
            self.board = board
            owner?.boards.append(board)
            owner?.lock.unlock()
        }

        func open(_ json: Data, options: Data, slot: Int32, reply: @escaping (Int64, Int32, Int32, Int32) -> Void) {
            guard let owner = owner else {
                return
            }
            owner.lock.lock()
            let full = owner.fullEverywhere || owner.fullSessions.contains(index)
            owner.nextId += 1
            let id = owner.nextId
            let delay = owner.openDelay
            let timing = owner.openTiming
            let silent = owner.openSilently
            if !full {
                owner.opened.append(id)
                instances.insert(id)
                owner.slots[id] = slot
            }
            owner.lock.unlock()
            if full {
                reply(LottieRenderXPCInterface.instanceLimitReached, 0, 0, 0)
            } else if silent {
                owner.update { $0.heldOpens.append(reply) }
            } else if delay > 0 {
                DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                    reply(id, timing.start, timing.end, timing.fps)
                }
            } else {
                reply(id, timing.start, timing.end, timing.fps)
            }
        }

        func setColor(_ id: Int64, keyPath: String, red: Double, green: Double, blue: Double) {
            owner?.lock.lock()
            let mark = owner?.colorMarks[id]
            owner?.lock.unlock()
            if let mark = mark {
                self.mark(id, mark)
            }
        }

        func mark(_ id: Int64, _ value: UInt32) {
            owner?.lock.lock()
            let slot = owner?.slots[id]
            let board = self.board
            owner?.lock.unlock()
            if let slot = slot, let board = board {
                LottieRenderXPCInterface.writeBoard(board, slot: slot, value: value)
            }
        }

        func attach(_ id: Int64, surface: IOSurface) {
            owner?.lock.lock()
            owner?.attaches += 1
            owner?.lock.unlock()
        }

        func render(_ id: Int64, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32, reply: @escaping (Int32, Double) -> Void) {
            guard let owner = owner else {
                return
            }
            owner.lock.lock()
            owner.renders.append(id)
            owner.requests.append((frame, count, step))
            let mode = owner.renderModes[id] ?? .answer(duration: 0, delay: 0)
            if case .hold = mode {
                owner.held.append(reply)
            }
            owner.lock.unlock()
            switch mode {
            case let .answer(duration, delay):
                if delay > 0 {
                    DispatchQueue.global().asyncAfter(deadline: .now() + delay) {
                        reply(count, duration)
                    }
                } else {
                    reply(count, duration)
                }
            case let .hold(value):
                if let value = value {
                    mark(id, value)
                }
            case .refuse:
                reply(0, 0)
            }
        }

        func closeAll() {
            guard let owner = owner else { return }
            owner.lock.lock()
            owner.closed.append(contentsOf: instances.sorted())
            owner.closedOnInvalidation.append(contentsOf: instances.sorted())
            instances.removeAll()
            owner.lock.unlock()
        }

        func close(_ id: Int64, reply: @escaping () -> Void) {
            owner?.lock.lock()
            owner?.closed.append(id)
            instances.remove(id)
            let mark = owner?.closeMarks[id]
            owner?.lock.unlock()
            if let mark = mark {
                self.mark(id, mark)
            } else {
                reply()
            }
        }
    }

    let lock = NSLock()
    let listener = NSXPCListener.anonymous()
    var connections: [NSXPCConnection] = []
    var nextId: Int64 = 1000
    var openDelay: TimeInterval = 0
    var openTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30)
    var openSilently = false
    var heldOpens: [(Int64, Int32, Int32, Int32) -> Void] = []
    var fullSessions: Set<Int> = []
    var fullEverywhere = false
    var renderModes: [Int64: RenderMode] = [:]
    var colorMarks: [Int64: UInt32] = [:]
    var closeMarks: [Int64: UInt32] = [:]
    var slots: [Int64: Int32] = [:]
    var boards: [IOSurface] = []
    var opened: [Int64] = []
    var closed: [Int64] = []
    var closedOnInvalidation: [Int64] = []
    var renders: [Int64] = []
    var requests: [(Int32, Int32, Int32)] = []
    var attaches = 0
    var held: [(Int32, Double) -> Void] = []

    override init() {
        super.init()
        listener.delegate = self
        listener.resume()
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        lock.lock()
        let session = Session(index: connections.count, owner: self)
        connections.append(connection)
        lock.unlock()
        connection.exportedInterface = LottieRenderXPCInterface.service()
        connection.exportedObject = session
        connection.invalidationHandler = { [weak session] in session?.closeAll() }
        connection.interruptionHandler = { [weak session] in session?.closeAll() }
        connection.resume()
        return true
    }

    func makePool(connections: Int, timeout: TimeInterval) -> LottieRenderPool {
        let endpoint = listener.endpoint
        let pool = LottieRenderPool(connections: connections, makeConnection: {
            return NSXPCConnection(listenerEndpoint: endpoint)
        })
        pool.timeoutOverride = timeout
        pool.isMainThread = { false }
        return pool
    }

    func read<T>(_ body: (ScriptedLottieService) -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body(self)
    }

    func update(_ body: (ScriptedLottieService) -> Void) {
        lock.lock()
        body(self)
        lock.unlock()
    }

    func invalidateAll() {
        lock.lock()
        let all = connections
        connections = []
        lock.unlock()
        all.forEach { $0.invalidate() }
    }

    func waitUntil(_ timeout: TimeInterval = 3, _ condition: (ScriptedLottieService) -> Bool) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline {
            if read(condition) {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return read(condition)
    }
}

final class LottieRenderFailureTests: XCTestCase {
    private var service: ScriptedLottieService!

    override func setUp() {
        super.setUp()
        service = ScriptedLottieService()
    }

    override func tearDown() {
        service.invalidateAll()
        service.listener.invalidate()
        service = nil
        super.tearDown()
    }

    private func render(_ renderer: LottieRemoteRenderer, frame: Int32) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 32 * 128)
        return buffer.withUnsafeMutableBufferPointer {
            renderer.renderFrameIfPossible(with: frame, into: $0.baseAddress!, width: 32, height: 32, bytesPerRow: 128)
        }
    }

    private func renderInBackground(_ renderer: LottieRemoteRenderer, frame: Int32) -> DispatchSemaphore {
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = self.render(renderer, frame: frame)
            done.signal()
        }
        return done
    }

    private func waitForRender(_ renderer: LottieRemoteRenderer, frame: Int32) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while ProcessInfo.processInfo.systemUptime < deadline {
            if render(renderer, frame: frame) { return true }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }

    func testOpenRepliesThatArriveAfterTheTimeoutAreClosed() {
        let pool = service.makePool(connections: 1, timeout: 0.1)
        service.update { $0.openDelay = 0.3 }
        XCTAssertNil(pool.makeRenderer(json: "late"))
        XCTAssertTrue(service.waitUntil { $0.opened.count == LottieRenderPool.openAttempts && Set($0.closed) == Set($0.opened) })
        XCTAssertEqual(pool.failureCount(LottieRemoteRenderer.key(for: Data("late".utf8))), 0)
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].currentBoard?.freeSlotCount == LottieRenderXPCInterface.boardSlots })
    }

    func testAFullConnectionFallsBackToAnotherWithoutAStrike() throws {
        let pool = service.makePool(connections: 2, timeout: 2)
        service.update { $0.fullSessions = [0] }
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "first"))
        XCTAssertTrue(renderer.channel === pool.channels[1])
        XCTAssertTrue(render(renderer, frame: 0))
        service.update { $0.fullEverywhere = true }
        XCTAssertNil(pool.makeRenderer(json: "second"))
        XCTAssertEqual(pool.failureCount(LottieRemoteRenderer.key(for: Data("second".utf8))), 0)
        service.update { $0.fullEverywhere = false }
        XCTAssertNotNil(pool.makeRenderer(json: "second"))
    }

    private func crash(_ pool: LottieRenderPool, holding renderers: [(LottieRemoteRenderer, UInt32?)]) {
        let channels = renderers.map { $0.0.channel }
        let generations = channels.map { $0.generation }
        service.update {
            for (renderer, mark) in renderers {
                $0.renderModes[renderer.id] = .hold(mark: mark)
            }
            $0.held = []
        }
        let done = renderers.map { renderInBackground($0.0, frame: 0) }
        XCTAssertTrue(service.waitUntil { $0.held.count == renderers.count })
        service.invalidateAll()
        for semaphore in done {
            XCTAssertEqual(semaphore.wait(timeout: .now() + 3), .success)
        }
        XCTAssertTrue(service.waitUntil { _ in zip(channels, generations).allSatisfy { $0.generation > $1 } })
    }

    func testACulpritIsTerminalWhileBusyAndQueuedAnimationsRecover() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let culprit = try XCTUnwrap(pool.makeRenderer(json: "culprit"))
        let busy = try XCTUnwrap(pool.makeRenderer(json: "busy"))
        let queued = try XCTUnwrap(pool.makeRenderer(json: "queued"))
        crash(pool, holding: [(culprit, LottieRenderXPCInterface.boardSlotCulprit), (busy, LottieRenderXPCInterface.boardSlotBusy), (queued, nil)])
        XCTAssertTrue(culprit.hasTerminalFailure)
        XCTAssertFalse(busy.hasTerminalFailure)
        XCTAssertFalse(queued.hasTerminalFailure)
        XCTAssertEqual(pool.suspicionCount(busy.key), 1)
        XCTAssertEqual(pool.failureCount(queued.key), 0)
        XCTAssertFalse(render(culprit, frame: 1))
        XCTAssertFalse(render(culprit, frame: 0))
        XCTAssertTrue(render(busy, frame: 1))
        XCTAssertTrue(render(queued, frame: 1))
        XCTAssertNil(pool.makeRenderer(json: "culprit"))
    }

    func testOneCrashDisablesEveryInstanceOfTheAttributedPayload() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let first = try XCTUnwrap(pool.makeRenderer(json: "twin"))
        let second = try XCTUnwrap(pool.makeRenderer(json: "twin"))
        crash(pool, holding: [(first, LottieRenderXPCInterface.boardSlotBusy), (second, LottieRenderXPCInterface.boardSlotCulprit)])
        XCTAssertTrue(first.hasTerminalFailure)
        XCTAssertTrue(second.hasTerminalFailure)
        XCTAssertFalse(render(first, frame: 0))
        XCTAssertFalse(render(second, frame: 1))
    }

    func testOneCrashBlocksAtMostOneAnimation() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let renderers = try ["a", "b", "c"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        for renderer in renderers {
            for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned - 1 {
                pool.recordFailure(renderer.key)
            }
            pool.recordSuspicion(renderer.key, "earlier")
        }
        crash(pool, holding: renderers.map { ($0, LottieRenderXPCInterface.boardSlotBusy) })
        let blocked = renderers.filter { pool.isPoisoned($0.key) }
        XCTAssertEqual(blocked.count, 1)
        for renderer in renderers where !pool.isPoisoned(renderer.key) {
            XCTAssertEqual(pool.failureCount(renderer.key), LottieRenderPool.failuresBeforePoisoned - 1)
        }
    }

    func testACrashWhileClosingIsChargedToTheAnimation() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        var renderer: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "teardown"))
        let key = renderer!.key
        service.update { $0.closeMarks[renderer!.id] = LottieRenderXPCInterface.boardSlotCulprit }
        renderer = nil
        XCTAssertTrue(service.waitUntil { $0.closed.count == 1 })
        XCTAssertEqual(pool.suspicionCount(key), 0)
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.hasTerminalFailure(key) })
    }

    private func crashInSetColor(_ pool: LottieRenderPool, _ renderer: LottieRemoteRenderer) {
        let generation = pool.channels[0].generation
        service.update { $0.colorMarks[renderer.id] = LottieRenderXPCInterface.boardSlotCulprit }
        renderer.setColor(.red, forKeyPath: "**")
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].currentBoard.map { board in LottieRenderXPCInterface.readBoard(board.surface, slot: 0) == LottieRenderXPCInterface.boardSlotCulprit } ?? false })
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].generation > generation })
    }

    func testACrashInSetColorIsChargedWhenTheRendererIsReleased() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        var renderer: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "recolor"))
        let key = renderer!.key
        crashInSetColor(pool, renderer!)
        renderer = nil
        XCTAssertTrue(pool.hasTerminalFailure(key))
    }

    func testACrashInSetColorIsChargedWhenTheRendererReopens() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "recolor"))
        crashInSetColor(pool, renderer)
        service.update { $0.renderModes[$0.nextId + 1] = .refuse }
        XCTAssertFalse(render(renderer, frame: 0))
        XCTAssertTrue(renderer.hasTerminalFailure)
    }

    func testEachConnectionGetsAFreshBoard() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "fresh"))
        let generation = pool.channels[0].generation
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].generation > generation })
        XCTAssertTrue(render(renderer, frame: 0))
        let boards = service.read { $0.boards }
        XCTAssertEqual(boards.count, 2)
        XCTAssertFalse(boards[0] === boards[1])
    }

    func testNonFiniteRenderTimesAreIgnored() {
        let pool = service.makePool(connections: 1, timeout: 5)
        XCTAssertFalse(pool.recordSlowRender(1, duration: .nan, frames: 1))
        XCTAssertFalse(pool.recordSlowRender(1, duration: .infinity, frames: 1))
        XCTAssertFalse(pool.recordSlowRender(1, duration: -5, frames: 1))
        XCTAssertEqual(pool.failureCount(1), 0)
        XCTAssertTrue(pool.recordSlowRender(1, duration: 1e300, frames: 1))
        XCTAssertEqual(pool.failureCount(1), 1)
    }

    func testSlowFramesAreJudgedByTheServiceRenderTimeNotByQueueing() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let slow = try XCTUnwrap(pool.makeRenderer(json: "slow"))
        let queued = try XCTUnwrap(pool.makeRenderer(json: "queued"))
        service.update {
            $0.renderModes[slow.id] = .answer(duration: LottieRenderPool.slowFrame * 2, delay: 0)
            $0.renderModes[queued.id] = .answer(duration: 0.01, delay: LottieRenderPool.slowFrame * 1.5)
        }
        XCTAssertTrue(render(slow, frame: 0))
        XCTAssertTrue(render(queued, frame: 0))
        XCTAssertEqual(pool.failureCount(slow.key), 1)
        XCTAssertEqual(pool.failureCount(queued.key), 0)
    }

    func testATimedOutRenderKeepsOneRequestInFlightAndReusesTheSurface() throws {
        let pool = service.makePool(connections: 1, timeout: 0.1)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "stalled"))
        service.update { $0.renderModes[renderer.id] = .answer(duration: 0.01, delay: 0.4) }
        XCTAssertFalse(render(renderer, frame: 0))
        for frame in Int32(1) ..< 5 {
            XCTAssertFalse(render(renderer, frame: frame * 3))
        }
        XCTAssertEqual(service.read { $0.renders.count }, 1)
        XCTAssertEqual(service.read { $0.attaches }, 1)
        Thread.sleep(forTimeInterval: 0.5)
        service.update { $0.renderModes[renderer.id] = .answer(duration: 0.01, delay: 0) }
        XCTAssertTrue(render(renderer, frame: 20))
        XCTAssertEqual(service.read { $0.renders.count }, 2)
        XCTAssertEqual(service.read { $0.attaches }, 1)
        XCTAssertEqual(pool.failureCount(renderer.key), 0)
    }

    func testAPoisonedRendererStopsAndClosesItsInstance() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "poisoned"))
        let id = renderer.id
        XCTAssertTrue(render(renderer, frame: 0))
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned {
            pool.recordFailure(renderer.key)
        }
        XCTAssertFalse(render(renderer, frame: 10))
        XCTAssertFalse(render(renderer, frame: 20))
        XCTAssertEqual(service.read { $0.renders.count }, 1)
        XCTAssertTrue(service.waitUntil { $0.closed.contains(id) })
        XCTAssertEqual(service.read { $0.opened.count }, 1)
    }

    func testARefusedRenderClosesTheInstanceAndTheRendererRecovers() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        var renderer: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "refused"))
        let first = renderer!.id
        service.update { $0.renderModes[first] = .refuse }
        XCTAssertFalse(render(renderer!, frame: 0))
        XCTAssertTrue(service.waitUntil { $0.closed == [first] })
        XCTAssertTrue(render(renderer!, frame: 1))
        let second = renderer!.id
        XCTAssertNotEqual(second, first)
        renderer = nil
        XCTAssertTrue(service.waitUntil { Set($0.closed) == Set($0.opened) && $0.opened.count == 2 })
    }

    func testOpenRepliesWithInvalidTimingAreRefusedAndClosed() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        let invalid: [(Int32, Int32, Int32)] = [(Int32.min, 30, 30), (-1, 30, 30), (0, Int32.max, 30), (10, 5, 30), (0, LottieRenderXPCInterface.maximumFrameIndex + 1, 30), (0, 30, 0), (0, 30, -30), (0, 30, 241), (Int32.min, Int32.max, Int32.min)]
        for (index, timing) in invalid.enumerated() {
            service.update { $0.openTiming = timing }
            XCTAssertNil(pool.makeRenderer(json: "invalid \(index)"), "\(timing)")
        }
        XCTAssertTrue(service.waitUntil { $0.opened.count == invalid.count && Set($0.closed) == Set($0.opened) })
        service.update { $0.openTiming = (0, LottieRenderXPCInterface.maximumFrameIndex, 240) }
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "valid"))
        XCTAssertEqual(renderer.endFrame(), LottieRenderXPCInterface.maximumFrameIndex)
        XCTAssertEqual(renderer.fps(), 240)
    }

    func testAConnectionThatStopsAnsweringIsDroppedWithoutStrikes() throws {
        let pool = service.makePool(connections: 2, timeout: 0.1)
        pool.stallLimit = 0.3
        let stuck = try XCTUnwrap(pool.makeRenderer(json: "stuck"))
        let other = try XCTUnwrap(pool.makeRenderer(json: "other"))
        XCTAssertFalse(stuck.channel === other.channel)
        XCTAssertTrue(render(other, frame: 0))
        let stuckGeneration = stuck.channel.generation
        let otherGeneration = other.channel.generation
        service.update { $0.renderModes[stuck.id] = .hold(mark: nil) }
        XCTAssertFalse(render(stuck, frame: 0))
        XCTAssertFalse(render(stuck, frame: 1))
        XCTAssertTrue(service.waitUntil(4) { _ in stuck.channel.generation > stuckGeneration })
        XCTAssertEqual(other.channel.generation, otherGeneration)
        XCTAssertTrue(render(stuck, frame: 2))
        XCTAssertTrue(render(other, frame: 1))
        XCTAssertEqual(pool.failureCount(stuck.key), 0)
        XCTAssertEqual(pool.suspicionCount(stuck.key), 0)
    }

    func testAnOpenThatNeverAnswersIsDropped() {
        let pool = service.makePool(connections: 1, timeout: 0.1)
        pool.stallLimit = 0.3
        service.update { $0.openSilently = true }
        let generation = pool.channels[0].generation
        XCTAssertNil(pool.makeRenderer(json: "silent"))
        XCTAssertTrue(service.waitUntil(4) { _ in pool.channels[0].generation > generation })
        XCTAssertEqual(pool.channels[0].oldestRequestStart, nil)
        service.update { $0.openSilently = false }
        XCTAssertNotNil(pool.makeRenderer(json: "silent"))
    }

    func testSeveralStalledConnectionsDropEveryConnection() throws {
        let pool = service.makePool(connections: 3, timeout: 0.1)
        pool.stallLimit = 0.3
        let renderers = try ["one", "two", "three"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        XCTAssertEqual(Set(renderers.map { ObjectIdentifier($0.channel) }).count, 3)
        let generations = pool.channels.map { $0.generation }
        service.update {
            $0.renderModes[renderers[0].id] = .hold(mark: nil)
            $0.renderModes[renderers[1].id] = .hold(mark: nil)
        }
        XCTAssertFalse(render(renderers[0], frame: 0))
        XCTAssertFalse(render(renderers[1], frame: 0))
        XCTAssertTrue(service.waitUntil(4) { _ in zip(pool.channels, generations).allSatisfy { $0.generation > $1 } })
        for (index, renderer) in renderers.enumerated() {
            XCTAssertTrue(waitForRender(renderer, frame: 1), "renderer \(index)")
        }
    }

    func testStrikesClearOnlyAfterEveryFrameRendersInOnePassAndPlaybackWraps() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "late crash"))
        let end = renderer.endFrame()
        pool.recordFailure(renderer.key)
        pool.recordFailure(renderer.key)
        let play: ([Int32]) -> Void = { frames in
            for frame in frames {
                XCTAssertTrue(self.render(renderer, frame: frame), "frame \(frame)")
            }
        }
        play(Array(0 ... end - 2) + [0])
        XCTAssertEqual(pool.failureCount(renderer.key), 2, "a crash on the last frames must not be forgiven")
        play([0, end - 2, end - 1, end, 0])
        XCTAssertEqual(pool.failureCount(renderer.key), 2, "a seek is not a pass")
        play(Array(0 ... end))
        XCTAssertEqual(pool.failureCount(renderer.key), 2, "a pass counts once playback wraps")
        play(Array(0 ... 5))
        XCTAssertEqual(pool.failureCount(renderer.key), 0)
        pool.recordFailure(renderer.key)
        play(Array(6 ... end) + [0])
        XCTAssertEqual(pool.failureCount(renderer.key), 1, "a failure during the pass voids it")
        play(Array(1 ... end) + [0])
        XCTAssertEqual(pool.failureCount(renderer.key), 0)
    }

    func testStepTwoPlaybackNeverCountsAsACleanPass() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "step two"))
        pool.recordFailure(renderer.key)
        for _ in 0 ..< 2 {
            for frame in stride(from: Int32(0), through: renderer.endFrame(), by: 2) {
                XCTAssertTrue(render(renderer, frame: frame))
            }
        }
        XCTAssertEqual(pool.failureCount(renderer.key), 1)
    }

    func testOneServiceDeathAcrossSeveralConnectionsStrikesOneAnimation() throws {
        let pool = service.makePool(connections: 3, timeout: 5)
        let renderers = try ["x", "y", "z"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        XCTAssertEqual(Set(renderers.map { ObjectIdentifier($0.channel) }).count, 3)
        for renderer in renderers {
            pool.recordSuspicion(renderer.key, "earlier")
        }
        XCTAssertEqual(pool.serviceGeneration, 0)
        crash(pool, holding: renderers.map { ($0, LottieRenderXPCInterface.boardSlotBusy) })
        XCTAssertEqual(pool.serviceGeneration, 1)
        XCTAssertEqual(renderers.map { pool.failureCount($0.key) }.reduce(0, +), 1)
        for renderer in renderers where pool.failureCount(renderer.key) == 0 {
            XCTAssertEqual(pool.suspicionCount(renderer.key), 1)
        }
        for renderer in renderers {
            XCTAssertTrue(render(renderer, frame: 1))
        }
        crash(pool, holding: renderers.map { ($0, LottieRenderXPCInterface.boardSlotCulprit) })
        XCTAssertEqual(pool.serviceGeneration, 2)
        XCTAssertTrue(renderers.allSatisfy { $0.hasTerminalFailure })
    }

    func testAnOpenAnsweredAfterAnInterruptionIsClosedAndRetried() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        service.update { $0.openDelay = 0.3 }
        let channel = pool.channels[0]
        var renderer: LottieRemoteRenderer?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            renderer = pool.makeRenderer(json: "interrupted")
            done.signal()
        }
        XCTAssertTrue(service.waitUntil { $0.opened.count == 1 })
        channel.lost(channel.activeConnection, invalidated: false)
        XCTAssertEqual(done.wait(timeout: .now() + 3), .success)
        let opened = service.read { $0.opened }
        XCTAssertEqual(opened.count, 2)
        XCTAssertTrue(service.waitUntil { $0.closed == [opened[0]] })
        XCTAssertEqual(service.read { $0.closedOnInvalidation }, [opened[0]])
        XCTAssertEqual(renderer?.id, opened[1])
    }

    func testTheStallMonitorLeavesARecoveredConnectionAlone() throws {
        let pool = service.makePool(connections: 1, timeout: 0.1)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "recovers"))
        service.update { $0.renderModes[renderer.id] = .hold(mark: nil); $0.held = [] }
        XCTAssertFalse(render(renderer, frame: 0))
        let channel = renderer.channel
        let stalled = try XCTUnwrap(channel.stalledRequest(olderThan: 0, now: LottieRenderChannel.uptime() + 1))
        let generation = channel.generation
        service.update { $0.held.forEach { $0(1, 0) }; $0.held = [] }
        XCTAssertTrue(service.waitUntil { _ in channel.oldestRequestStart == nil })
        channel.reset("stalled", ifStalled: stalled)
        XCTAssertEqual(channel.generation, generation)
        XCTAssertTrue(render(renderer, frame: 0))
        service.update { $0.renderModes[renderer.id] = .hold(mark: nil) }
        XCTAssertFalse(render(renderer, frame: 5))
        let replaced = try XCTUnwrap(channel.stalledRequest(olderThan: 0, now: LottieRenderChannel.uptime() + 1))
        channel.reset("replaced")
        XCTAssertTrue(service.waitUntil { _ in channel.generation > generation })
        let regenerated = channel.generation
        _ = channel.activeConnection
        channel.reset("stale", ifStalled: replaced)
        XCTAssertEqual(channel.generation, regenerated)
    }

    func testAWaitingRenderOutlastsSlowAnswersOffTheMainThread() throws {
        let pool = service.makePool(connections: 1, timeout: 0.05)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "export"))
        service.update { $0.renderModes[renderer.id] = .answer(duration: 0, delay: 0.2) }
        var buffer = [UInt8](repeating: 0, count: 32 * 128)
        let rendered: [Bool] = onBackground {
            (Int32(0) ..< 6).map { frame in
                buffer.withUnsafeMutableBufferPointer { renderer.renderFrameWaiting(with: frame, into: $0.baseAddress!, width: 32, height: 32, bytesPerRow: 128, timeout: 3) }
            }
        }
        XCTAssertEqual(rendered, Array(repeating: true, count: 6))
        service.update { $0.renderModes[renderer.id] = .hold(mark: nil) }
        let started = CFAbsoluteTimeGetCurrent()
        let held: Bool = onBackground {
            buffer.withUnsafeMutableBufferPointer { renderer.renderFrameWaiting(with: 20, into: $0.baseAddress!, width: 32, height: 32, bytesPerRow: 128, timeout: 0.3) }
        }
        XCTAssertFalse(held)
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - started, 1.0)
    }

    func testOpensOnTheMainThreadAreRefusedWithoutContactingTheService() {
        let pool = service.makePool(connections: 1, timeout: 5)
        pool.isMainThread = { Thread.isMainThread }
        let started = CFAbsoluteTimeGetCurrent()
        XCTAssertNil(pool.makeRenderer(json: "main"))
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - started, 0.01)
        XCTAssertEqual(service.read { $0.opened.count }, 0)
        XCTAssertNotNil(onBackground { pool.makeRenderer(json: "main") })
    }

    func testSuccessfulOpenReplyCannotReviveAnAttributedPayload() {
        let pool = service.makePool(connections: 1, timeout: 2)
        service.update { $0.openDelay = 0.2 }
        let data = Data("late attributed open".utf8)
        let done = DispatchSemaphore(value: 0)
        var renderer: LottieRemoteRenderer?
        DispatchQueue.global().async {
            renderer = pool.makeRenderer(data: data)
            done.signal()
        }
        XCTAssertTrue(service.waitUntil { $0.opened.count == 1 })
        pool.recordCulprit(LottieRemoteRenderer.key(for: data), "test", crash: 0)
        XCTAssertEqual(done.wait(timeout: .now() + 3), .success)
        XCTAssertNil(renderer)
        XCTAssertTrue(service.waitUntil { $0.closed == $0.opened })
    }

    func testTerminalCheckerSurvivesRendererReleaseWithoutRetainingIt() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        var renderer: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "released checker"))
        weak var reference = renderer
        let key = renderer!.key
        let check = renderer!.terminalFailureCheck
        XCTAssertFalse(check())
        renderer = nil
        XCTAssertNil(reference)
        pool.recordCulprit(key, "test", crash: 0)
        XCTAssertTrue(check())
    }

    func testFailureRecordsExpireAndStayWithinTheCap() {
        let pool = service.makePool(connections: 1, timeout: 2)
        var now: CFAbsoluteTime = 1000
        pool.clock = { now }
        pool.recordLifetime = 10
        pool.maximumRecords = 8
        for key in 0 ..< 40 {
            pool.recordFailure(key)
            now += 1
        }
        XCTAssertLessThanOrEqual(pool.recordCount, 8)
        XCTAssertEqual(pool.failureCount(39), 1)
        XCTAssertEqual(pool.failureCount(0), 0)
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned {
            pool.recordFailure(1000)
        }
        XCTAssertTrue(pool.isPoisoned(1000))
        now += 11
        XCTAssertEqual(pool.failureCount(39), 0)
        XCTAssertTrue(pool.isPoisoned(1000))
        now += LottieRenderPool.poisonBase
        XCTAssertFalse(pool.isPoisoned(1000))
        XCTAssertEqual(pool.failureCount(1000), 0)
        pool.recordFailure(5000)
        XCTAssertLessThanOrEqual(pool.recordCount, 8)
        XCTAssertEqual(pool.failureCount(5000), 1)
    }

    private func onBackground<T>(_ body: @escaping () -> T) -> T {
        var result: T?
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            result = body()
            done.signal()
        }
        done.wait()
        return result!
    }

    private func worstMainBlock(_ iterations: Int, _ body: (Int) -> Void) -> TimeInterval {
        XCTAssertTrue(Thread.isMainThread)
        var worst: TimeInterval = 0
        for iteration in 0 ..< iterations {
            let started = CFAbsoluteTimeGetCurrent()
            body(iteration)
            worst = max(worst, CFAbsoluteTimeGetCurrent() - started)
            Thread.sleep(forTimeInterval: 0.002)
        }
        return worst
    }

    func testTheMainThreadNeverWaitsForAHungService() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        pool.timeoutOverride = nil
        pool.isMainThread = { Thread.isMainThread }
        let renderer = try XCTUnwrap(onBackground { pool.makeRenderer(json: "hung") })
        service.update { $0.renderModes[renderer.id] = .hold(mark: nil) }
        let hungRenders = worstMainBlock(200) { iteration in
            XCTAssertFalse(render(renderer, frame: Int32(iteration % 30)))
        }
        XCTAssertEqual(service.read { $0.renders.count }, 1)
        let generation = renderer.channel.generation
        service.update { $0.openSilently = true }
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in renderer.channel.generation > generation })
        let hungOpens = worstMainBlock(200) { iteration in
            XCTAssertFalse(render(renderer, frame: Int32(iteration % 30)))
        }
        XCTAssertTrue(service.waitUntil { $0.heldOpens.count == 1 })
        print(String(format: "worst main-thread block against a hung lottie service: render %.3f ms, reopen %.3f ms", hungRenders * 1000, hungOpens * 1000))
        XCTAssertLessThan(hungRenders, 0.02)
        XCTAssertLessThan(hungOpens, 0.02)
    }

    func testTheMainThreadUsesAnAnswerOnALaterTick() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        pool.isMainThread = { Thread.isMainThread }
        let renderer = try XCTUnwrap(onBackground { pool.makeRenderer(json: "later") })
        service.update { $0.renderModes[renderer.id] = .answer(duration: 0, delay: 0.05) }
        XCTAssertFalse(render(renderer, frame: 0))
        XCTAssertTrue(service.waitUntil { _ in self.render(renderer, frame: 0) })
        XCTAssertEqual(service.read { $0.renders.count }, 1)
    }

    func testResettingOneConnectionDoesNotSplitTheNextServiceDeath() throws {
        let pool = service.makePool(connections: 2, timeout: 0.1)
        let first = try XCTUnwrap(pool.makeRenderer(json: "first"))
        let second = try XCTUnwrap(pool.makeRenderer(json: "second"))
        XCTAssertFalse(first.channel === second.channel)
        for renderer in [first, second] {
            pool.recordSuspicion(renderer.key, "earlier")
        }
        let generation = first.channel.generation
        XCTAssertTrue(first.channel.reset("stalled"))
        XCTAssertTrue(service.waitUntil { _ in first.channel.generation > generation })
        XCTAssertEqual(pool.serviceGeneration, 0)
        XCTAssertTrue(render(first, frame: 5))
        XCTAssertTrue(render(second, frame: 5))
        pool.timeoutOverride = 5
        crash(pool, holding: [(first, LottieRenderXPCInterface.boardSlotBusy), (second, LottieRenderXPCInterface.boardSlotBusy)])
        XCTAssertEqual(pool.serviceGeneration, 1)
        XCTAssertEqual(pool.failureCount(first.key) + pool.failureCount(second.key), 1)
    }

    func testABroadResetNeedsTwoConnectionsThatAreStillStalled() throws {
        let pool = service.makePool(connections: 3, timeout: 0.1)
        let renderers = try ["p", "q", "r"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        service.update { owner in
            for renderer in renderers.prefix(2) {
                owner.renderModes[renderer.id] = .hold(mark: nil)
            }
            owner.held = []
        }
        XCTAssertFalse(render(renderers[0], frame: 0))
        XCTAssertFalse(render(renderers[1], frame: 0))
        let now = LottieRenderChannel.uptime() + 1
        let snapshot = renderers.prefix(2).compactMap { renderer in
            renderer.channel.stalledRequest(olderThan: 0, now: now).map { (channel: renderer.channel, request: $0) }
        }
        XCTAssertEqual(snapshot.count, 2)
        service.update { owner in
            owner.held.first?(1, 0)
            owner.held.removeFirst()
        }
        XCTAssertTrue(service.waitUntil { _ in renderers.prefix(2).contains { $0.channel.oldestRequestStart == nil } })
        let recovered = renderers.prefix(2).first { $0.channel.oldestRequestStart == nil }!
        let generations = renderers.map { $0.channel.generation }
        pool.resetStalled(snapshot)
        for (index, renderer) in renderers.enumerated() {
            if renderer === recovered || index == 2 {
                XCTAssertEqual(renderer.channel.generation, generations[index], "renderer \(index) was healthy")
            } else {
                XCTAssertGreaterThan(renderer.channel.generation, generations[index])
            }
        }
    }

    func testAWaitingRenderKeepsItsDeadlineWhenTheServiceStopsOpening() throws {
        let pool = service.makePool(connections: 1, timeout: 5)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "deadline"))
        let generation = renderer.channel.generation
        service.update { $0.openSilently = true }
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in renderer.channel.generation > generation })
        var buffer = [UInt8](repeating: 0, count: 32 * 128)
        let started = CFAbsoluteTimeGetCurrent()
        let rendered: Bool = onBackground {
            buffer.withUnsafeMutableBufferPointer { renderer.renderFrameWaiting(with: 0, into: $0.baseAddress!, width: 32, height: 32, bytesPerRow: 128, timeout: 0.3) }
        }
        let elapsed = CFAbsoluteTimeGetCurrent() - started
        XCTAssertFalse(rendered)
        XCTAssertLessThan(elapsed, 0.5)
    }

    func testTwoServiceLossesInAMinuteKeepEveryAnimationRunning() throws {
        let pool = service.makePool(connections: 4, timeout: 2)
        let renderers = try (0 ..< 4).map { try XCTUnwrap(pool.makeRenderer(json: "healthy-\($0)")) }
        XCTAssertEqual(Set(renderers.map { ObjectIdentifier($0.channel) }).count, 4)
        XCTAssertTrue(renderers.allSatisfy { render($0, frame: 0) })

        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.channels.allSatisfy { $0.activeConnection == nil } })
        XCTAssertTrue(renderers.allSatisfy { render($0, frame: 1) })

        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.channels.allSatisfy { $0.activeConnection == nil } })
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(renderers.filter { render($0, frame: 2) }.count, 4)
        XCTAssertNotNil(pool.makeRenderer(json: "brand-new"))
    }

    func testSequentialPlaybackNeverAsksForFramesPastTheEnd() throws {
        service.update { $0.openTiming = (0, 30, 30) }
        let pool = service.makePool(connections: 1, timeout: 2)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "thirty"))
        for loop in 0 ..< 2 {
            for frame in renderer.startFrame() ..< renderer.endFrame() {
                XCTAssertTrue(render(renderer, frame: frame), "loop \(loop) frame \(frame)")
            }
        }
        for frame in stride(from: renderer.startFrame(), to: renderer.endFrame(), by: 2) {
            XCTAssertTrue(render(renderer, frame: frame))
        }
        let requests = service.read { $0.requests }
        let pastEnd = requests.filter { Int($0.0) + Int($0.1 - 1) * Int($0.2) >= Int(renderer.endFrame()) }
        XCTAssertTrue(pastEnd.isEmpty, "\(pastEnd)")
    }

    func testAPlaybackThatStopsBeforeTheEndFrameStillCountsAsACleanPass() throws {
        service.update { $0.openTiming = (0, 30, 30) }
        let pool = service.makePool(connections: 1, timeout: 2)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "exclusive end"))
        pool.recordFailure(renderer.key)
        for frame in Array(renderer.startFrame() ..< renderer.endFrame()) + [0] {
            XCTAssertTrue(render(renderer, frame: frame))
        }
        XCTAssertEqual(pool.failureCount(renderer.key), 0)
    }

    func testTheStallMonitorRunsOnlyWhileRequestsAreInFlight() throws {
        let pool = service.makePool(connections: 1, timeout: 2)
        XCTAssertFalse(pool.isMonitorArmed)
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "monitor"))
        XCTAssertTrue(pool.isMonitorArmed)
        XCTAssertTrue(render(renderer, frame: 0))
        XCTAssertTrue(service.waitUntil(3) { _ in !pool.isMonitorArmed })
        service.update { $0.renderModes[renderer.id] = .hold(mark: nil); $0.held = [] }
        XCTAssertFalse(render(renderer, frame: 5))
        XCTAssertTrue(pool.isMonitorArmed)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertTrue(pool.isMonitorArmed)
        service.update { $0.held.forEach { $0(1, 0) }; $0.held = [] }
        XCTAssertTrue(service.waitUntil(3) { _ in !pool.isMonitorArmed })
    }
}
