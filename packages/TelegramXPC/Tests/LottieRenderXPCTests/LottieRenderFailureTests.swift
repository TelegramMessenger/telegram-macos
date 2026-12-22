import XCTest
import IOSurface
@testable import LottieRenderXPC

private final class ScriptedLottieService: NSObject, NSXPCListenerDelegate {
    enum RenderMode { case answer(duration: Double, delay: TimeInterval), hold(mark: UInt32?), partial, refuse }

    final class Session: NSObject, LottieRenderServiceXPC {
        let index: Int
        weak var owner: ScriptedLottieService?
        var board: IOSurface?, instances = Set<Int64>()
        init(index: Int, owner: ScriptedLottieService) { self.index = index; self.owner = owner }
        func ping(reply: @escaping (Bool) -> Void) { reply(true) }
        func attachBoard(_ board: IOSurface) { self.board = board; owner?.update { $0.boards.append(board) } }
        func attach(_ id: Int64, surface: IOSurface) { owner?.update { $0.attaches += 1 } }
        func mark(_ id: Int64, _ value: UInt32) {
            if let slot = owner?.read({ $0.slots[id] }), let board { LottieRenderXPCInterface.writeBoard(board, slot: slot, value: value) }
        }
        func setColor(_ id: Int64, keyPath: String, red: Double, green: Double, blue: Double) {
            if let value = owner?.read({ $0.colorMarks[id] }) { mark(id, value) }
        }
        func open(_ json: Data, options: Data, slot: Int32, reply: @escaping (Int64, Int32, Int32, Int32) -> Void) {
            guard let owner else { return }
            let s: (Bool, Int64, TimeInterval, (Int32, Int32, Int32), Bool) = owner.read {
                let full = $0.fullEverywhere || $0.fullSessions.contains(index)
                $0.nextId += 1; let id = $0.nextId
                if !full { $0.opened.append(id); instances.insert(id); $0.slots[id] = slot }
                return (full, id, $0.openDelay, $0.openTiming, $0.openSilently)
            }
            if s.0 { reply(LottieRenderXPCInterface.instanceLimitReached, 0, 0, 0) }
            else if s.4 { owner.update { $0.heldOpens.append(reply) } }
            else if s.2 > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + s.2) { reply(s.1, s.3.0, s.3.1, s.3.2) } }
            else { reply(s.1, s.3.0, s.3.1, s.3.2) }
        }
        func render(_ id: Int64, frame: Int32, count: Int32, step: Int32, width: Int32, height: Int32, bytesPerRow: Int32, reply: @escaping (Int32, Double) -> Void) {
            guard let owner else { return }
            let mode: RenderMode = owner.read {
                $0.renders.append(id); $0.requests.append((frame, count, step))
                let m = $0.renderModes[id] ?? .answer(duration: 0, delay: 0)
                if case .hold = m { $0.held.append(reply) }
                return m
            }
            switch mode {
            case let .answer(duration, delay):
                if delay > 0 { DispatchQueue.global().asyncAfter(deadline: .now() + delay) { reply(count, duration) } } else { reply(count, duration) }
            case let .hold(value): if let value { mark(id, value) }
            case .partial: reply(count - 1, 0)
            case .refuse: reply(0, 0)
            }
        }
        func closeAll() {
            owner?.update { let s = instances.sorted(); $0.closed.append(contentsOf: s); $0.closedOnInvalidation.append(contentsOf: s); instances.removeAll() }
        }
        func close(_ id: Int64, reply: @escaping () -> Void) {
            let v = owner?.read { $0.closed.append(id); instances.remove(id); return $0.closeMarks[id] }
            if let v { mark(id, v) } else { reply() }
        }
    }

    let lock = NSLock(), listener = NSXPCListener.anonymous()
    var connections: [NSXPCConnection] = [], nextId: Int64 = 1000, openDelay: TimeInterval = 0
    var openTiming: (start: Int32, end: Int32, fps: Int32) = (0, 30, 30), openSilently = false
    var heldOpens: [(Int64, Int32, Int32, Int32) -> Void] = [], fullSessions: Set<Int> = [], fullEverywhere = false
    var renderModes: [Int64: RenderMode] = [:], colorMarks: [Int64: UInt32] = [:], closeMarks: [Int64: UInt32] = [:], slots: [Int64: Int32] = [:]
    var boards: [IOSurface] = [], opened: [Int64] = [], closed: [Int64] = [], closedOnInvalidation: [Int64] = []
    var renders: [Int64] = [], requests: [(Int32, Int32, Int32)] = [], attaches = 0, held: [(Int32, Double) -> Void] = []

    override init() { super.init(); listener.delegate = self; listener.resume() }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let session = read { let s = Session(index: $0.connections.count, owner: $0); $0.connections.append(connection); return s }
        connection.exportedInterface = LottieRenderXPCInterface.service()
        connection.exportedObject = session
        connection.invalidationHandler = { [weak session] in session?.closeAll() }
        connection.interruptionHandler = { [weak session] in session?.closeAll() }
        connection.resume()
        return true
    }

    func makePool(connections: Int = 1, timeout: TimeInterval = 5) -> LottieRenderPool {
        let ep = listener.endpoint
        let p = LottieRenderPool(connections: connections) { NSXPCConnection(listenerEndpoint: ep) }
        p.timeoutOverride = timeout; p.isMainThread = { false }
        return p
    }

    func read<T>(_ body: (ScriptedLottieService) -> T) -> T { lock.lock(); defer { lock.unlock() }; return body(self) }
    func update(_ body: (ScriptedLottieService) -> Void) { lock.lock(); body(self); lock.unlock() }
    func invalidateAll() { read { let a = $0.connections; $0.connections = []; return a }.forEach { $0.invalidate() } }

    func waitUntil(_ timeout: TimeInterval = 3, _ condition: (ScriptedLottieService) -> Bool) -> Bool {
        let deadline = CFAbsoluteTimeGetCurrent() + timeout
        while CFAbsoluteTimeGetCurrent() < deadline { if read(condition) { return true }; Thread.sleep(forTimeInterval: 0.01) }
        return read(condition)
    }
}

