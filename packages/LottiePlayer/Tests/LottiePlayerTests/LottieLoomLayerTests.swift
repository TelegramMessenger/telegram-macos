import Foundation
import LoomCompiler
import LoomApp
import LoomNavigation
import LoomUI
import PlatformServices
import XCTest
@testable import LottiePlayer

private final class RendererLog {
    private let lock = NSLock()
    private var born = 0
    private var died = 0
    private var tints: [PlatformColor?] = []
    private var colored: [PlatformColor] = []
    let frames: Int32

    init(frames: Int32) { self.frames = frames }

    func open(_ tint: PlatformColor?) { lock.withLock { born += 1; tints.append(tint) } }
    func close() { lock.withLock { died += 1 } }
    func paint(_ color: PlatformColor) { lock.withLock { colored.append(color) } }
    var opened: Int { lock.withLock { born } }
    var closed: Int { lock.withLock { died } }
    var initialTints: [PlatformColor?] { lock.withLock { tints } }
    var painted: [PlatformColor] { lock.withLock { colored } }
}

private final class IndexedFrames: LottieRendererBridge {
    private let log: RendererLog

    init(_ log: RendererLog, tint: PlatformColor?) {
        self.log = log
        log.open(tint)
    }

    deinit { log.close() }

    var hasTerminalFailure: Bool { false }
    var terminalFailureCheck: () -> Bool { { false } }
    func startFrame() -> Int32 { 0 }
    func endFrame() -> Int32 { log.frames }
    func fps() -> Int32 { 60 }
    func setColor(_ color: PlatformColor, forKeyPath keyPath: String) { log.paint(color) }

    func renderFrameIfPossible(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32) -> Bool {
        guard width > 0, height > 0, Int(bytesPerRow) >= Int(width) * 4, pixels.count >= Int(bytesPerRow) * Int(height) else { return false }
        for y in 0 ..< Int(height) {
            for x in 0 ..< Int(width) {
                let offset = y * Int(bytesPerRow) + x * 4
                pixels[offset] = UInt8(index)
                pixels[offset + 1] = 0
                pixels[offset + 2] = 0
                pixels[offset + 3] = 255
            }
        }
        return true
    }

    func renderFrameWaiting(with index: Int32, pixels: inout [UInt8], width: Int32, height: Int32, bytesPerRow: Int32, timeout: TimeInterval) -> Bool {
        renderFrameIfPossible(with: index, pixels: &pixels, width: width, height: height, bytesPerRow: bytesPerRow)
    }
}

final class LottieLoomLayerTests: XCTestCase {
    private var window: LoomViewWindow?
    private var view: (any LoomPageView)?
    private var log = RendererLog(frames: 12)
    private let screenScale = SimpleLayer.screenScale

    override func setUp() {
        super.setUp()
        log = RendererLog(frames: 12)
        let log = log
        makeLottieRenderer = { _, tint, _ in IndexedFrames(log, tint: tint) }
    }

    override func tearDown() {
        makeLottieRenderer = nil
        SimpleLayer.screenScale = screenScale
        view?.removeFromSuperview()
        (view, window) = (nil, nil)
        super.tearDown()
    }

    private func sticker(loops: Bool = true, colors: @escaping () -> [LottieColor] = { [] }) -> LottieLoomLayer {
        LottieLoomLayer(name: "layer-test-\(UUID().uuidString)", data: Data("not parsed in the app".utf8), loops: loops, colors: colors)
    }

    private func host(_ stickers: [LottieLoomLayer], scale: CGFloat = 1) throws {
        let window = LoomViewWindow(size: CGSize(width: 200, height: 100 * CGFloat(stickers.count)))
        window.backingScaleFactor = scale
        let items = stickers.indices.map { "Media(\"sticker\($0)\").frame(width: 100, height: 100)" }.joined(separator: " ")
        let view = LoomPlatformView.openPage(
            document: try LoomCompiler.compile("VStack(alignment: .leading, spacing: 0) { \(items) }"),
            context: LoomUIContext(theme: .light, localize: { $0 }),
            frame: window.root.bounds,
            layers: { element in Int(element.style.image.dropFirst(7)).flatMap { stickers.indices.contains($0) ? stickers[$0] : nil } },
            trust: .app)
        window.root.addSubview(view)
        view.updateNow()
        (self.window, self.view) = (window, view)
    }

    private func image(of sticker: LottieLoomLayer) -> LoomPixelImage? {
        (sticker.nativeContent as? SimpleLayer)?.sublayers?.last?.contents as? LoomPixelImage
    }

    private func run(_ seconds: Double, until done: () -> Bool = { false }) {
        let end = Date().addingTimeInterval(seconds)
        while Date() < end, !done() {
            RunLoop.main.run(until: Date().addingTimeInterval(0.004))
            view?.updateNow()
        }
    }

    private func frames(of sticker: LottieLoomLayer, for seconds: Double) -> [Int] {
        var seen: [Int] = []
        var last = image(of: sticker).map(ObjectIdentifier.init)
        run(seconds) {
            if let shown = image(of: sticker), ObjectIdentifier(shown) != last {
                last = ObjectIdentifier(shown)
                seen.append(Int(shown.pixels[0]))
            }
            return false
        }
        return seen
    }

    func testFramesReachTheLayerAndTheAnimationLoops() throws {
        let sticker = sticker()
        try host([sticker])
        let seen = frames(of: sticker, for: 1.2)
        XCTAssertEqual(Set(seen), Set(0 ..< 12))
        XCTAssertGreaterThanOrEqual(zip(seen.dropFirst(), seen).filter { $0 < $1 }.count, 2)
        XCTAssertEqual(log.opened, 1)
    }

