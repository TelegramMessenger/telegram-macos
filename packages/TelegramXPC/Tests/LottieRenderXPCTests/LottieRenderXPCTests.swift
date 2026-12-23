import AppKit
import BoundedMemory
import IOSurface
import IsolatedBulk
@testable import LottieRenderCore
@testable import LottieRenderHelper
@testable import LottieRenderServer
@testable import LottieRenderXPC
import PlatformServices
import TLottie
import XCTest

private extension TLottieBridge {
    func setColor(_ color: NSColor, forKeyPath keyPath: String) {
        guard let color = color.usingColorSpace(.deviceRGB) else { return }
        setColor(red: Double(color.redComponent), green: Double(color.greenComponent), blue: Double(color.blueComponent), forKeyPath: keyPath)
    }
}

private extension LottieRemoteRenderer {
    func setColor(_ color: NSColor, forKeyPath keyPath: String) {
        guard let rgb = color.usingColorSpace(.deviceRGB) else { return XCTFail() }
        setColor(keyPath: keyPath, red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent))
    }
}

final class LottieRenderXPCTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers()
    private let lock = NSLock()
    private var cores: [LottieHelperCore] = []
    private var isCrashing = false
    private lazy var pool: LottieRenderPool = {
        let name = IsolatedHelper.lottieRender.name
        helpers.handle(name) { [unowned self] request, answer in
            let core = lock.withLock { () -> LottieHelperCore? in
                guard !isCrashing else { return nil }
                while cores.count < helpers.launchCount(of: name) { cores.append(.tlottie()) }
                return cores[cores.count - 1]
            }
            guard let core else { return answer(.crash) }
            DispatchQueue.global(qos: .userInitiated).async {
                switch core.answer(request) {
                case let .success(payload): answer(.reply(payload))
                case let .failure(code): answer(.failure(code))
                }
            }
        }
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers, frameSurface: XPCFrameSurface.self)
        let pool = LottieRenderPool(client: LottieIsolatedClient { service })
        pool.isMainThread = { false }
        return pool
    }()

    private func localFrame(_ bridge: TLottieBridge, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) throws -> Data {
        try XCTUnwrap(bridge.frameData(index: frame, width: w, height: h, bytesPerRow: bpr))
    }

    private func remoteFrame(_ renderer: LottieRemoteRenderer, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) -> Data? {
        var pixels = [UInt8](repeating: 0, count: max(0, Int(h) * Int(bpr)))
        return renderer.renderFrameIfPossible(with: frame, pixels: &pixels, width: w, height: h, bytesPerRow: bpr) ? Data(pixels) : nil
    }

    private func makeRenderer(_ json: String) -> LottieRemoteRenderer? { pool.makeRenderer(data: Data(json.utf8)) }

    func testSurfaceBoundsAndFrameCopyValidation() throws {
        let bridge = try XCTUnwrap(TLottieBridge(json: try LottieTestAssets.animation("fragment_username")))
        let w: Int32 = 30, h: Int32 = 20, bpr: Int32 = 136, frameBytes = Int(h) * Int(bpr)
        let shared = try XCTUnwrap(XPCFrameSurface(byteCount: frameBytes * 2, rowBytes: Int(bpr)))
        let surface = try XCTUnwrap(shared.attachment as? IOSurface)
        let size = surface.allocationSize
        func write(_ offset: Int, _ width: Int32, _ height: Int32, _ row: Int32) -> Bool {
            XPCFrameSurface.writeFrames(to: surface, byteCount: frameBytes * 2, maximumBytes: size, width: width, height: height, bytesPerRow: row,
                                        render: bridge.renderFrameIfPossible) { $0(3, offset) }
        }
        XCTAssertTrue(XPCFrameSurface.withWritableAttachment(surface, minimumBytes: size, maximumBytes: size) { _ in
            SurfaceBytes.write(Data(repeating: 0x7f, count: size), to: surface, at: 0)
        })
        XCTAssertFalse(XPCFrameSurface.writeFrames(to: surface, byteCount: frameBytes, maximumBytes: size, width: w, height: h, bytesPerRow: bpr,
                                                  render: { _, _, _, _, _ in false }) { $0(0, 0) })
        XCTAssertTrue(write(frameBytes, w, h, bpr))
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: frameBytes, count: frameBytes), try localFrame(bridge, frame: 3, w, h, bpr))
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: frameBytes), Data(repeating: 0x7f, count: frameBytes))
        for (o, rw, rh, rbpr): (Int, Int32, Int32, Int32) in [
            (-4, w, h, bpr), (1, w, h, bpr), (frameBytes + 4, w, h, bpr), (0, w, h, bpr + 1),
            (size - frameBytes + 1, w, h, bpr), (size, w, h, bpr), (Int.max, w, h, bpr),
            (0, 0, h, bpr), (0, w, 0, bpr), (0, w, h, 0), (0, w, h, w * 4 - 1), (0, w, Int32.max, bpr), (0, Int32.max, h, Int32.max),
        ] { XCTAssertFalse(write(o, rw, rh, rbpr)) }
        XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: frameBytes), Data(repeating: 0x7f, count: frameBytes))

        let target = try XCTUnwrap(XPCFrameSurface(byteCount: 16 * 64, rowBytes: 64))
        let small = try XCTUnwrap(target.attachment as? IOSurface), smallSize = target.allocationSize
        var pixels = [UInt8](repeating: 0, count: smallSize * 2)
        for (offset, count) in [(-1, 1), (0, 0), (0, -1), (smallSize, 1), (smallSize - 3, 4), (0, smallSize + 1), (Int.max, Int.max)] {
            XCTAssertFalse(target.copy(offset: offset, count: count, into: &pixels))
        }
        XCTAssertTrue(target.copy(offset: smallSize - 4, count: 4, into: &pixels))
        var short = [UInt8](repeating: 0, count: 3)
        XCTAssertFalse(target.copy(offset: 0, count: 4, into: &short))

        let batch = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 2, step: 1, width: w, height: h, bytesPerRow: bpr))
        XCTAssertTrue(bridge.draw(batch, onto: surface))
        for index: Int32 in 0 ... 1 {
            var frame = [UInt8](repeating: 0, count: frameBytes)
            XCTAssertTrue(shared.copy(offset: Int(index) * frameBytes, count: frameBytes, into: &frame))
            XCTAssertEqual(Data(frame), try localFrame(bridge, frame: index, w, h, bpr))
        }
        let tooLarge = try XCTUnwrap(LottieFrameBatch(frame: 0, count: 1, step: 1, width: 100, height: 100, bytesPerRow: 400))
        XCTAssertGreaterThan(tooLarge.byteCount, smallSize)
        XCTAssertFalse(bridge.draw(tooLarge, onto: small))
        XCTAssertFalse(bridge.draw(batch, onto: NSObject()))
        let square = try XCTUnwrap(XPCFrameSurface(byteCount: 32 * 128, rowBytes: 128)), tall = try XCTUnwrap(XPCFrameSurface(byteCount: 4 * 100 * 400, rowBytes: 400))
        XCTAssertTrue((32 * 128 ..< 65536).contains(square.allocationSize) && (4 * 100 * 400 ..< 4 * 100 * 400 + 65536).contains(tall.allocationSize))
    }

    func testCompressedInputLimitsAndInvalidInputs() throws {
        let compressed = try Data(contentsOf: LottieTestAssets.root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        let plain = try LottieTestAssets.animation("menu_bookmark")
        for (input, limit) in [(compressed, plain.utf8.count - 1), (compressed + compressed, 1 << 20), (compressed.dropLast(), 1 << 20)] {
            XCTAssertNil(pool.makeRenderer(data: input, options: LottieRenderOptions(maximumOutputSize: limit)))
        }
        let remote = try XCTUnwrap(pool.makeRenderer(data: compressed)), local = try XCTUnwrap(TLottieBridge(json: plain))
        XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.startFrame(), local.endFrame(), local.fps()])
        for bad in ["{", "not lottie", ""] { XCTAssertNil(makeRenderer(bad)) }
        for (w, h, bpr) in [(Int32(0), Int32(10), Int32(40)), (10, 10, 36), (20000, 10, 80000), (10, 10, 42)] {
            XCTAssertNil(remoteFrame(remote, frame: 0, w, h, bpr))
        }
        var short = [UInt8](repeating: 0, count: 399)
        XCTAssertFalse(remote.renderFrameIfPossible(with: 0, pixels: &short, width: 10, height: 10, bytesPerRow: 40))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.lottieRender.name), 1)
    }

    func testRemoteRenderingMatchesInProcessAcrossSizesPlaybackStepAndRecolor() throws {
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let json = try LottieTestAssets.animation(name)
            let local = try XCTUnwrap(TLottieBridge(json: json)), remote = try XCTUnwrap(makeRenderer(json))
            XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.startFrame(), local.endFrame(), local.fps()])
            var isDrawn = false
            for (w, h, bpr) in [(Int32(60), Int32(60), Int32(240)), (100, 100, 448), (180, 120, 720)] {
                for f in [remote.startFrame(), (remote.startFrame() + remote.endFrame()) / 2, remote.endFrame() - 1] {
                    let expected = try localFrame(local, frame: f, w, h, bpr)
                    XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: f, w, h, bpr)), expected, "\(name) f=\(f)")
                    isDrawn = isDrawn || expected.contains { $0 != 0 }
                }
            }
            XCTAssertTrue(isDrawn, name)
        }
        let json = try LottieTestAssets.animation("fragment_username")
        let local = try XCTUnwrap(TLottieBridge(json: json)), remote = try XCTUnwrap(makeRenderer(json))
        let color = NSColor(srgbRed: 0.3, green: 0.8, blue: 0.4, alpha: 1)
        for loop in 0 ..< 2 {
            for f in stride(from: remote.startFrame(), through: remote.endFrame(), by: loop + 1) {
                if loop == 1, f == (remote.startFrame() + remote.endFrame()) / 2 {
                    local.setColor(color, forKeyPath: "**")
                    remote.setColor(color, forKeyPath: "**")
                }
                XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: f, 72, 72, 320)), try localFrame(local, frame: f, 72, 72, 320))
            }
        }
        let bookmark = try LottieTestAssets.animation("menu_bookmark"), red = NSColor(srgbRed: 0.9, green: 0.2, blue: 0.1, alpha: 1)
        let recoloredLocal = try XCTUnwrap(TLottieBridge(json: bookmark)), plain = try XCTUnwrap(makeRenderer(bookmark)), recolored = try XCTUnwrap(makeRenderer(bookmark))
        recoloredLocal.setColor(red, forKeyPath: "**")
        recolored.setColor(red, forKeyPath: "**")
        let actual = try XCTUnwrap(remoteFrame(recolored, frame: 10, 90, 90, 360))
        XCTAssertEqual(actual, try localFrame(recoloredLocal, frame: 10, 90, 90, 360))
        XCTAssertNotEqual(actual, try XCTUnwrap(remoteFrame(plain, frame: 10, 90, 90, 360)))
        XCTAssertEqual(try XCTUnwrap(remoteFrame(plain, frame: 12, 1440, 5920, 5760)), try localFrame(try XCTUnwrap(TLottieBridge(json: bookmark)), frame: 12, 1440, 5920, 5760))
    }

    func testReleasedRenderersCloseTheirInstances() throws {
        let json = try LottieTestAssets.animation("menu_bookmark")
        for f in Int32(0) ..< 6 { XCTAssertNotNil(remoteFrame(try XCTUnwrap(makeRenderer(json)), frame: f, 40, 40, 160)) }
        let deadline = ProcessInfo.processInfo.systemUptime + 3
        while cores[0].instanceCount > 0, ProcessInfo.processInfo.systemUptime < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(cores.map(\.instanceCount), [0])
    }

    func testALostHelperIsReplacedWithTheSameColorsAndPixels() throws {
        let json = try LottieTestAssets.animation("menu_apps")
        let local = try XCTUnwrap(TLottieBridge(json: json)), remote = try XCTUnwrap(makeRenderer(json))
        let color = NSColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        local.setColor(color, forKeyPath: "**")
        remote.setColor(color, forKeyPath: "**")
        let expected = try localFrame(local, frame: 5, 64, 64, 256)
        XCTAssertEqual(remoteFrame(remote, frame: 5, 64, 64, 256), expected)
        lock.withLock { isCrashing = true }
        XCTAssertNil(remoteFrame(remote, frame: 9, 64, 64, 256))
        lock.withLock { isCrashing = false }
        XCTAssertEqual(remoteFrame(remote, frame: 5, 64, 64, 256), expected)
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.lottieRender.name), 2)
        XCTAssertEqual(remote.surfaceAttachCount, 2)
    }

    func testTheSurfaceIsSentOnceAndOnlyANewColorDropsTheBatch() throws {
        let renderer = try XCTUnwrap(makeRenderer(try LottieTestAssets.animation("menu_bookmark")))
        let blue = NSColor(srgbRed: 0.1, green: 0.4, blue: 0.9, alpha: 1), green = NSColor(srgbRed: 0.2, green: 0.8, blue: 0.3, alpha: 1)
        for f in Int32(0) ..< 8 { XCTAssertNotNil(remoteFrame(renderer, frame: f, 64, 64, 256)) }
        XCTAssertEqual(renderer.surfaceAttachCount, 1)
        renderer.setColor(blue, forKeyPath: "**")
        let version = renderer.colorsVersion
        XCTAssertFalse(renderer.hasCachedBatch)
        for f in Int32(0) ..< 2 { XCTAssertNotNil(remoteFrame(renderer, frame: f, 48, 48, 192)) }
        renderer.setColor(blue, forKeyPath: "**")
        XCTAssertEqual(renderer.colorsVersion, version)
        XCTAssertTrue(renderer.hasCachedBatch)
        renderer.setColor(green, forKeyPath: "layer.fill")
        renderer.setColor(blue, forKeyPath: "**")
        XCTAssertEqual(renderer.colorsVersion, version + 2)
        XCTAssertEqual(renderer.surfaceAttachCount, 1)
    }

    func testALargeAnimationDoesNotHoldUpASmallOne() throws {
        let heavy = try XCTUnwrap(makeRenderer(try LottieTestAssets.animation("fragment_username")))
        let light = try XCTUnwrap(makeRenderer(try LottieTestAssets.animation("menu_bookmark")))
        let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            for f in Int32(0) ..< 6 { XCTAssertNotNil(self.remoteFrame(heavy, frame: f * 7, 4096, 4096, 16384)) }
            finished.signal()
        }
        started.wait()
        Thread.sleep(forTimeInterval: 0.05)
        var worst: TimeInterval = 0
        for f in Int32(0) ..< 10 {
            let start = ProcessInfo.processInfo.systemUptime
            XCTAssertNotNil(remoteFrame(light, frame: f, 32, 32, 128))
            worst = max(worst, ProcessInfo.processInfo.systemUptime - start)
        }
        finished.wait()
        XCTAssertLessThan(worst, 0.25)
    }
}
