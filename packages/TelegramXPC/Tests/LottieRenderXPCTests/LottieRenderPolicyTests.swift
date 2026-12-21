import XCTest
@testable import LottieRenderXPC

final class LottieRenderPolicyTests: XCTestCase {
    private func makePool(connections: Int = 1, clock: @escaping () -> CFAbsoluteTime) -> LottieRenderPool {
        let pool = LottieRenderPool(connections: connections) { NSXPCConnection(serviceName: "unused") }
        pool.clock = clock
        return pool
    }

    func testPoisonPersistenceEvictionFailClosedCapacityAndLaunchBackoff() throws {
        let serviceName = "org.telegram.tests.same-lottie-service"
        let first = try XCTUnwrap(LottieRenderPool.install(serviceName: serviceName))
        let installedKey = LottieRemoteRenderer.key(for: Data("reinstalled poison".utf8))
        first.recordCulprit(installedKey, "test")
        let second = try XCTUnwrap(LottieRenderPool.install(serviceName: serviceName))
        XCTAssertTrue(first === second && second.hasTerminalFailure(installedKey))

        var starts = 0, now: CFAbsoluteTime = 100
        let pool = LottieRenderPool(connections: 1) { starts += 1; return NSXPCConnection(serviceName: "unused") }
        pool.clock = { now }; pool.isMainThread = { false }; pool.maximumRecords = 2
        let data = Data("attributed animation".utf8), key = LottieRemoteRenderer.key(for: data)
        pool.recordCulprit(key, "test"); pool.recordCleanLoop(key, since: now + 1)
        for other in 0 ..< 10 { pool.recordFailure(other) }
        now += 7 * 24 * 3600
        XCTAssertTrue(pool.hasTerminalFailure(key) && pool.isPoisoned(key))
        XCTAssertNil(pool.makeRenderer(data: data, options: LottieRenderOptions(fitzModifier: 3, color: [1, 0, 0])))
        XCTAssertEqual(starts, 0)

        let capped = makePool { now }
        for k in 0 ... LottieRenderPool.maximumTerminalPayloads { capped.recordCulprit(k, "test") }
        XCTAssertTrue(capped.hasTerminalFailure(0) && capped.hasTerminalFailure(Int.max))

        now = 100
        let backoff = makePool(connections: 4) { now }
        for _ in 0 ..< 32 { XCTAssertTrue(backoff.admitLaunch()) }
        backoff.serviceDied(backoff.serviceGeneration)
        for _ in 0 ..< 4 { XCTAssertTrue(backoff.admitLaunch()) }
        backoff.serviceDied(backoff.serviceGeneration); XCTAssertFalse(backoff.admitLaunch())
        now += 0.25; for _ in 0 ..< 4 { XCTAssertTrue(backoff.admitLaunch()) }
        backoff.serviceDied(backoff.serviceGeneration); now += 0.25; XCTAssertFalse(backoff.admitLaunch())
        now += 0.25; XCTAssertTrue(backoff.admitLaunch())
        for _ in 0 ..< 5 { backoff.serviceDied(backoff.serviceGeneration); now += 8 }
        XCTAssertFalse(backoff.admitLaunch()); now = 160.5; XCTAssertTrue(backoff.admitLaunch())

        now = 100
        let dedup = makePool(connections: 4) { now }
        let proc = LottieServiceProcess(pid: 10, started: 1)
        dedup.recordConnectionReset(process: proc); dedup.recordConnectionReset(process: proc)
        dedup.serviceDied(dedup.serviceGeneration, process: proc); XCTAssertTrue(dedup.admitLaunch())
        dedup.serviceDied(dedup.serviceGeneration, process: LottieServiceProcess(pid: 11, started: 2))
        XCTAssertFalse(dedup.admitLaunch()); now += 0.25; XCTAssertTrue(dedup.admitLaunch())

        now = 100
        let loss = makePool { now }
        loss.serviceDied(0); XCTAssertTrue(loss.admitLaunch())
        loss.serviceDied(1); XCTAssertFalse(loss.admitLaunch())
        now += 0.25; XCTAssertTrue(loss.admitLaunch()); XCTAssertFalse(loss.hasTerminalFailure(1))

        now = 100
        let reset = makePool { now }
        reset.recordConnectionReset(); XCTAssertTrue(reset.admitLaunch())
        reset.recordConnectionReset(); XCTAssertFalse(reset.admitLaunch())
        now += 0.25; XCTAssertTrue(reset.admitLaunch())
        XCTAssertEqual(reset.serviceGeneration, 0); XCTAssertFalse(reset.hasTerminalFailure(1))
    }
}