    func testAOneShotAnimationStopsOnItsLastFrame() throws {
        let sticker = sticker(loops: false)
        try host([sticker])
        let seen = frames(of: sticker, for: 1)
        XCTAssertEqual(seen.last, 11)
        XCTAssertEqual(zip(seen.dropFirst(), seen).filter { $0 < $1 }.count, 0)
        XCTAssertNotNil(image(of: sticker))
        XCTAssertEqual(frames(of: sticker, for: 0.3).count, 0)
    }

    func testTheFirstFrameComesWithinAFewTurnsOfTheRunLoop() throws {
        let sticker = sticker()
        try host([sticker])
        var turns = 0
        run(1) {
            turns += 1
            return image(of: sticker) != nil
        }
        XCTAssertNotNil(image(of: sticker))
        XCTAssertLessThan(turns, 60)
    }

    func testPausingStopsTheFramesAndResumingPlaysAgain() throws {
        let sticker = sticker()
        try host([sticker])
        XCTAssertGreaterThan(frames(of: sticker, for: 0.3).count, 3)
        view?.playsHostedLayers = false
        run(0.1)
        XCTAssertEqual(frames(of: sticker, for: 0.3).count, 0)
        XCTAssertNotNil(image(of: sticker))
        view?.playsHostedLayers = true
        XCTAssertGreaterThan(frames(of: sticker, for: 0.3).count, 3)
    }

    func testLeavingTheWindowPausesAndComingBackPlays() throws {
        let sticker = sticker()
        try host([sticker])
        XCTAssertGreaterThan(frames(of: sticker, for: 0.3).count, 3)
        let view = try XCTUnwrap(self.view)
        view.removeFromSuperview()
        run(0.1)
        XCTAssertEqual(frames(of: sticker, for: 0.3).count, 0)
        try XCTUnwrap(window).root.addSubview(view)
        XCTAssertGreaterThan(frames(of: sticker, for: 0.3).count, 3)
    }

    func testTheFrameHasTheSizeOfItsPlaceTimesTheScaleRoundedUp() throws {
        for (scale, side) in [(0.7, 100), (0.85, 100), (1, 100), (1.25, 200), (2, 200)] as [(CGFloat, Int)] {
            view?.removeFromSuperview()
            SimpleLayer.screenScale = scale
            let sticker = sticker()
            try host([sticker], scale: scale)
            run(2) { self.image(of: sticker) != nil }
            XCTAssertEqual(image(of: sticker).map { [$0.width, $0.height] }, [side, side], "\(scale)")
        }
    }

    func testAFinishedAnimationIsDrawnAgainForANewScaleOfTheWindowWithoutPlayingAgain() throws {
        let window = LoomViewWindow(size: CGSize(width: 100, height: 100)), player = LottiePlayerView(frame: CGRect(x: 0, y: 0, width: 100, height: 100))
        window.root.addSubview(player)
        self.window = window
        player.set(LottieAnimation(compressed: Data([1]), key: .init(key: .bundle(UUID().uuidString), size: CGSize(width: 100, height: 100), backingScale: 1), cachePurpose: .none, playPolicy: .toEnd(from: 0)))
        run(5) { player.currentState == .finished }
        var seen: [[Int]] = []
        window.backingScaleFactor = 2
        run(0.5) {
            if let image = player.player.frameLayer?.contents as? LoomPixelImage, seen.last?[0] != image.width || seen.last?[1] != Int(image.pixels[0]) { seen.append([image.width, Int(image.pixels[0])]) }
            return false
        }
        XCTAssertEqual(seen, [[200, 11]])
    }

    func testTheTintReachesTheRendererAndChangingItStartsOver() throws {
        var color = PlatformColor(red: 1, green: 0, blue: 0)
        let sticker = sticker(colors: { [LottieColor(keyPath: "", color: color)] })
        try host([sticker])
        run(5) { self.log.painted.first != nil }
        XCTAssertEqual(log.initialTints.first, PlatformColor(red: 1, green: 0, blue: 0))
        XCTAssertEqual(log.painted.first, PlatformColor(red: 1, green: 0, blue: 0))
        color = PlatformColor(red: 0, green: 0, blue: 1)
        view?.update(context: LoomUIContext(theme: .dark, localize: { $0 }))
        run(5) { self.log.opened >= 2 }
        XCTAssertEqual(log.initialTints.last, PlatformColor(red: 0, green: 0, blue: 1))
    }

    func testSeveralCopiesOfOneStickerPlayTogether() throws {
        let name = "layer-test-copies-\(UUID().uuidString)"
        let data = Data("not parsed in the app".utf8)
        let copies = (0 ..< 3).map { _ in LottieLoomLayer(name: name, data: data, loops: true, colors: { [] }) }
        try host(copies)
        var counts = [0, 0, 0]
        var last: [ObjectIdentifier?] = [nil, nil, nil]
        run(0.6) {
            for (slot, copy) in copies.enumerated() {
                if let shown = image(of: copy), ObjectIdentifier(shown) != last[slot] {
                    last[slot] = ObjectIdentifier(shown)
                    counts[slot] += 1
                }
            }
            return false
        }
        XCTAssertTrue(counts.allSatisfy { $0 > 10 }, "\(counts)")
    }

    func testRemovingTheViewWhilePlayingReleasesTheRenderer() throws {
        var sticker: LottieLoomLayer? = sticker()
        try host([try XCTUnwrap(sticker)])
        run(0.3) { self.log.opened >= 1 }
        XCTAssertEqual(log.opened, 1)
        view?.removeFromSuperview()
        view = nil
        window = nil
        sticker = nil
        run(1) { self.log.closed == self.log.opened }
        XCTAssertEqual(log.closed, log.opened)
    }
}