final class LottieRenderFailureTests: XCTestCase {
    private var service: ScriptedLottieService!

    override func setUp() { super.setUp(); service = ScriptedLottieService() }
    override func tearDown() { service.invalidateAll(); service.listener.invalidate(); service = nil; super.tearDown() }

    private func render(_ renderer: LottieRemoteRenderer, frame: Int32) -> Bool {
        var buffer = [UInt8](repeating: 0, count: 32 * 128)
        return renderer.renderFrameIfPossible(with: frame, into: &buffer, width: 32, height: 32, bytesPerRow: 128)
    }

    private func onBackground<T>(_ body: @escaping () -> T) -> T {
        var result: T?; let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { result = body(); done.signal() }
        done.wait(); return result!
    }

    private func waitForRender(_ renderer: LottieRemoteRenderer, frame: Int32) -> Bool {
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while ProcessInfo.processInfo.systemUptime < deadline { if render(renderer, frame: frame) { return true }; Thread.sleep(forTimeInterval: 0.01) }
        return false
    }

    private func crash(_ pool: LottieRenderPool, holding renderers: [(LottieRemoteRenderer, UInt32?)]) {
        let channels = renderers.map { $0.0.channel }, gens = channels.map { $0.generation }
        service.update { for (r, mark) in renderers { $0.renderModes[r.id] = .hold(mark: mark) }; $0.held = [] }
        let done = renderers.map { item -> DispatchSemaphore in
            let s = DispatchSemaphore(value: 0)
            DispatchQueue.global().async { _ = self.render(item.0, frame: 0); s.signal() }
            return s
        }
        XCTAssertTrue(service.waitUntil { $0.held.count == renderers.count })
        service.invalidateAll()
        for s in done { XCTAssertEqual(s.wait(timeout: .now() + 3), .success) }
        XCTAssertTrue(service.waitUntil { _ in zip(channels, gens).allSatisfy { $0.generation > $1 } })
    }

