import AppKit
@testable import LottieRenderCore
@testable import LottieRenderXPC
import PlatformServices
import XCTest

private extension LocalLottie {
    func setColor(_ color: NSColor, forKeyPath keyPath: String) {
        guard let color = color.usingColorSpace(.deviceRGB),
              let value = LottieColorValue(keyPath: keyPath, red: Double(color.redComponent), green: Double(color.greenComponent), blue: Double(color.blueComponent)) else { return }
        setColor(value)
    }
}

private func keyPathColor(_ color: NSColor, _ keyPath: String = "**") -> [FrameSourceKeyPathColor] {
    guard let rgb = color.usingColorSpace(.deviceRGB) else { return [] }
    return [FrameSourceKeyPathColor(keyPath: keyPath, color: FrameSourceColor(red: Double(rgb.redComponent), green: Double(rgb.greenComponent), blue: Double(rgb.blueComponent)))]
}

final class LottieRenderXPCTests: XCTestCase {
    private let helpers = HeadlessIsolatedHelpers()
    private let lock = NSLock()
    private var cores: [CountingLottieHelper] = []
    private var isCrashing = false
    private lazy var pool: LottieRenderPool = {
        let name = IsolatedHelper.lottieRender.name
        helpers.handle(name) { [unowned self] request, answer in
            let core = lock.withLock { () -> CountingLottieHelper? in
                guard !isCrashing else { return nil }
                while cores.count < helpers.launchCount(of: name) { cores.append(CountingLottieHelper()) }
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
        let service = IsolatedTransport(helper: .lottieRender, backend: helpers)
        return LottieRenderPool(client: LottieIsolatedClient { service })
    }()

    private func localFrame(_ local: LocalLottie, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) throws -> Data {
        try XCTUnwrap(local.renderedFrame(frame, width: w, height: h, bytesPerRow: bpr))
    }

    private func remoteFrame(_ renderer: LottieFrameSourceSession, frame: Int32, _ w: Int32, _ h: Int32, _ bpr: Int32) -> Data? {
        var pixels = [UInt8](repeating: 0, count: max(0, Int(h) * Int(bpr)))
        return renderer.render(frame: frame, pixels: &pixels, width: w, height: h, bytesPerRow: bpr, timeout: 10) ? Data(pixels) : nil
    }

    private func makeRenderer(_ data: Data, maximumOutputSize: Int = 8 * 1024 * 1024, colors: [FrameSourceKeyPathColor] = []) -> LottieFrameSourceSession? {
        LottieFrameSourceSession(
            source: pool.frameSource,
            descriptor: FrameSourceDescriptor(contentId: "xpc/" + UUID().uuidString, keyPathColors: colors),
            data: data,
            maximumOutputSize: maximumOutputSize,
            allowMainThread: true
        )
    }

    private func makeRenderer(_ json: String, colors: [FrameSourceKeyPathColor] = []) -> LottieFrameSourceSession? { makeRenderer(Data(json.utf8), colors: colors) }

    func testCompressedInputLimitsAndInvalidInputs() throws {
        let compressed = try Data(contentsOf: LottieTestAssets.root.appendingPathComponent("Resources/tgs/menu_bookmark.tgs"))
        let plain = try LottieTestAssets.animation("menu_bookmark")
        for (input, limit) in [(compressed, plain.utf8.count - 1), (compressed + compressed, 1 << 20), (compressed.dropLast(), 1 << 20)] {
            XCTAssertNil(makeRenderer(Data(input), maximumOutputSize: limit))
        }
        let remote = try XCTUnwrap(makeRenderer(compressed)), local = try XCTUnwrap(LocalLottie(json: plain))
        XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.lottieTiming.start, local.lottieTiming.end, local.lottieTiming.fps])
        for bad in ["{", "not lottie", ""] { XCTAssertNil(makeRenderer(bad)) }
        for (w, h, bpr) in [(Int32(0), Int32(10), Int32(40)), (10, 10, 36), (20000, 10, 80000), (10, 10, 42)] {
            XCTAssertNil(remoteFrame(remote, frame: 0, w, h, bpr))
        }
        var short = [UInt8](repeating: 0, count: 399)
        XCTAssertFalse(remote.render(frame: 0, pixels: &short, width: 10, height: 10, bytesPerRow: 40))
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.lottieRender.name), 1)
    }

    func testRemoteRenderingMatchesInProcessAcrossSizesPlaybackStepAndRecolor() throws {
        for name in ["menu_bookmark", "menu_apps", "fragment_username"] {
            let json = try LottieTestAssets.animation(name)
            let local = try XCTUnwrap(LocalLottie(json: json)), remote = try XCTUnwrap(makeRenderer(json))
            XCTAssertEqual([remote.startFrame(), remote.endFrame(), remote.fps()], [local.lottieTiming.start, local.lottieTiming.end, local.lottieTiming.fps])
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
        let local = try XCTUnwrap(LocalLottie(json: json))
        var remote = try XCTUnwrap(makeRenderer(json))
        let color = NSColor(srgbRed: 0.3, green: 0.8, blue: 0.4, alpha: 1)
        for loop in 0 ..< 2 {
            for f in stride(from: remote.startFrame(), through: remote.endFrame(), by: loop + 1) {
                if loop == 1, f == (remote.startFrame() + remote.endFrame()) / 2 {
                    local.setColor(color, forKeyPath: "**")
                    remote = try XCTUnwrap(makeRenderer(json, colors: keyPathColor(color)))
                }
                XCTAssertEqual(try XCTUnwrap(remoteFrame(remote, frame: f, 72, 72, 320)), try localFrame(local, frame: f, 72, 72, 320))
            }
        }
        let bookmark = try LottieTestAssets.animation("menu_bookmark"), red = NSColor(srgbRed: 0.9, green: 0.2, blue: 0.1, alpha: 1)
        let recoloredLocal = try XCTUnwrap(LocalLottie(json: bookmark)), plain = try XCTUnwrap(makeRenderer(bookmark)), recolored = try XCTUnwrap(makeRenderer(bookmark, colors: keyPathColor(red)))
        recoloredLocal.setColor(red, forKeyPath: "**")
        let actual = try XCTUnwrap(remoteFrame(recolored, frame: 10, 90, 90, 360))
        XCTAssertEqual(actual, try localFrame(recoloredLocal, frame: 10, 90, 90, 360))
        XCTAssertNotEqual(actual, try XCTUnwrap(remoteFrame(plain, frame: 10, 90, 90, 360)))
        XCTAssertEqual(
            try XCTUnwrap(remoteFrame(plain, frame: 12, 1440, 5920, 5760)),
            try localFrame(try XCTUnwrap(LocalLottie(json: bookmark)), frame: 12, 1440, 5920, 5760)
        )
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
        let color = NSColor(srgbRed: 0.1, green: 0.5, blue: 0.9, alpha: 1)
        let local = try XCTUnwrap(LocalLottie(json: json)), remote = try XCTUnwrap(makeRenderer(json, colors: keyPathColor(color)))
        local.setColor(color, forKeyPath: "**")
        let expected = try localFrame(local, frame: 5, 64, 64, 256)
        XCTAssertEqual(remoteFrame(remote, frame: 5, 64, 64, 256), expected)
        lock.withLock { isCrashing = true }
        XCTAssertNil(remoteFrame(remote, frame: 9, 64, 64, 256))
        lock.withLock { isCrashing = false }
        XCTAssertEqual(remoteFrame(remote, frame: 5, 64, 64, 256), expected)
        XCTAssertEqual(helpers.launchCount(of: IsolatedHelper.lottieRender.name), 2)
    }

    func testALargeAnimationDoesNotHoldUpASmallOne() throws {
        let heavy = try XCTUnwrap(makeRenderer(try LottieTestAssets.animation("fragment_username")))
        let light = try XCTUnwrap(makeRenderer(try LottieTestAssets.animation("menu_bookmark")))
        let started = DispatchSemaphore(value: 0), finished = DispatchSemaphore(value: 0)
        DispatchQueue.global(qos: .userInitiated).async {
            started.signal()
            for f in Int32(0) ..< 6 { XCTAssertNotNil(self.remoteFrame(heavy, frame: f * 7, 4095, 4095, 16380)) }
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
