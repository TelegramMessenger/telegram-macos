import XCTest
@testable import LottieRenderXPC

final class LottieRenderPolicyTests: XCTestCase {
    func testReinstallingShareServicePreservesSessionPoison() throws {
        let serviceName = "org.telegram.tests.same-lottie-service"
        let first = try XCTUnwrap(LottieRenderPool.install(serviceName: serviceName))
        let key = LottieRemoteRenderer.key(for: Data("reinstalled poison".utf8))
        first.recordCulprit(key, "test", crash: 0)
        let second = try XCTUnwrap(LottieRenderPool.install(serviceName: serviceName))
        XCTAssertTrue(first === second)
        XCTAssertTrue(second.hasTerminalFailure(key))
    }

    func testAttributedPayloadSurvivesCleanPlaybackTimeAndRecordEviction() {
        var starts = 0
        let pool = LottieRenderPool(connections: 1) {
            starts += 1
            return NSXPCConnection(serviceName: "unused")
        }
        var now: CFAbsoluteTime = 100
        pool.clock = { now }
        pool.isMainThread = { false }
        pool.maximumRecords = 2
        let data = Data("attributed animation".utf8)
        let key = LottieRemoteRenderer.key(for: data)
        pool.recordCulprit(key, "test", crash: 0)
        pool.recordCleanLoop(key, since: now + 1)
        for other in 0 ..< 10 { pool.recordFailure(other) }
        now += 7 * 24 * 3600
        XCTAssertTrue(pool.hasTerminalFailure(key))
        XCTAssertTrue(pool.isPoisoned(key))
        let recolored = LottieRenderOptions(fitzModifier: 3, color: [1, 0, 0])
        XCTAssertEqual(LottieRemoteRenderer.key(for: data, options: recolored), key)
        XCTAssertNil(pool.makeRenderer(data: data, options: recolored))
        XCTAssertEqual(starts, 0)
    }

    func testTerminalPayloadCapacityFailsClosedWithoutForgetting() {
        let pool = LottieRenderPool(connections: 1) { NSXPCConnection(serviceName: "unused") }
        for key in 0 ... LottieRenderPool.maximumTerminalPayloads {
            pool.recordCulprit(key, "test", crash: key)
        }
        XCTAssertTrue(pool.hasTerminalFailure(0))
        XCTAssertTrue(pool.hasTerminalFailure(Int.max))
    }

    func testConnectionLaunchesAreBoundedAcrossChannelsAndBackOff() {
        let pool = LottieRenderPool(connections: 4) { NSXPCConnection(serviceName: "unused") }
        var now: CFAbsoluteTime = 100
        pool.clock = { now }
        for _ in 0 ..< 32 { XCTAssertTrue(pool.admitLaunch()) }
        pool.serviceDied(pool.serviceGeneration)
        for _ in 0 ..< 4 { XCTAssertTrue(pool.admitLaunch()) }
        pool.serviceDied(pool.serviceGeneration)
        XCTAssertFalse(pool.admitLaunch())
        now += 0.25
        for _ in 0 ..< 4 { XCTAssertTrue(pool.admitLaunch()) }
        pool.serviceDied(pool.serviceGeneration)
        now += 0.25
        XCTAssertFalse(pool.admitLaunch())
        now += 0.25
        XCTAssertTrue(pool.admitLaunch())
        for _ in 0 ..< 5 {
            pool.serviceDied(pool.serviceGeneration)
            now += 8
        }
        XCTAssertFalse(pool.admitLaunch())
        now = 160.5
        XCTAssertTrue(pool.admitLaunch())
    }

    func testOneServiceProcessIsChargedOnceAcrossConnections() {
        let pool = LottieRenderPool(connections: 4) { NSXPCConnection(serviceName: "unused") }
        var now: CFAbsoluteTime = 100
        pool.clock = { now }
        let first = LottieServiceProcess(pid: 10, started: 1)
        pool.recordConnectionReset(process: first)
        pool.recordConnectionReset(process: first)
        pool.serviceDied(pool.serviceGeneration, process: first)
        XCTAssertTrue(pool.admitLaunch())
        pool.serviceDied(pool.serviceGeneration, process: LottieServiceProcess(pid: 11, started: 2))
        XCTAssertFalse(pool.admitLaunch())
        now += 0.25
        XCTAssertTrue(pool.admitLaunch())
    }

    func testUnattributedServiceLossDoesNotPoisonPayloads() {
        let pool = LottieRenderPool(connections: 1) { NSXPCConnection(serviceName: "unused") }
        var now: CFAbsoluteTime = 100
        pool.clock = { now }
        pool.serviceDied(0)
        XCTAssertTrue(pool.admitLaunch())
        pool.serviceDied(1)
        XCTAssertFalse(pool.admitLaunch())
        now += 0.25
        XCTAssertTrue(pool.admitLaunch())
        XCTAssertFalse(pool.hasTerminalFailure(1))
    }

    func testStalledConnectionResetsBackOffWithoutSplittingCrashAttribution() {
        let pool = LottieRenderPool(connections: 1) { NSXPCConnection(serviceName: "unused") }
        var now: CFAbsoluteTime = 100
        pool.clock = { now }
        pool.recordConnectionReset()
        XCTAssertTrue(pool.admitLaunch())
        pool.recordConnectionReset()
        XCTAssertFalse(pool.admitLaunch())
        now += 0.25
        XCTAssertTrue(pool.admitLaunch())
        XCTAssertEqual(pool.serviceGeneration, 0)
        XCTAssertFalse(pool.hasTerminalFailure(1))
    }
}
