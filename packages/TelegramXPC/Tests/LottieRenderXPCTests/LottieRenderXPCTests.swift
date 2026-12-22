import XCTest
import AppKit
import TLottie
import IOSurface
import BoundedMemory
@testable import LottieRenderXPC
@testable import LottieRenderServer

final class LottieRenderXPCTests: XCTestCase {
    private var listener: NSXPCListener!
    private var service: LottieRenderService!
    private var pool: LottieRenderPool!

    override func setUp() {
        super.setUp()
        service = LottieRenderService(); service.requiresSandbox = false
        listener = NSXPCListener.anonymous(); listener.delegate = service; listener.resume()
        let endpoint = listener.endpoint
        pool = LottieRenderPool(connections: 2) { NSXPCConnection(listenerEndpoint: endpoint) }
        pool.isMainThread = { false }
    }

    override func tearDown() {
        pool = nil; listener.invalidate(); listener = nil; service = nil
        super.tearDown()
    }

    private func localFrame(_ bridge: TLottieBridge, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) -> Data {
        var data = [UInt8](repeating: 0, count: Int(h) * Int(bpr))
        bridge.renderFrame(with: frame, into: &data, width: w, height: h, bytesPerRow: bpr)
        return Data(data)
    }

    private func remoteFrame(_ renderer: LottieRemoteRenderer, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) -> Data? {
        var data = [UInt8](repeating: 0, count: Int(h) * Int(bpr))
        return renderer.renderFrameIfPossible(with: frame, into: &data, width: w, height: h, bytesPerRow: bpr) ? Data(data) : nil
    }

