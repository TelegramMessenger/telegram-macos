import XCTest
import AppKit
import TLottie
@testable import LottieRenderXPC
@testable import LottieRenderServer

final class LottieRenderXPCTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: LottieRenderService!
    private var pool: LottieRenderPool!

    override func setUp() {
        super.setUp()
        service = LottieRenderService()
        service.requiresSandbox = false
        listener = NSXPCListener.anonymous()
        listener.delegate = service
        listener.resume()
        let endpoint = listener.endpoint
        pool = LottieRenderPool(connections: 2, makeConnection: {
            return NSXPCConnection(listenerEndpoint: endpoint)
        })
        pool.isMainThread = { false }
    }

    override func tearDown() {
        pool = nil
        listener.invalidate()
        listener = nil
        service = nil
        super.tearDown()
    }

    private func animation(_ name: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let url = root.appendingPathComponent("Resources/tgs/\(name).tgs")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", url.path]
        let pipe = Pipe()
        process.standardOutput = pipe
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return try XCTUnwrap(String(data: data, encoding: .utf8))
    }

    private func localFrame(_ bridge: TLottieBridge, frame: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data {
        var data = Data(count: Int(height) * Int(bytesPerRow))
        data.withUnsafeMutableBytes { bytes in
            bridge.renderFrame(with: frame, into: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), width: width, height: height, bytesPerRow: bytesPerRow)
        }
        return data
    }

    private func remoteFrame(_ renderer: LottieRemoteRenderer, frame: Int32, width: Int32, height: Int32, bytesPerRow: Int32) -> Data? {
        var data = Data(count: Int(height) * Int(bytesPerRow))
        let ok = data.withUnsafeMutableBytes { bytes in
            renderer.renderFrameIfPossible(with: frame, into: bytes.baseAddress!.assumingMemoryBound(to: UInt8.self), width: width, height: height, bytesPerRow: bytesPerRow)
        }
        return ok ? data : nil
    }

    func testCompressedInputIsInflatedAndTransformedInsideService() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let compressed = try Data(contentsOf: root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        let plain = try animation("menu_bookmark")
        XCTAssertEqual(lottieRenderJSON(compressed, options: LottieRenderOptions()), plain)
        XCTAssertNil(lottieRenderJSON(compressed, options: LottieRenderOptions(maximumOutputSize: plain.utf8.count - 1)))
        XCTAssertNil(lottieRenderJSON(compressed + compressed, options: LottieRenderOptions()))
        XCTAssertNil(lottieRenderJSON(compressed.dropLast(), options: LottieRenderOptions()))
        let colored = Data("{\"k\":[0.9686274509803922,0.49411764705882355,0.2549019607843137,1]}".utf8)
        XCTAssertEqual(lottieRenderJSON(colored, options: LottieRenderOptions(color: [0.1, 0.2, 0.3])), "{\"k\":[0.1,0.2,0.3,1]}")
        XCTAssertEqual(lottieRenderJSON(colored, options: LottieRenderOptions(fitzModifier: 0)), "{\"k\":[0.792156862745098,0.5647058823529412,0.47843137254901963,1]}")
        let remote = try XCTUnwrap(pool.makeRenderer(data: compressed))
        let local = try XCTUnwrap(TLottieBridge(json: plain))
        XCTAssertEqual(remote.startFrame(), local.startFrame())
        XCTAssertEqual(remote.endFrame(), local.endFrame())
        XCTAssertEqual(remote.fps(), local.fps())
    }

    func testRemoteFramesMatchInProcessRendering() throws {
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let json = try animation(name)
            let local = try XCTUnwrap(TLottieBridge(json: json))
            let remote = try XCTUnwrap(pool.makeRenderer(json: json))
            XCTAssertEqual(remote.startFrame(), local.startFrame())
            XCTAssertEqual(remote.endFrame(), local.endFrame())
            XCTAssertEqual(remote.fps(), local.fps())
            var drawn = false
            for (width, height, bytesPerRow) in [(Int32(60), Int32(60), Int32(240)), (100, 100, 448), (180, 120, 720)] {
                for frame in [remote.startFrame(), (remote.startFrame() + remote.endFrame()) / 2, remote.endFrame() - 1] {
                    let expected = localFrame(local, frame: frame, width: width, height: height, bytesPerRow: bytesPerRow)
                    let actual = try XCTUnwrap(remoteFrame(remote, frame: frame, width: width, height: height, bytesPerRow: bytesPerRow))
                    XCTAssertEqual(actual, expected, "\(name) frame \(frame) \(width)x\(height)/\(bytesPerRow)")
                    drawn = drawn || expected.contains(where: { $0 != 0 })
                }
            }
            XCTAssertTrue(drawn, "\(name) rendered only blank frames")
        }
    }

    func testSequentialPlaybackMatchesInProcessRenderingFrameByFrame() throws {
        let json = try animation("fragment_username")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        let color = NSColor(srgbRed: 0.3, green: 0.8, blue: 0.4, alpha: 1)
        for loop in 0 ..< 2 {
            var frame = remote.startFrame()
            while frame <= remote.endFrame() {
                if loop == 1, frame == (remote.startFrame() + remote.endFrame()) / 2 {
                    local.setColor(color, forKeyPath: "**")
                    remote.setColor(color, forKeyPath: "**")
                }
                let expected = localFrame(local, frame: frame, width: 72, height: 72, bytesPerRow: 320)
                let actual = try XCTUnwrap(remoteFrame(remote, frame: frame, width: 72, height: 72, bytesPerRow: 320))
                XCTAssertEqual(actual, expected, "loop \(loop) frame \(frame)")
                frame += loop == 0 ? 1 : 2
            }
        }
    }

    func testRecoloredFramesMatchInProcessRendering() throws {
        let json = try animation("menu_bookmark")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let plain = try XCTUnwrap(pool.makeRenderer(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        let color = NSColor(srgbRed: 0.9, green: 0.2, blue: 0.1, alpha: 1)
        local.setColor(color, forKeyPath: "**")
        remote.setColor(color, forKeyPath: "**")
        let expected = localFrame(local, frame: 10, width: 90, height: 90, bytesPerRow: 360)
        let actual = try XCTUnwrap(remoteFrame(remote, frame: 10, width: 90, height: 90, bytesPerRow: 360))
        let uncolored = try XCTUnwrap(remoteFrame(plain, frame: 10, width: 90, height: 90, bytesPerRow: 360))
        XCTAssertEqual(actual, expected)
        XCTAssertNotEqual(actual, uncolored)
    }

    func testInvalidAnimationsGiveNoRenderer() {
        XCTAssertNil(pool.makeRenderer(json: "{"))
        XCTAssertNil(pool.makeRenderer(json: "not lottie"))
        XCTAssertNil(pool.makeRenderer(json: ""))
    }

    func testInvalidFrameSizesAreRefused() throws {
        let remote = try XCTUnwrap(pool.makeRenderer(json: try animation("menu_bookmark")))
        XCTAssertNil(remoteFrame(remote, frame: 0, width: 0, height: 10, bytesPerRow: 40))
        XCTAssertNil(remoteFrame(remote, frame: 0, width: 10, height: 10, bytesPerRow: 36))
        XCTAssertNil(remoteFrame(remote, frame: 0, width: 20000, height: 10, bytesPerRow: 80000))
        XCTAssertNil(remoteFrame(remote, frame: 0, width: 10, height: 10, bytesPerRow: 42))
        XCTAssertFalse(LottieRenderXPCInterface.isValidFrame(width: 16384, height: 16384, bytesPerRow: 65536))
    }

    func testTallFramesWithinTheByteCapMatchInProcessRendering() throws {
        let json = try animation("menu_bookmark")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        let expected = localFrame(local, frame: 12, width: 1440, height: 5920, bytesPerRow: 5760)
        let actual = try XCTUnwrap(remoteFrame(remote, frame: 12, width: 1440, height: 5920, bytesPerRow: 5760))
        XCTAssertEqual(actual, expected)
    }

    func testInstanceIdsAreRandomAndUnique() {
        let session = LottieRenderSession(sandboxed: true)
        let json = Data("{\"v\":\"5.5.2\",\"fr\":30,\"ip\":0,\"op\":10,\"w\":10,\"h\":10,\"layers\":[]}".utf8)
        var ids: [Int64] = []
        let lock = NSLock()
        let done = expectation(description: "opened")
        done.expectedFulfillmentCount = 8
        for _ in 0 ..< 8 {
            session.open(json, slot: LottieRenderXPCInterface.untrackedSlot) { id, _, _, _ in
                lock.lock()
                ids.append(id)
                lock.unlock()
                done.fulfill()
            }
        }
        wait(for: [done], timeout: 10)
        XCTAssertEqual(ids.count, 8)
        XCTAssertFalse(ids.contains(0))
        XCTAssertEqual(Set(ids).count, 8)
        XCTAssertTrue(ids.allSatisfy { $0 > 1000 })
    }

    func testPendingCallReportsTimeoutAndIgnoresALateReply() {
        let pending = LottieRenderPending<Int32>()
        if case .timedOut = pending.wait(timeout: 0.05) {
        } else {
            XCTFail("expected a timeout")
        }
        pending.finish(3)
        let failed = LottieRenderPending<Int32>()
        failed.finish(nil)
        if case .failed = failed.wait(timeout: 1) {
        } else {
            XCTFail("expected a failure")
        }
        let answered = LottieRenderPending<Int32>()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) {
            answered.finish(2)
        }
        if case let .value(value) = answered.wait(timeout: 2) {
            XCTAssertEqual(value, 2)
        } else {
            XCTFail("expected a value")
        }
    }

    func testRendererReopensAfterTheServiceConnectionIsLost() throws {
        let json = try animation("menu_apps")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        let color = NSColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        local.setColor(color, forKeyPath: "**")
        remote.setColor(color, forKeyPath: "**")
        let expected = localFrame(local, frame: 5, width: 64, height: 64, bytesPerRow: 256)
        XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: 5, width: 64, height: 64, bytesPerRow: 256)), expected)
        service.invalidateAll()
        var recovered: Data?
        for _ in 0 ..< 50 where recovered == nil {
            recovered = remoteFrame(remote, frame: 5, width: 64, height: 64, bytesPerRow: 256)
            if recovered == nil {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        XCTAssertEqual(try XCTUnwrap(recovered), expected)
    }

    func testInterruptedConnectionFreesTheRealServiceInstanceBeforeRetry() throws {
        let json = try animation("menu_bookmark")
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        XCTAssertGreaterThan(remote.id, 0)
        XCTAssertEqual(service.instanceCount, 1)
        remote.channel.lost(remote.channel.activeConnection, invalidated: false)
        let deadline = CFAbsoluteTimeGetCurrent() + 3
        while service.instanceCount != 0, CFAbsoluteTimeGetCurrent() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(service.instanceCount, 0)
        let replacement = try XCTUnwrap(pool.makeRenderer(json: json))
        XCTAssertGreaterThan(replacement.id, 0)
        XCTAssertEqual(service.instanceCount, 1)
        withExtendedLifetime((remote, replacement)) {}
    }

    func testServiceSessionCloseAllRemovesOpenedInstances() throws {
        let session = LottieRenderSession(sandboxed: true)
        let opened = expectation(description: "instance opened in service session")
        session.open(Data(try animation("menu_bookmark").utf8), slot: LottieRenderXPCInterface.untrackedSlot) { id, _, _, _ in
            XCTAssertGreaterThan(id, 0)
            opened.fulfill()
        }
        wait(for: [opened], timeout: 3)
        XCTAssertEqual(session.instanceCount, 1)
        session.closeAll()
        XCTAssertEqual(session.instanceCount, 0)
    }

    func testQueuedOpenDoesNotKeepADisconnectedServiceSessionAlive() throws {
        let json = Data(try animation("menu_bookmark").utf8)
        let answered = expectation(description: "open completes after session teardown")
        LottieRenderSession.workQueue.suspend()
        var session: LottieRenderSession? = LottieRenderSession(sandboxed: true)
        weak var weakSession = session
        session?.open(json, slot: LottieRenderXPCInterface.untrackedSlot) { id, _, _, _ in
            XCTAssertEqual(id, 0)
            answered.fulfill()
        }
        session = nil
        XCTAssertNil(weakSession)
        LottieRenderSession.workQueue.resume()
        wait(for: [answered], timeout: 3)
    }

    func testReleasedRenderersLeaveNoInstancesInTheService() throws {
        let json = try animation("menu_bookmark")
        for frame in Int32(0) ..< 6 {
            let remote = try XCTUnwrap(pool.makeRenderer(json: json))
            XCTAssertNotNil(remoteFrame(remote, frame: frame, width: 40, height: 40, bytesPerRow: 160))
        }
        let deadline = CFAbsoluteTimeGetCurrent() + 3
        while service.instanceCount > 0, CFAbsoluteTimeGetCurrent() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertEqual(service.instanceCount, 0)
        while !pool.channels.allSatisfy({ ($0.currentBoard?.freeSlotCount ?? LottieRenderXPCInterface.boardSlots) == LottieRenderXPCInterface.boardSlots }), CFAbsoluteTimeGetCurrent() < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTAssertTrue(pool.channels.allSatisfy { ($0.currentBoard?.freeSlotCount ?? LottieRenderXPCInterface.boardSlots) == LottieRenderXPCInterface.boardSlots })
    }

    func testTheWatchdogMarksTheOverrunningWorkAsTheCulpritAndKeepsTheMark() throws {
        let board = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: LottieRenderXPCInterface.boardBytes, rowBytes: LottieRenderXPCInterface.boardBytes))
        let lock = NSLock()
        var now: UInt64 = 1_000_000_000
        var terminated = false
        let watchdog = LottieRenderWatchdog(limit: 8, clock: {
            lock.lock()
            defer { lock.unlock() }
            return now
        }, terminate: { terminated = true })
        let stuck = try XCTUnwrap(LottieRenderMarker(board: board, slot: 3))
        let quick = try XCTUnwrap(LottieRenderMarker(board: board, slot: 4))
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let left = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            watchdog.guarded(stuck) {
                entered.signal()
                release.wait()
            }
            left.signal()
        }
        entered.wait()
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotBusy)
        lock.lock()
        now += 7_000_000_000
        lock.unlock()
        watchdog.guarded(quick) {
            watchdog.check()
        }
        XCTAssertFalse(terminated)
        lock.lock()
        now += 2_000_000_000
        lock.unlock()
        watchdog.check()
        XCTAssertTrue(terminated)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotCulprit)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 4), LottieRenderXPCInterface.boardSlotIdle)
        release.signal()
        XCTAssertEqual(left.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotCulprit)
    }

    func testTheWatchdogTimerRunsOnlyWhileWorkIsBusy() {
        let watchdog = LottieRenderWatchdog(limit: 8, terminate: {})
        watchdog.start()
        XCTAssertFalse(watchdog.isArmed)
        watchdog.guarded {
            XCTAssertTrue(watchdog.isArmed)
        }
        XCTAssertTrue(watchdog.isArmed)
        let deadline = Date().addingTimeInterval(3)
        while watchdog.isArmed, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        XCTAssertFalse(watchdog.isArmed)
    }

    func testTheWatchdogIgnoresWallClockJumps() throws {
        var terminated = false
        let watchdog = LottieRenderWatchdog(limit: 0.05, terminate: { terminated = true })
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            watchdog.guarded {
                entered.signal()
                release.wait()
            }
        }
        entered.wait()
        watchdog.check()
        XCTAssertFalse(terminated)
        let uptime = LottieRenderWatchdog.uptime()
        Thread.sleep(forTimeInterval: 0.1)
        XCTAssertGreaterThan(LottieRenderWatchdog.uptime(), uptime)
        watchdog.check()
        XCTAssertTrue(terminated)
        release.signal()
    }

    func testTheCrashMarkerFlagsTheWorkOnTheCrashingThread() throws {
        let board = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: LottieRenderXPCInterface.boardBytes, rowBytes: LottieRenderXPCInterface.boardBytes))
        let watchdog = LottieRenderWatchdog(limit: 10, terminate: {})
        let marker = try XCTUnwrap(LottieRenderMarker(board: board, slot: 7))
        var inside: UInt32 = 0
        watchdog.guarded(marker) {
            LottieRenderCrashMarker.markCurrentAsCulprit()
            inside = LottieRenderXPCInterface.readBoard(board, slot: 7)
        }
        XCTAssertEqual(inside, LottieRenderXPCInterface.boardSlotCulprit)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 7), LottieRenderXPCInterface.boardSlotCulprit)
        let other = try XCTUnwrap(LottieRenderMarker(board: board, slot: 8))
        watchdog.guarded(other) {}
        LottieRenderCrashMarker.markCurrentAsCulprit()
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 8), LottieRenderXPCInterface.boardSlotIdle)
    }

    func testSurfacesAreSizedToTheFrameRows() throws {
        let small = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: 32 * 128, rowBytes: 128))
        XCTAssertLessThan(small.allocationSize, 65536)
        XCTAssertGreaterThanOrEqual(small.allocationSize, 32 * 128)
        let tall = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: 4 * 100 * 400, rowBytes: 400))
        XCTAssertGreaterThanOrEqual(tall.allocationSize, 4 * 100 * 400)
        XCTAssertLessThan(tall.allocationSize, 4 * 100 * 400 + 65536)
    }

    func testServiceRefusesToRenderOutsideTheSandbox() throws {
        service.requiresSandbox = true
        let fresh = LottieRenderPool(connections: 1, makeConnection: { [listener] in
            return NSXPCConnection(listenerEndpoint: listener!.endpoint)
        })
        fresh.isMainThread = { false }
        XCTAssertNil(fresh.makeRenderer(json: try animation("menu_bookmark")))
    }

    func testAnimationThatKeepsFailingIsBlockedWithGrowingBackoff() throws {
        let json = try animation("menu_bookmark")
        let key = LottieRemoteRenderer.key(for: Data(json.utf8))
        var now: CFAbsoluteTime = 1000
        pool.clock = { now }
        XCTAssertNotNil(pool.makeRenderer(json: json))
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned {
            pool.recordFailure(key)
        }
        XCTAssertNil(pool.makeRenderer(json: json))
        now += LottieRenderPool.poisonBase - 1
        XCTAssertTrue(pool.isPoisoned(key))
        now += 2
        XCTAssertFalse(pool.isPoisoned(key))
        XCTAssertNotNil(pool.makeRenderer(json: json))
        pool.recordFailure(key)
        now += LottieRenderPool.poisonBase * 2 - 1
        XCTAssertTrue(pool.isPoisoned(key))
        now += 2
        XCTAssertFalse(pool.isPoisoned(key))
    }

    func testACleanLoopClearsEarlierFailures() throws {
        let json = try animation("menu_apps")
        let key = LottieRemoteRenderer.key(for: Data(json.utf8))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        for _ in 0 ..< LottieRenderPool.failuresBeforePoisoned - 1 {
            pool.recordFailure(key)
        }
        XCTAssertNotNil(remoteFrame(remote, frame: 0, width: 32, height: 32, bytesPerRow: 128))
        XCTAssertEqual(pool.failureCount(key), LottieRenderPool.failuresBeforePoisoned - 1)
        for frame in remote.startFrame() + 1 ... remote.endFrame() {
            XCTAssertNotNil(remoteFrame(remote, frame: frame, width: 32, height: 32, bytesPerRow: 128))
        }
        XCTAssertEqual(pool.failureCount(key), LottieRenderPool.failuresBeforePoisoned - 1)
        XCTAssertNotNil(remoteFrame(remote, frame: remote.startFrame(), width: 32, height: 32, bytesPerRow: 128))
        XCTAssertEqual(pool.failureCount(key), 0)
        pool.recordFailure(key)
        XCTAssertNotNil(pool.makeRenderer(json: json))
    }

    func testStepTwoPlaybackMatchesInProcessRenderingFrameByFrame() throws {
        let json = try animation("menu_apps")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        for offset in [Int32(0), 1] {
            var frame = remote.startFrame() + offset
            while frame <= remote.endFrame() {
                let expected = localFrame(local, frame: frame, width: 48, height: 48, bytesPerRow: 192)
                let actual = try XCTUnwrap(remoteFrame(remote, frame: frame, width: 48, height: 48, bytesPerRow: 192))
                XCTAssertEqual(actual, expected, "offset \(offset) frame \(frame)")
                frame += 2
            }
        }
    }

    func testAHeavyAnimationDoesNotHoldBackAnotherOnTheSameConnection() throws {
        let single = LottieRenderPool(connections: 1, makeConnection: { [listener] in
            return NSXPCConnection(listenerEndpoint: listener!.endpoint)
        })
        single.isMainThread = { false }
        let heavy = try XCTUnwrap(single.makeRenderer(json: try animation("fragment_username")))
        let light = try XCTUnwrap(single.makeRenderer(json: try animation("menu_bookmark")))
        let started = DispatchSemaphore(value: 0)
        let finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            var buffer = [UInt8](repeating: 0, count: 4096 * 4096 * 4)
            for frame in Int32(0) ..< 6 {
                _ = buffer.withUnsafeMutableBufferPointer { heavy.renderFrameIfPossible(with: frame * 7, into: $0.baseAddress!, width: 4096, height: 4096, bytesPerRow: 16384) }
            }
            finished.signal()
        }
        started.wait()
        Thread.sleep(forTimeInterval: 0.05)
        var lightTimes: [CFAbsoluteTime] = []
        var buffer = [UInt8](repeating: 0, count: 32 * 128)
        for frame in Int32(0) ..< 10 {
            let t0 = CFAbsoluteTimeGetCurrent()
            XCTAssertTrue(buffer.withUnsafeMutableBufferPointer { light.renderFrameIfPossible(with: frame, into: $0.baseAddress!, width: 32, height: 32, bytesPerRow: 128) })
            lightTimes.append(CFAbsoluteTimeGetCurrent() - t0)
        }
        finished.wait()
        let worst = lightTimes.max() ?? 0
        print(String(format: "light frame beside a 4096 px render: worst %.1f ms", worst * 1000))
        XCTAssertLessThan(worst, 0.25)
    }

    func testRemoteRenderingCost() throws {
        let json = try animation("menu_bookmark")
        let local = try XCTUnwrap(TLottieBridge(json: json))
        let remote = try XCTUnwrap(pool.makeRenderer(json: json))
        let frames = 300
        var buffer = [UInt8](repeating: 0, count: 100 * 400)
        let localStart = CFAbsoluteTimeGetCurrent()
        for index in 0 ..< frames {
            buffer.withUnsafeMutableBufferPointer { local.renderFrame(with: Int32(index % 30), into: $0.baseAddress!, width: 100, height: 100, bytesPerRow: 400) }
        }
        let localTime = CFAbsoluteTimeGetCurrent() - localStart
        let remoteStart = CFAbsoluteTimeGetCurrent()
        for index in 0 ..< frames {
            _ = buffer.withUnsafeMutableBufferPointer { remote.renderFrameIfPossible(with: Int32(index % 30), into: $0.baseAddress!, width: 100, height: 100, bytesPerRow: 400) }
        }
        let remoteTime = CFAbsoluteTimeGetCurrent() - remoteStart
        print(String(format: "lottie 100x100: in-process %.1f µs/frame, loopback XPC %.1f µs/frame", localTime / Double(frames) * 1e6, remoteTime / Double(frames) * 1e6))
    }
}