    private func crashInSetColor(_ pool: LottieRenderPool, _ renderer: LottieRemoteRenderer) {
        let gen = pool.channels[0].generation
        service.update { $0.colorMarks[renderer.id] = LottieRenderXPCInterface.boardSlotCulprit }
        renderer.setColor(.red, forKeyPath: "**")
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].currentBoard.map { LottieRenderXPCInterface.readBoard($0.surface, slot: 0) == LottieRenderXPCInterface.boardSlotCulprit } ?? false })
        service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in pool.channels[0].generation > gen })
    }

    func testOpenTimeoutFullConnectionFallbackAndInvalidTiming() throws {
        let timed = service.makePool(timeout: 0.1)
        service.update { $0.openDelay = 0.3 }
        XCTAssertNil(timed.makeRenderer(json: "late"))
        XCTAssertTrue(service.waitUntil { $0.opened.count == LottieRenderPool.openAttempts && Set($0.closed) == Set($0.opened) })
        XCTAssertEqual(timed.failureCount(LottieRemoteRenderer.key(for: Data("late".utf8))), 0)
        XCTAssertTrue(service.waitUntil { _ in timed.channels[0].currentBoard?.freeSlotCount == LottieRenderXPCInterface.boardSlots })

        service.invalidateAll()
        service.update { $0.openDelay = 0; $0.fullSessions = [0]; $0.opened = []; $0.closed = [] }
        let pool = service.makePool(connections: 2, timeout: 2)
        let r = try XCTUnwrap(pool.makeRenderer(json: "first"))
        XCTAssertTrue(r.channel === pool.channels[1] && render(r, frame: 0))
        service.update { $0.fullEverywhere = true }
        XCTAssertNil(pool.makeRenderer(json: "second"))
        XCTAssertEqual(pool.failureCount(LottieRemoteRenderer.key(for: Data("second".utf8))), 0)
        service.update { $0.fullEverywhere = false }
        let s2 = pool.makeRenderer(json: "second")
        XCTAssertNotNil(s2)

        service.update { $0.fullSessions = []; $0.opened = []; $0.closed = [] }
        let invalidPool = service.makePool(timeout: 2)
        let invalid: [(Int32, Int32, Int32)] = [
            (Int32.min, 30, 30), (-1, 30, 30), (0, Int32.max, 30), (10, 5, 30),
            (0, LottieRenderXPCInterface.maximumFrameIndex + 1, 30), (0, 30, 0), (0, 30, -30), (0, 30, 241), (Int32.min, Int32.max, Int32.min),
        ]
        for (i, t) in invalid.enumerated() { service.update { $0.openTiming = t }; XCTAssertNil(invalidPool.makeRenderer(json: "invalid \(i)")) }
        XCTAssertTrue(service.waitUntil { $0.opened.count == invalid.count && Set($0.closed) == Set($0.opened) })
        service.update { $0.openTiming = (0, LottieRenderXPCInterface.maximumFrameIndex, 240) }
        let valid = try XCTUnwrap(invalidPool.makeRenderer(json: "valid"))
        XCTAssertEqual([valid.endFrame(), valid.fps()], [LottieRenderXPCInterface.maximumFrameIndex, 240])
        withExtendedLifetime((r, s2)) {}
    }

    func testCrashAttributionTwinsBoundedBlockingCloseAndSetColor() throws {
        let pool = service.makePool()
        let culprit = try XCTUnwrap(pool.makeRenderer(json: "culprit")), busy = try XCTUnwrap(pool.makeRenderer(json: "busy")), queued = try XCTUnwrap(pool.makeRenderer(json: "queued"))
        crash(pool, holding: [(culprit, LottieRenderXPCInterface.boardSlotCulprit), (busy, LottieRenderXPCInterface.boardSlotBusy), (queued, nil)])
        XCTAssertTrue(culprit.hasTerminalFailure && !busy.hasTerminalFailure && !queued.hasTerminalFailure)
        XCTAssertEqual(pool.suspicionCount(busy.key), 1); XCTAssertEqual(pool.failureCount(queued.key), 0)
        XCTAssertFalse(render(culprit, frame: 1) || render(culprit, frame: 0))
        XCTAssertTrue(render(busy, frame: 1) && render(queued, frame: 1))
        XCTAssertNil(pool.makeRenderer(json: "culprit"))
        let boards = service.read { $0.boards }
        XCTAssertGreaterThanOrEqual(boards.count, 2); XCTAssertFalse(boards[0] === boards[1])

        let t1 = try XCTUnwrap(pool.makeRenderer(json: "twin")), t2 = try XCTUnwrap(pool.makeRenderer(json: "twin"))
        crash(pool, holding: [(t1, LottieRenderXPCInterface.boardSlotBusy), (t2, LottieRenderXPCInterface.boardSlotCulprit)])
        XCTAssertTrue(t1.hasTerminalFailure && t2.hasTerminalFailure && !render(t1, frame: 0) && !render(t2, frame: 1))

        let trio = try ["a", "b", "c"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        for r in trio { for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned - 1 { pool.recordFailure(r.key) }; pool.recordSuspicion(r.key, "earlier") }
        crash(pool, holding: trio.map { ($0, LottieRenderXPCInterface.boardSlotBusy) })
        XCTAssertEqual(trio.filter { pool.isPoisoned($0.key) }.count, 1)
        for r in trio where !pool.isPoisoned(r.key) { XCTAssertEqual(pool.failureCount(r.key), LottieRenderPool.failuresBeforePoisoned - 1) }

        service.update { $0.closed = [] }
        var closing: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "teardown"))
        let closeKey = closing!.key
        service.update { $0.closeMarks[closing!.id] = LottieRenderXPCInterface.boardSlotCulprit }
        closing = nil
        XCTAssertTrue(service.waitUntil { $0.closed.count == 1 }); XCTAssertEqual(pool.suspicionCount(closeKey), 0)
        service.invalidateAll(); XCTAssertTrue(service.waitUntil { _ in pool.hasTerminalFailure(closeKey) })

        var released: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "recolor1"))
        let releasedKey = released!.key; crashInSetColor(pool, released!); released = nil
        XCTAssertTrue(pool.hasTerminalFailure(releasedKey))

        let reopening = try XCTUnwrap(pool.makeRenderer(json: "recolor2"))
        crashInSetColor(pool, reopening)
        service.update { $0.renderModes[$0.nextId + 1] = .refuse }
        XCTAssertFalse(render(reopening, frame: 0)); XCTAssertTrue(reopening.hasTerminalFailure)
    }

    func testSlowRendersTimeoutsPoisoningAndRefusedRecovery() throws {
        let pool = service.makePool()
        for d in [Double.nan, .infinity, -5] { XCTAssertFalse(pool.recordSlowRender(1, duration: d, frames: 1)) }
        XCTAssertEqual(pool.failureCount(1), 0); XCTAssertTrue(pool.recordSlowRender(1, duration: 1e300, frames: 1)); XCTAssertEqual(pool.failureCount(1), 1)

        let slow = try XCTUnwrap(pool.makeRenderer(json: "slow")), queued = try XCTUnwrap(pool.makeRenderer(json: "queued"))
        service.update {
            $0.renderModes[slow.id] = .answer(duration: LottieRenderXPCInterface.slowFrame * 2, delay: 0)
            $0.renderModes[queued.id] = .answer(duration: 0.01, delay: LottieRenderXPCInterface.slowFrame * 1.5)
        }
        XCTAssertTrue(render(slow, frame: 0) && render(queued, frame: 0))
        XCTAssertEqual(pool.failureCount(slow.key), 1); XCTAssertEqual(pool.failureCount(queued.key), 0)

        let timed = service.makePool(timeout: 0.1)
        service.update { $0.renders = []; $0.attaches = 0 }
        let stalled = try XCTUnwrap(timed.makeRenderer(json: "stalled"))
        service.update { $0.renderModes[stalled.id] = .answer(duration: 0.01, delay: 0.4) }
        for f in Int32(0) ..< 5 { XCTAssertFalse(render(stalled, frame: f * 3)) }
        XCTAssertEqual(service.read { $0.renders.count }, 1); XCTAssertEqual(service.read { $0.attaches }, 1)
        Thread.sleep(forTimeInterval: 0.5)
        service.update { $0.renderModes[stalled.id] = .answer(duration: 0.01, delay: 0) }
        XCTAssertTrue(render(stalled, frame: 20))
        XCTAssertEqual(service.read { $0.renders.count }, 2); XCTAssertEqual(service.read { $0.attaches }, 1); XCTAssertEqual(timed.failureCount(stalled.key), 0)

        let p2 = service.makePool(timeout: 2)
        service.update { $0.renders = []; $0.opened = []; $0.closed = [] }
        let poisoned = try XCTUnwrap(p2.makeRenderer(json: "poisoned")), pid = poisoned.id
        XCTAssertTrue(render(poisoned, frame: 0))
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned { p2.recordFailure(poisoned.key) }
        XCTAssertFalse(render(poisoned, frame: 10) || render(poisoned, frame: 20))
        XCTAssertEqual(service.read { $0.renders.count }, 1); XCTAssertTrue(service.waitUntil { $0.closed.contains(pid) }); XCTAssertEqual(service.read { $0.opened.count }, 1)

        service.update { $0.opened = []; $0.closed = [] }
        var refused: LottieRemoteRenderer? = try XCTUnwrap(p2.makeRenderer(json: "refused"))
        let first = refused!.id
        service.update { $0.renderModes[first] = .refuse }
        XCTAssertFalse(render(refused!, frame: 0)); XCTAssertTrue(service.waitUntil { $0.closed == [first] })
        XCTAssertTrue(render(refused!, frame: 1)); XCTAssertNotEqual(refused!.id, first)
        refused = nil; XCTAssertTrue(service.waitUntil { Set($0.closed) == Set($0.opened) && $0.opened.count == 2 })
    }

    func testStalledConnectionsSilentOpenBroadResetAndStallMonitor() throws {
        let pool = service.makePool(connections: 2, timeout: 0.1); pool.stallLimit = 0.3
        let stuck = try XCTUnwrap(pool.makeRenderer(json: "stuck")), other = try XCTUnwrap(pool.makeRenderer(json: "other"))
        XCTAssertFalse(stuck.channel === other.channel); XCTAssertTrue(render(other, frame: 0))
        let sg = stuck.channel.generation, og = other.channel.generation
        service.update { $0.renderModes[stuck.id] = .hold(mark: nil) }
        XCTAssertFalse(render(stuck, frame: 0) || render(stuck, frame: 1))
        XCTAssertTrue(service.waitUntil(4) { _ in stuck.channel.generation > sg }); XCTAssertEqual(other.channel.generation, og)
        XCTAssertTrue(render(stuck, frame: 2) && render(other, frame: 1))
        XCTAssertEqual(pool.failureCount(stuck.key), 0); XCTAssertEqual(pool.suspicionCount(stuck.key), 0)

        let silentPool = service.makePool(timeout: 0.1); silentPool.stallLimit = 0.3
        service.update { $0.openSilently = true }
        let gen0 = silentPool.channels[0].generation
        XCTAssertNil(silentPool.makeRenderer(json: "silent"))
        XCTAssertTrue(service.waitUntil(4) { _ in silentPool.channels[0].generation > gen0 })
        XCTAssertNil(silentPool.channels[0].oldestRequestStart)
        service.update { $0.openSilently = false }; XCTAssertNotNil(silentPool.makeRenderer(json: "silent"))

        let multi = service.makePool(connections: 3, timeout: 0.1); multi.stallLimit = 0.3
        let rs = try ["one", "two", "three"].map { try XCTUnwrap(multi.makeRenderer(json: $0)) }
        XCTAssertEqual(Set(rs.map { ObjectIdentifier($0.channel) }).count, 3)
        let gens = multi.channels.map { $0.generation }
        service.update { $0.renderModes[rs[0].id] = .hold(mark: nil); $0.renderModes[rs[1].id] = .hold(mark: nil) }
        XCTAssertFalse(render(rs[0], frame: 0) || render(rs[1], frame: 0))
        XCTAssertTrue(service.waitUntil(4) { _ in zip(multi.channels, gens).allSatisfy { $0.generation > $1 } })
        for (i, r) in rs.enumerated() { XCTAssertTrue(waitForRender(r, frame: 1), "renderer \(i)") }

        let recPool = service.makePool(timeout: 0.1)
        let rec = try XCTUnwrap(recPool.makeRenderer(json: "recovers")), ch = rec.channel
        service.update { $0.renderModes[rec.id] = .hold(mark: nil); $0.held = [] }
        XCTAssertFalse(render(rec, frame: 0))
        let stalled = try XCTUnwrap(ch.stalledRequest(olderThan: 0, now: LottieRenderChannel.uptime() + 1)), g1 = ch.generation
        service.update { $0.held.forEach { $0(1, 0) }; $0.held = [] }
        XCTAssertTrue(service.waitUntil { _ in ch.oldestRequestStart == nil })
        ch.reset("stalled", ifStalled: stalled); XCTAssertEqual(ch.generation, g1); XCTAssertTrue(render(rec, frame: 0))
        service.update { $0.renderModes[rec.id] = .hold(mark: nil) }; XCTAssertFalse(render(rec, frame: 5))
        let replaced = try XCTUnwrap(ch.stalledRequest(olderThan: 0, now: LottieRenderChannel.uptime() + 1))
        ch.reset("replaced"); XCTAssertTrue(service.waitUntil { _ in ch.generation > g1 })
        let regen = ch.generation; _ = ch.activeConnection; ch.reset("stale", ifStalled: replaced); XCTAssertEqual(ch.generation, regen)

        let broad = service.makePool(connections: 3, timeout: 0.1)
        let bs = try ["p", "q", "r"].map { try XCTUnwrap(broad.makeRenderer(json: $0)) }
        service.update { for r in bs.prefix(2) { $0.renderModes[r.id] = .hold(mark: nil) }; $0.held = [] }
        XCTAssertFalse(render(bs[0], frame: 0) || render(bs[1], frame: 0))
        let now = LottieRenderChannel.uptime() + 1
        let snap = bs.prefix(2).compactMap { r in r.channel.stalledRequest(olderThan: 0, now: now).map { (channel: r.channel, request: $0) } }
        XCTAssertEqual(snap.count, 2)
        service.update { $0.held.first?(1, 0); $0.held.removeFirst() }
        XCTAssertTrue(service.waitUntil { _ in bs.prefix(2).contains { $0.channel.oldestRequestStart == nil } })
        let ok = bs.prefix(2).first { $0.channel.oldestRequestStart == nil }!, before = bs.map { $0.channel.generation }
        broad.resetStalled(snap)
        for (i, r) in bs.enumerated() {
            if r === ok || i == 2 { XCTAssertEqual(r.channel.generation, before[i]) } else { XCTAssertGreaterThan(r.channel.generation, before[i]) }
        }

        let mon = service.makePool(timeout: 2); XCTAssertFalse(mon.isMonitorArmed)
        let mr = try XCTUnwrap(mon.makeRenderer(json: "monitor")); XCTAssertTrue(mon.isMonitorArmed)
        XCTAssertTrue(render(mr, frame: 0)); XCTAssertTrue(service.waitUntil(3) { _ in !mon.isMonitorArmed })
        service.update { $0.renderModes[mr.id] = .hold(mark: nil); $0.held = [] }
        XCTAssertFalse(render(mr, frame: 5)); XCTAssertTrue(mon.isMonitorArmed)
        Thread.sleep(forTimeInterval: 1.5); XCTAssertTrue(mon.isMonitorArmed)
        service.update { $0.held.forEach { $0(1, 0) }; $0.held = [] }
        XCTAssertTrue(service.waitUntil(3) { _ in !mon.isMonitorArmed })
    }

    func testRejectedFramesDoNotReachTheHelper() throws {
        service.update { $0.openTiming = (3, 10, 30) }
        let pool = service.makePool()
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "bounded animation"))
        for frame: Int32 in [.min, 2, 11, .max] {
            XCTAssertFalse(render(renderer, frame: frame))
        }
        XCTAssertTrue(render(renderer, frame: 3))
        XCTAssertEqual(service.read { $0.requests.map { $0.0 } }, [3])
    }

    func testPartialBatchNeverReachesPlayback() throws {
        let pool = service.makePool()
        let renderer = try XCTUnwrap(pool.makeRenderer(json: "partial batch"))
        XCTAssertTrue(render(renderer, frame: 0))
        let id = renderer.id
        service.update { $0.renderModes[id] = .partial }
        XCTAssertFalse(render(renderer, frame: 1))
        XCTAssertGreaterThan(try XCTUnwrap(service.read { $0.requests.last?.1 }), 1)
        XCTAssertTrue(service.waitUntil { $0.closed.contains(id) })
    }

    func testCleanPassPlaybackRulesAndBatchBounds() throws {
        service.update { $0.openTiming = (0, 30, 30) }
        let pool = service.makePool(timeout: 2), r = try XCTUnwrap(pool.makeRenderer(json: "late crash")), end = r.endFrame()
        pool.recordFailure(r.key); pool.recordFailure(r.key)
        let play: ([Int32]) -> Void = { for f in $0 { XCTAssertTrue(self.render(r, frame: f)) } }
        play(Array(0 ... end - 2) + [0]); XCTAssertEqual(pool.failureCount(r.key), 2)
        play([0, end - 2, end - 1, end, 0]); XCTAssertEqual(pool.failureCount(r.key), 2)
        play(Array(0 ... end)); XCTAssertEqual(pool.failureCount(r.key), 2)
        play(Array(0 ... 5)); XCTAssertEqual(pool.failureCount(r.key), 0)
        pool.recordFailure(r.key); play(Array(6 ... end) + [0]); XCTAssertEqual(pool.failureCount(r.key), 1)
        play(Array(1 ... end) + [0]); XCTAssertEqual(pool.failureCount(r.key), 0)

        let stepTwo = try XCTUnwrap(pool.makeRenderer(json: "step two")); pool.recordFailure(stepTwo.key)
        for _ in 0 ..< 2 { for f in stride(from: Int32(0), through: stepTwo.endFrame(), by: 2) { XCTAssertTrue(render(stepTwo, frame: f)) } }
        XCTAssertEqual(pool.failureCount(stepTwo.key), 1)

        let excl = try XCTUnwrap(pool.makeRenderer(json: "exclusive end")); pool.recordFailure(excl.key)
        for f in Array(excl.startFrame() ..< excl.endFrame()) + [0] { XCTAssertTrue(render(excl, frame: f)) }
        XCTAssertEqual(pool.failureCount(excl.key), 0)

        service.update { $0.requests = [] }
        let thirty = try XCTUnwrap(pool.makeRenderer(json: "thirty"))
        for _ in 0 ..< 2 { for f in thirty.startFrame() ..< thirty.endFrame() { XCTAssertTrue(render(thirty, frame: f)) } }
        for f in stride(from: thirty.startFrame(), to: thirty.endFrame(), by: 2) { XCTAssertTrue(render(thirty, frame: f)) }
        XCTAssertTrue(service.read { $0.requests }.filter { Int($0.0) + Int($0.1 - 1) * Int($0.2) >= Int(thirty.endFrame()) }.isEmpty)
    }

    func testMultiConnectionDeathResetIsolationAndRepeatedLosses() throws {
        let pool = service.makePool(connections: 3)
        let rs = try ["x", "y", "z"].map { try XCTUnwrap(pool.makeRenderer(json: $0)) }
        XCTAssertEqual(Set(rs.map { ObjectIdentifier($0.channel) }).count, 3)
        for r in rs { pool.recordSuspicion(r.key, "earlier") }
        XCTAssertEqual(pool.serviceGeneration, 0)
        crash(pool, holding: rs.map { ($0, LottieRenderXPCInterface.boardSlotBusy) })
        XCTAssertEqual(pool.serviceGeneration, 1); XCTAssertEqual(rs.map { pool.failureCount($0.key) }.reduce(0, +), 1)
        for r in rs where pool.failureCount(r.key) == 0 { XCTAssertEqual(pool.suspicionCount(r.key), 1) }
        for r in rs { XCTAssertTrue(render(r, frame: 1)) }
        crash(pool, holding: rs.map { ($0, LottieRenderXPCInterface.boardSlotCulprit) })
        XCTAssertEqual(pool.serviceGeneration, 2); XCTAssertTrue(rs.allSatisfy { $0.hasTerminalFailure })

        let p2 = service.makePool(connections: 2, timeout: 0.1)
        let f1 = try XCTUnwrap(p2.makeRenderer(json: "first")), f2 = try XCTUnwrap(p2.makeRenderer(json: "second"))
        XCTAssertFalse(f1.channel === f2.channel)
        for r in [f1, f2] { p2.recordSuspicion(r.key, "earlier") }
        let g = f1.channel.generation; XCTAssertTrue(f1.channel.reset("stalled"))
        XCTAssertTrue(service.waitUntil { _ in f1.channel.generation > g }); XCTAssertEqual(p2.serviceGeneration, 0)
        XCTAssertTrue(render(f1, frame: 5) && render(f2, frame: 5)); p2.timeoutOverride = 5
        crash(p2, holding: [(f1, LottieRenderXPCInterface.boardSlotBusy), (f2, LottieRenderXPCInterface.boardSlotBusy)])
        XCTAssertEqual(p2.serviceGeneration, 1); XCTAssertEqual(p2.failureCount(f1.key) + p2.failureCount(f2.key), 1)

        let p4 = service.makePool(connections: 4, timeout: 2)
        let r4 = try (0 ..< 4).map { try XCTUnwrap(p4.makeRenderer(json: "healthy-\($0)")) }
        XCTAssertEqual(Set(r4.map { ObjectIdentifier($0.channel) }).count, 4); XCTAssertTrue(r4.allSatisfy { render($0, frame: 0) })
        service.invalidateAll(); XCTAssertTrue(service.waitUntil { _ in p4.channels.allSatisfy { $0.activeConnection == nil } })
        XCTAssertTrue(r4.allSatisfy { render($0, frame: 1) })
        service.invalidateAll(); XCTAssertTrue(service.waitUntil { _ in p4.channels.allSatisfy { $0.activeConnection == nil } })
        Thread.sleep(forTimeInterval: 0.4)
        XCTAssertEqual(r4.filter { render($0, frame: 2) }.count, 4); XCTAssertNotNil(p4.makeRenderer(json: "brand-new"))
    }

    func testInterruptedOpenLateAttributionTerminalCheckerStaleGenAndBackoff() throws {
        let pool = service.makePool(timeout: 2); service.update { $0.openDelay = 0.3 }
        let ch = pool.channels[0]; var r1: LottieRemoteRenderer?; let d1 = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { r1 = pool.makeRenderer(json: "interrupted"); d1.signal() }
        XCTAssertTrue(service.waitUntil { $0.opened.count == 1 })
        ch.lost(ch.activeConnection, invalidated: false)
        XCTAssertEqual(d1.wait(timeout: .now() + 3), .success)
        let opened = service.read { $0.opened }
        XCTAssertEqual(opened.count, 2); XCTAssertTrue(service.waitUntil { $0.closed == [opened[0]] })
        XCTAssertEqual(service.read { $0.closedOnInvalidation }, [opened[0]]); XCTAssertEqual(r1?.id, opened[1])

        service.update { $0.openDelay = 0.2; $0.opened = []; $0.closed = [] }
        let data = Data("late attributed open".utf8), d2 = DispatchSemaphore(value: 0); var r2: LottieRemoteRenderer?
        DispatchQueue.global().async { r2 = pool.makeRenderer(data: data); d2.signal() }
        XCTAssertTrue(service.waitUntil { $0.opened.count == 1 })
        pool.recordCulprit(LottieRemoteRenderer.key(for: data), "test")
        XCTAssertEqual(d2.wait(timeout: .now() + 3), .success); XCTAssertNil(r2)
        XCTAssertTrue(service.waitUntil { $0.closed == $0.opened })

        service.update { $0.openDelay = 0 }
        var checked: LottieRemoteRenderer? = try XCTUnwrap(pool.makeRenderer(json: "released checker"))
        weak let ref = checked; let key = checked!.key, check = checked!.terminalFailureCheck
        XCTAssertFalse(check()); checked = nil; XCTAssertNil(ref); pool.recordCulprit(key, "test"); XCTAssertTrue(check())

        var launches = 0
        let staleCh = LottieRenderChannel { launches += 1; return NSXPCConnection(listenerEndpoint: self.service.listener.endpoint) }
        let req = staleCh.reservingRequest { svc, slot, reply in svc.open(Data("gen-test".utf8), options: Data(), slot: slot) { id, _, _, _ in reply(id) } }
        XCTAssertNotNil(req.pending.wait(timeout: 2)); XCTAssertEqual(launches, 1)
        let sg = req.generation; XCTAssertTrue(staleCh.reset("test-reset")); XCTAssertNotEqual(staleCh.generation, sg)
        var sent = false; staleCh.send(generation: sg) { _ in sent = true }; XCTAssertFalse(sent)
        let sp: LottieRenderPending<Bool> = staleCh.request(generation: sg) { _, reply in reply(true) }
        if case .failed = sp.wait(timeout: 1) {} else { XCTFail() }
        staleCh.close(42, slot: req.slot, key: 1, pool: nil, generation: sg); XCTAssertEqual(launches, 1)

        var now: CFAbsoluteTime = 1000
        let bp = service.makePool(timeout: 2); bp.clock = { now }; bp.recordLifetime = 10; bp.maximumRecords = 8
        for k in 0 ..< 40 { bp.recordFailure(k); now += 1 }
        XCTAssertLessThanOrEqual(bp.recordCount, 8); XCTAssertEqual(bp.failureCount(39), 1); XCTAssertEqual(bp.failureCount(0), 0)
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned { bp.recordFailure(1000) }
        XCTAssertTrue(bp.isPoisoned(1000))
        now += 11; XCTAssertEqual(bp.failureCount(39), 0); XCTAssertTrue(bp.isPoisoned(1000))
        now += LottieRenderPool.poisonBase; XCTAssertFalse(bp.isPoisoned(1000)); XCTAssertEqual(bp.failureCount(1000), 0)
        bp.recordFailure(5000); XCTAssertLessThanOrEqual(bp.recordCount, 8); XCTAssertEqual(bp.failureCount(5000), 1)

        var now2: CFAbsoluteTime = 1000
        let bp2 = service.makePool(timeout: 2); bp2.clock = { now2 }
        let bk = LottieRemoteRenderer.key(for: Data("backoff".utf8))
        XCTAssertNotNil(bp2.makeRenderer(json: "backoff"))
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned { bp2.recordFailure(bk) }
        XCTAssertNil(bp2.makeRenderer(json: "backoff"))
        now2 += LottieRenderPool.poisonBase - 1; XCTAssertTrue(bp2.isPoisoned(bk))
        now2 += 2; XCTAssertFalse(bp2.isPoisoned(bk)); XCTAssertNotNil(bp2.makeRenderer(json: "backoff"))
        bp2.recordFailure(bk); now2 += LottieRenderPool.poisonBase * 2 - 1; XCTAssertTrue(bp2.isPoisoned(bk))
        now2 += 2; XCTAssertFalse(bp2.isPoisoned(bk))
    }

    func testWaitingRenderDeadlinesAndMainThreadNonBlocking() throws {
        let pool = service.makePool(timeout: 0.05), exp = try XCTUnwrap(pool.makeRenderer(json: "export"))
        service.update { $0.renderModes[exp.id] = .answer(duration: 0, delay: 0.2) }
        var buf = [UInt8](repeating: 0, count: 32 * 128)
        XCTAssertEqual(onBackground { (Int32(0) ..< 6).map { exp.renderFrameWaiting(with: $0, into: &buf, width: 32, height: 32, bytesPerRow: 128, timeout: 3) } }, Array(repeating: true, count: 6))
        service.update { $0.renderModes[exp.id] = .hold(mark: nil) }
        let t0 = CFAbsoluteTimeGetCurrent()
        XCTAssertFalse(onBackground { exp.renderFrameWaiting(with: 20, into: &buf, width: 32, height: 32, bytesPerRow: 128, timeout: 0.3) })
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - t0, 1.0)

        let deadPool = service.makePool(), dr = try XCTUnwrap(deadPool.makeRenderer(json: "deadline")), dg = dr.channel.generation
        service.update { $0.openSilently = true }; service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in dr.channel.generation > dg })
        let t1 = CFAbsoluteTimeGetCurrent()
        XCTAssertFalse(onBackground { dr.renderFrameWaiting(with: 0, into: &buf, width: 32, height: 32, bytesPerRow: 128, timeout: 0.3) })
        XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - t1, 0.5)

        service.update { $0.openSilently = false; $0.opened = []; $0.renders = []; $0.heldOpens = [] }
        let mainPool = service.makePool(); mainPool.timeoutOverride = nil; mainPool.isMainThread = { Thread.isMainThread }
        let ms0 = CFAbsoluteTimeGetCurrent()
        XCTAssertNil(mainPool.makeRenderer(json: "main")); XCTAssertLessThan(CFAbsoluteTimeGetCurrent() - ms0, 0.01); XCTAssertEqual(service.read { $0.opened.count }, 0)
        let hung = try XCTUnwrap(onBackground { mainPool.makeRenderer(json: "hung") })
        service.update { $0.renderModes[hung.id] = .hold(mark: nil) }
        func worstMainBlock(_ n: Int, _ body: (Int) -> Void) -> TimeInterval {
            XCTAssertTrue(Thread.isMainThread); var worst: TimeInterval = 0
            for i in 0 ..< n { let s = CFAbsoluteTimeGetCurrent(); body(i); worst = max(worst, CFAbsoluteTimeGetCurrent() - s); Thread.sleep(forTimeInterval: 0.002) }
            return worst
        }
        let hungRenders = worstMainBlock(200) { XCTAssertFalse(render(hung, frame: Int32($0 % 30))) }
        XCTAssertEqual(service.read { $0.renders.count }, 1)
        let hg = hung.channel.generation; service.update { $0.openSilently = true }; service.invalidateAll()
        XCTAssertTrue(service.waitUntil { _ in hung.channel.generation > hg })
        let hungOpens = worstMainBlock(200) { XCTAssertFalse(render(hung, frame: Int32($0 % 30))) }
        XCTAssertTrue(service.waitUntil { $0.heldOpens.count == 1 })
        XCTAssertLessThan(hungRenders, 0.02); XCTAssertLessThan(hungOpens, 0.02)

        service.update { $0.openSilently = false; $0.renders = [] }
        let laterPool = service.makePool(); laterPool.isMainThread = { Thread.isMainThread }
        let later = try XCTUnwrap(onBackground { laterPool.makeRenderer(json: "later") })
        service.update { $0.renderModes[later.id] = .answer(duration: 0, delay: 0.05) }
        XCTAssertFalse(render(later, frame: 0))
        XCTAssertTrue(service.waitUntil { _ in self.render(later, frame: 0) }); XCTAssertEqual(service.read { $0.renders.count }, 1)
    }
}