    func testSurfaceBoundsAndFrameCopyValidation() throws {
        let bridge = try XCTUnwrap(TLottieBridge(json: try LottieTestAssets.animation("fragment_username")))
        let w: Int32 = 30, h: Int32 = 20, bpr: Int32 = 136, frameBytes = Int(h) * Int(bpr)
        let surface = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: frameBytes * 2, rowBytes: Int(bpr)))
        let size = surface.allocationSize
        XCTAssertEqual(surface.lock(options: [], seed: nil), kIOReturnSuccess); defer { surface.unlock(options: [], seed: nil) }
        SurfaceBytes.write(Data(repeating: 0x7f, count: size), to: surface, at: 0)
        XCTAssertTrue(bridge.renderFrame(index: 3, surface: surface as IOSurfaceRef, offset: frameBytes, width: w, height: h, bytesPerRow: bpr))
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: frameBytes, count: frameBytes), localFrame(bridge, frame: 3, w, h, bpr))
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: frameBytes), Data(repeating: 0x7f, count: frameBytes))
        for (o, rw, rh, rbpr): (Int, Int32, Int32, Int32) in [
            (size - frameBytes + 1, w, h, bpr), (size, w, h, bpr), (Int.max, w, h, bpr),
            (0, 0, h, bpr), (0, w, 0, bpr), (0, w, h, 0), (0, w, h, w * 4 - 1), (0, w, Int32.max, bpr), (0, Int32.max, h, Int32.max),
        ] { XCTAssertFalse(bridge.renderFrame(index: 0, surface: surface as IOSurfaceRef, offset: o, width: rw, height: rh, bytesPerRow: rbpr)) }
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: frameBytes), Data(repeating: 0x7f, count: frameBytes))

        let cs = try XCTUnwrap(IOSurface(properties: [.width: 16, .height: 16, .bytesPerElement: 4, .bytesPerRow: 64])), csize = cs.allocationSize
        for (o, c) in [(-1, 1), (0, 0), (0, -1), (csize, 1), (csize - 3, 4), (0, csize + 1), (Int.max, Int.max)] {
            XCTAssertFalse(LottieRemoteRenderer.copy(from: cs, offset: o, count: c) { _ in XCTFail() })
        }
        XCTAssertTrue(LottieRemoteRenderer.copy(from: cs, offset: csize - 4, count: 4) { XCTAssertEqual($0.length, 4) })
        let small = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: 32 * 128, rowBytes: 128))
        let tall = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: 4 * 100 * 400, rowBytes: 400))
        XCTAssertTrue((32 * 128 ..< 65536).contains(small.allocationSize) && (4 * 100 * 400 ..< 4 * 100 * 400 + 65536).contains(tall.allocationSize))
    }

    func testCompressedInputGzipBombLimitsInvalidInputsAndSandboxRefusal() throws {
        let compressed = try Data(contentsOf: LottieTestAssets.root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        let plain = try LottieTestAssets.animation("menu_bookmark")
        XCTAssertEqual(lottieRenderJSON(compressed, options: LottieRenderOptions()), plain)
        XCTAssertNil(lottieRenderJSON(compressed, options: LottieRenderOptions(maximumOutputSize: plain.utf8.count - 1)))
        XCTAssertNil(lottieRenderJSON(compressed + compressed, options: LottieRenderOptions()))
        XCTAssertNil(lottieRenderJSON(compressed.dropLast(), options: LottieRenderOptions()))
        let colored = Data("{\"k\":[0.9686274509803922,0.49411764705882355,0.2549019607843137,1]}".utf8)
        XCTAssertEqual(lottieRenderJSON(colored, options: LottieRenderOptions(color: [0.1, 0.2, 0.3])), "{\"k\":[0.1,0.2,0.3,1]}")
        XCTAssertEqual(lottieRenderJSON(colored, options: LottieRenderOptions(fitzModifier: 0)), "{\"k\":[0.792156862745098,0.5647058823529412,0.47843137254901963,1]}")
        let remote = try XCTUnwrap(pool.makeRenderer(data: compressed)), local = try XCTUnwrap(TLottieBridge(json: plain))
        XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.startFrame(), local.endFrame(), local.fps()])

        for bad in ["{", "not lottie", ""] { XCTAssertNil(pool.makeRenderer(json: bad)) }
        for (w, h, bpr) in [(Int32(0), Int32(10), Int32(40)), (10, 10, 36), (20000, 10, 80000), (10, 10, 42)] {
            XCTAssertNil(remoteFrame(remote, frame: 0, w, h, bpr))
        }
        XCTAssertFalse(LottieRenderXPCInterface.isValidFrame(width: 16384, height: 16384, bytesPerRow: 65536))

        service.requiresSandbox = true
        let fresh = LottieRenderPool(connections: 1) { [listener] in NSXPCConnection(listenerEndpoint: listener!.endpoint) }
        fresh.isMainThread = { false }
        XCTAssertNil(fresh.makeRenderer(json: plain))
    }

    func testRemoteRenderingMatchesInProcessAcrossSizesPlaybackStepAndRecolor() throws {
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let json = try LottieTestAssets.animation(name)
            let local = try XCTUnwrap(TLottieBridge(json: json)), remote = try XCTUnwrap(pool.makeRenderer(json: json))
            XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.startFrame(), local.endFrame(), local.fps()])
            var drawn = false
            for (w, h, bpr) in [(Int32(60), Int32(60), Int32(240)), (100, 100, 448), (180, 120, 720)] {
                for f in [remote.startFrame(), (remote.startFrame() + remote.endFrame()) / 2, remote.endFrame() - 1] {
                    let expected = localFrame(local, frame: f, w, h, bpr)
                    XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: f, w, h, bpr)), expected, "\(name) f=\(f)")
                    drawn = drawn || expected.contains { $0 != 0 }
                }
            }
            XCTAssertTrue(drawn, name)
        }
        let seqJson = try LottieTestAssets.animation("fragment_username")
        let seqLocal = try XCTUnwrap(TLottieBridge(json: seqJson)), seqRemote = try XCTUnwrap(pool.makeRenderer(json: seqJson))
        let seqColor = NSColor(srgbRed: 0.3, green: 0.8, blue: 0.4, alpha: 1)
        for loop in 0 ..< 2 {
            var f = seqRemote.startFrame()
            while f <= seqRemote.endFrame() {
                if loop == 1, f == (seqRemote.startFrame() + seqRemote.endFrame()) / 2 { seqLocal.setColor(seqColor, forKeyPath: "**"); seqRemote.setColor(seqColor, forKeyPath: "**") }
                XCTAssertEqual(try XCTUnwrap(remoteFrame(seqRemote, frame: f, 72, 72, 320)), localFrame(seqLocal, frame: f, 72, 72, 320))
                f += loop == 0 ? 1 : 2
            }
        }
        let bookJson = try LottieTestAssets.animation("menu_bookmark")
        let bookLocal = try XCTUnwrap(TLottieBridge(json: bookJson)), plain = try XCTUnwrap(pool.makeRenderer(json: bookJson)), recolored = try XCTUnwrap(pool.makeRenderer(json: bookJson))
        let red = NSColor(srgbRed: 0.9, green: 0.2, blue: 0.1, alpha: 1)
        bookLocal.setColor(red, forKeyPath: "**"); recolored.setColor(red, forKeyPath: "**")
        let actualRecolor = try XCTUnwrap(remoteFrame(recolored, frame: 10, 90, 90, 360))
        XCTAssertEqual(actualRecolor, localFrame(bookLocal, frame: 10, 90, 90, 360))
        XCTAssertNotEqual(actualRecolor, try XCTUnwrap(remoteFrame(plain, frame: 10, 90, 90, 360)))
        XCTAssertEqual(try XCTUnwrap(remoteFrame(plain, frame: 12, 1440, 5920, 5760)), localFrame(try XCTUnwrap(TLottieBridge(json: bookJson)), frame: 12, 1440, 5920, 5760))
    }

    func testBatchStaysWithinItsSessionAndLifetime() throws {
        let session = LottieRenderSession(sandboxed: true)
        let other = LottieRenderSession(sandboxed: true)
        let opened = expectation(description: "animation opened")
        var id: Int64 = 0
        let json = Data(try LottieTestAssets.animation("fragment_username").utf8)
        session.open(json, slot: LottieRenderXPCInterface.untrackedSlot) { handle, _, _, _ in
            id = handle
            opened.fulfill()
        }
        wait(for: [opened], timeout: 5)
        XCTAssertGreaterThan(id, 0)
        let surface = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: 4096 * Int(LottieRenderXPCInterface.maximumBatchFrames + 1), rowBytes: 128))
        func check(_ target: LottieRenderSession, count: Int32, expected: Int32, reason: String) {
            let done = expectation(description: reason)
            target.attach(id, surface: surface)
            target.render(id, frame: 0, count: count, step: 1, width: 32, height: 32, bytesPerRow: 128) { rendered, _ in
                XCTAssertEqual(rendered, expected, reason)
                done.fulfill()
            }
            wait(for: [done], timeout: 5)
        }
        check(other, count: 2, expected: 0, reason: "foreign session")
        check(session, count: LottieRenderXPCInterface.maximumBatchFrames + 1, expected: 0, reason: "excessive batch")
        check(session, count: 2, expected: 2, reason: "valid batch after rejection")
        let closed = expectation(description: "animation closed")
        session.close(id) { closed.fulfill() }
        wait(for: [closed], timeout: 5)
        check(session, count: 2, expected: 0, reason: "closed handle")
    }

    func testSessionLifecycleIdsCloseAllPendingTimeoutAndCleanup() throws {
        let json = Data(try LottieTestAssets.animation("fragment_username").utf8)
        let session = LottieRenderSession(sandboxed: true)
        var leaked = 0
        for _ in 0 ..< 8 {
            let opened = expectation(description: "open"); var returnedId: Int64 = -1
            session.open(json, options: Data(), slot: 0) { id, _, _, _ in returnedId = id; opened.fulfill() }
            session.closeAll(); wait(for: [opened], timeout: 5)
            if returnedId > 0 || session.instanceCount > 0 { leaked += 1 }
            session.closeAll()
        }
        XCTAssertEqual(leaked, 0); XCTAssertEqual(session.instanceCount, 0)

        let minimal = Data("{\"v\":\"5.5.2\",\"fr\":30,\"ip\":0,\"op\":10,\"w\":10,\"h\":10,\"layers\":[]}".utf8)
        var ids: [Int64] = []; let lock = NSLock(), opened8 = expectation(description: "opened8"); opened8.expectedFulfillmentCount = 8
        for _ in 0 ..< 8 {
            session.open(minimal, slot: LottieRenderXPCInterface.untrackedSlot) { id, _, _, _ in lock.lock(); ids.append(id); lock.unlock(); opened8.fulfill() }
        }
        wait(for: [opened8], timeout: 10)
        XCTAssertEqual(Set(ids).count, 8); XCTAssertTrue(ids.allSatisfy { $0 > 1000 }); XCTAssertEqual(session.instanceCount, 8)
        session.closeAll(); XCTAssertEqual(session.instanceCount, 0)

        let answered = expectation(description: "teardown")
        LottieRenderSession.workQueue.suspend()
        var ephemeral: LottieRenderSession? = LottieRenderSession(sandboxed: true); weak let weakSession = ephemeral
        ephemeral?.open(json, slot: LottieRenderXPCInterface.untrackedSlot) { id, _, _, _ in XCTAssertEqual(id, 0); answered.fulfill() }
        ephemeral = nil; XCTAssertNil(weakSession)
        LottieRenderSession.workQueue.resume(); wait(for: [answered], timeout: 3)

        let timedOut = LottieRenderPending<Int32>()
        if case .timedOut = timedOut.wait(timeout: 0.05) {} else { XCTFail() }
        timedOut.finish(3)
        let failed = LottieRenderPending<Int32>(); failed.finish(nil)
        if case .failed = failed.wait(timeout: 1) {} else { XCTFail() }
        let valued = LottieRenderPending<Int32>()
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.02) { valued.finish(2) }
        if case let .value(v) = valued.wait(timeout: 2) { XCTAssertEqual(v, 2) } else { XCTFail() }

        let bookJson = try LottieTestAssets.animation("menu_bookmark")
        for f in Int32(0) ..< 6 { XCTAssertNotNil(remoteFrame(try XCTUnwrap(pool.makeRenderer(json: bookJson)), frame: f, 40, 40, 160)) }
        let deadline = CFAbsoluteTimeGetCurrent() + 3
        while (service.instanceCount > 0 || !pool.channels.allSatisfy({ ($0.currentBoard?.freeSlotCount ?? LottieRenderXPCInterface.boardSlots) == LottieRenderXPCInterface.boardSlots })), CFAbsoluteTimeGetCurrent() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(service.instanceCount, 0)
        XCTAssertTrue(pool.channels.allSatisfy { ($0.currentBoard?.freeSlotCount ?? LottieRenderXPCInterface.boardSlots) == LottieRenderXPCInterface.boardSlots })
    }

    func testConnectionLossRecoverySurfaceReuseColorVersionAndConcurrency() throws {
        let appsJson = try LottieTestAssets.animation("menu_apps")
        let local = try XCTUnwrap(TLottieBridge(json: appsJson)), remote = try XCTUnwrap(pool.makeRenderer(json: appsJson))
        let color = NSColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        local.setColor(color, forKeyPath: "**"); remote.setColor(color, forKeyPath: "**")
        let expected = localFrame(local, frame: 5, 64, 64, 256)
        XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: 5, 64, 64, 256)), expected)
        service.invalidateAll()
        var recovered: Data?
        for _ in 0 ..< 50 where recovered == nil { recovered = remoteFrame(remote, frame: 5, 64, 64, 256); if recovered == nil { Thread.sleep(forTimeInterval: 0.02) } }
        XCTAssertEqual(try XCTUnwrap(recovered), expected)

        let bookJson = try LottieTestAssets.animation("menu_bookmark")
        let r1 = try XCTUnwrap(pool.makeRenderer(json: bookJson)); XCTAssertGreaterThan(r1.id, 0)
        r1.channel.lost(r1.channel.activeConnection, invalidated: false)
        let r2 = try XCTUnwrap(pool.makeRenderer(json: bookJson)); XCTAssertGreaterThan(r2.id, 0)
        XCTAssertNotNil(remoteFrame(r2, frame: r2.startFrame(), 64, 64, 256))
        XCTAssertNotNil(remoteFrame(r2, frame: r2.startFrame() + 1, 64, 64, 256))
        XCTAssertEqual(r2.surfaceAttachCount, 1)

        let blue = NSColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1), green = NSColor(srgbRed: 0.2, green: 0.8, blue: 0.3, alpha: 1)
        r2.setColor(blue, forKeyPath: "**"); let v1 = r2.colorsVersion
        XCTAssertNotNil(remoteFrame(r2, frame: r2.startFrame(), 48, 48, 192))
        XCTAssertNotNil(remoteFrame(r2, frame: r2.startFrame() + 1, 48, 48, 192))
        let hadBatch = r2.hasCachedBatch
        r2.setColor(blue, forKeyPath: "**"); XCTAssertEqual(r2.colorsVersion, v1); XCTAssertEqual(r2.hasCachedBatch, hadBatch)
        r2.setColor(green, forKeyPath: "layer.fill"); XCTAssertEqual(r2.colorsVersion, v1 + 1)
        r2.setColor(blue, forKeyPath: "**"); XCTAssertEqual(r2.colorsVersion, v1 + 2)
        withExtendedLifetime((remote, r1, r2)) {}

        let single = LottieRenderPool(connections: 1) { [listener] in NSXPCConnection(listenerEndpoint: listener!.endpoint) }
        single.isMainThread = { false }
        let heavy = try XCTUnwrap(single.makeRenderer(json: try LottieTestAssets.animation("fragment_username")))
        let light = try XCTUnwrap(single.makeRenderer(json: bookJson))
        let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            var buf = [UInt8](repeating: 0, count: 4096 * 4096 * 4)
            for f in Int32(0) ..< 6 { _ = heavy.renderFrameIfPossible(with: f * 7, into: &buf, width: 4096, height: 4096, bytesPerRow: 16384) }
            finished.signal()
        }
        started.wait(); Thread.sleep(forTimeInterval: 0.05)
        var worst: CFAbsoluteTime = 0, buf = [UInt8](repeating: 0, count: 32 * 128)
        for f in Int32(0) ..< 10 {
            let t0 = CFAbsoluteTimeGetCurrent()
            XCTAssertTrue(light.renderFrameIfPossible(with: f, into: &buf, width: 32, height: 32, bytesPerRow: 128))
            worst = max(worst, CFAbsoluteTimeGetCurrent() - t0)
        }
        finished.wait(); XCTAssertLessThan(worst, 0.25)
    }

    func testWatchdogCulpritArmingUptimeAndCrashMarker() throws {
        let board = try XCTUnwrap(LottieRenderXPCInterface.makeSurface(byteCount: LottieRenderXPCInterface.boardBytes, rowBytes: LottieRenderXPCInterface.boardBytes))
        let lock = NSLock(); var now: UInt64 = 1_000_000_000, terminated = false
        let wd = LottieRenderWatchdog(limit: 8, clock: { lock.lock(); defer { lock.unlock() }; return now }, terminate: { terminated = true })
        let stuck = try XCTUnwrap(LottieRenderMarker(board: board, slot: 3)), quick = try XCTUnwrap(LottieRenderMarker(board: board, slot: 4))
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0), left = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { wd.guarded(stuck) { entered.signal(); release.wait() }; left.signal() }
        entered.wait(); XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotBusy)
        lock.lock(); now += 7_000_000_000; lock.unlock(); wd.guarded(quick) { wd.check() }; XCTAssertFalse(terminated)
        lock.lock(); now += 2_000_000_000; lock.unlock(); wd.check(); XCTAssertTrue(terminated)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotCulprit)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 4), LottieRenderXPCInterface.boardSlotIdle)
        release.signal(); XCTAssertEqual(left.wait(timeout: .now() + 2), .success)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 3), LottieRenderXPCInterface.boardSlotCulprit)

        let timerWd = LottieRenderWatchdog(limit: 8, terminate: {}); timerWd.start(); XCTAssertFalse(timerWd.isArmed)
        timerWd.guarded { XCTAssertTrue(timerWd.isArmed) }
        let deadline = Date().addingTimeInterval(3); while timerWd.isArmed, Date() < deadline { Thread.sleep(forTimeInterval: 0.05) }
        XCTAssertFalse(timerWd.isArmed)

        var monoTerm = false
        let monoWd = LottieRenderWatchdog(limit: 0.05, terminate: { monoTerm = true })
        let mIn = DispatchSemaphore(value: 0), mRel = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { monoWd.guarded { mIn.signal(); mRel.wait() } }
        mIn.wait(); monoWd.check(); XCTAssertFalse(monoTerm)
        let uptime = LottieRenderWatchdog.uptime(); Thread.sleep(forTimeInterval: 0.1)
        XCTAssertGreaterThan(LottieRenderWatchdog.uptime(), uptime); monoWd.check(); XCTAssertTrue(monoTerm); mRel.signal()

        LottieRenderCrashMarker.install(); XCTAssertTrue(LottieRenderCrashMarker.installed)
        let cm = try XCTUnwrap(LottieRenderMarker(board: board, slot: 7)); var inside: UInt32 = 0
        timerWd.guarded(cm) { CrashSignalProbe.markCurrentAsCulprit(); inside = LottieRenderXPCInterface.readBoard(board, slot: 7) }
        XCTAssertEqual(inside, LottieRenderXPCInterface.boardSlotCulprit)
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 7), LottieRenderXPCInterface.boardSlotCulprit)
        let other = try XCTUnwrap(LottieRenderMarker(board: board, slot: 8))
        timerWd.guarded(other) {}; CrashSignalProbe.markCurrentAsCulprit()
        XCTAssertEqual(LottieRenderXPCInterface.readBoard(board, slot: 8), LottieRenderXPCInterface.boardSlotIdle)
    }
}

final class LottieRenderXPCLimitTests: XCTestCase {
    func testFrameValidationAtThePublishedLimits() {
        typealias Limits = LottieRenderXPCInterface
        let side = Limits.maximumSide
        let row = side * 4
        let rows = Int32(Limits.maximumFrameBytes / Int(row))
        let paddedRow = Int32(Limits.maximumRowBytes)
        let paddedRows = Int32(Limits.maximumFrameBytes / Limits.maximumRowBytes)
        XCTAssertEqual(Int(rows) * Int(row), Limits.maximumFrameBytes)
        let cases: [(name: String, width: Int32, height: Int32, bytesPerRow: Int32, valid: Bool)] = [
            ("exact byte budget", side, rows, row, true),
            ("one row over the byte budget", side, rows + 1, row, false),
            ("widest rows within the byte budget", side, paddedRows, paddedRow, true),
            ("widest rows one row over the byte budget", side, paddedRows + 1, paddedRow, false),
            ("maximum side", side, 1, row, true),
            ("width over the maximum side", side + 1, 1, (side + 1) * 4, false),
            ("height over the maximum side", 1, side + 1, 4, false),
            ("zero width", 0, 1, 4, false),
            ("zero height", 1, 0, 4, false),
            ("negative width", -1, 1, 4, false),
            ("negative height", 1, -1, 4, false),
            ("tight row", 100, 1, 400, true),
            ("short row", 100, 1, 396, false),
            ("misaligned stride", 100, 1, 402, false),
            ("widest stride", 1, 1, paddedRow, true),
            ("stride over the row limit", 1, 1, paddedRow + 4, false),
            ("negative stride", 1, 1, -4, false),
        ]
        for item in cases {
            XCTAssertEqual(Limits.isValidFrame(width: item.width, height: item.height, bytesPerRow: item.bytesPerRow), item.valid, item.name)
        }
    }

    func testTimingValidationAtThePublishedLimits() {
        typealias Limits = LottieRenderXPCInterface
        let slowest = Limits.frameRates.lowerBound
        let fastest = Limits.frameRates.upperBound
        let last = Limits.maximumFrameIndex
        let cases: [(name: String, start: Int32, end: Int32, fps: Int32, valid: Bool)] = [
            ("slowest frame rate", 0, 30, slowest, true),
            ("fastest frame rate", 0, 30, fastest, true),
            ("just below the slowest frame rate", 0, 30, slowest - 1, false),
            ("just above the fastest frame rate", 0, 30, fastest + 1, false),
            ("negative frame rate", 0, 30, -30, false),
            ("single frame", 5, 5, 30, true),
            ("last allowed end index", 0, last, 30, true),
            ("excessive end index", 0, last + 1, 30, false),
            ("start at the last allowed index", last, last, 30, true),
            ("reversed frames", 10, 9, 30, false),
            ("negative start", -1, 30, 30, false),
            ("extreme values", Int32.min, Int32.max, Int32.max, false),
        ]
        for item in cases {
            XCTAssertEqual(Limits.isValidTiming(start: item.start, end: item.end, fps: item.fps), item.valid, item.name)
        }
    }
}
