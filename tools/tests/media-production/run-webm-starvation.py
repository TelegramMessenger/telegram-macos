import os
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[3]
source = (root / 'packages/LottiePlayer/Sources/LottiePlayer/LottiePlayer.swift').read_text()
webm = source[source.index('private final class WebmRenderer'):source.index('private final class LottieRenderer')]
container = source[source.index('public protocol RenderContainer'):source.index('private final class WebPRenderer')]
if 'public enum RenderFrameResult' in source:
    container = source[source.index('public enum RenderFrameResult'):source.index('private final class WebPRenderer')]
state = source[source.index('private final class RendererState'):source.index('public final class LottieSoundEffect')]
a = source.index('                terminalFailure = input.container?.hasTerminalFailure')
b = source.index('                if !proceed {', a)
step = source[a:b]
retry = source[source.index('            var retryDelay: Double?'):source.index('            runOnQueue.async {\n                askedRender = false', source.index('            var retryDelay: Double?'))]
retryFunction = source[source.index('func lottieRetryDelay'):source.index('func lottieRetryDelay')+source[source.index('func lottieRetryDelay'):].index('\n}')+2]
def block_at(marker):
    start = source.index(marker, source.index('            var retryDelay: Double?'))
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end]
def owner_method(marker):
    start = source.index(marker)
    end = source.index('{', start) + 1
    depth = 1
    while depth:
        depth += (source[end] == '{') - (source[end] == '}')
        end += 1
    return source[start:end].replace('private func', 'func')
owner_methods = owner_method('    private func releaseDisplay()') + '\n' + owner_method('    private func failPlayback(')
scheduler = block_at('if let retryDelay = retryDelay')
initial = block_at('if firstTimeRendered')
with tempfile.TemporaryDirectory(prefix='media-webm-starvation-') as directory:
    directory = Path(directory)
    (directory / 'Tests').mkdir()
    signal = root / 'submodules/telegram-ios/submodules/SSignalKit'
    (directory / 'Package.swift').write_text(f'// swift-tools-version:5.9\nimport PackageDescription\nlet package = Package(name: "WebmStarvation", platforms: [.macOS(.v10_13)], dependencies: [.package(path: "{signal}")], targets: [.testTarget(name: "Tests", dependencies: [.product(name: "SwiftSignalKit", package: "SSignalKit")], path: "Tests")])\n')
    (directory / 'Tests/Tests.swift').write_text('''import XCTest
import AppKit
import SwiftSignalKit
public protocol RenderedFrame {
    var frame: Int32 { get }
    var data: Data? { get }
    func releaseData()
}
final class RenderedWebmFrame: RenderedFrame {
    let frame: Int32
    let data: Data?
    let fromCache: Bool
    init(key: Int, frame: Int32, fps: Int, size: CGSize, data: Data, backingScale: Int, fromCache: Bool = false) {
        self.frame = frame; self.data = data; self.fromCache = fromCache
    }
    func releaseData() {}
}
typealias RenderedLottieFrame = RenderedWebmFrame
struct LottieAnimation { let size = CGSize(width: 2, height: 2); let backingScale = 1; let key = 1 }
final class LottieFileSupplyment {
    var endFrame: Int32 = 8
    let fps: Int32 = 30
    var isFinished = false
    var stored: [Int: Data] = [:]
    var markedFinished = 0
    func readFrame(previous: Data?, frame: Int) -> Data? { stored[frame] }
    func initialize(fps: Int32, startFrame: Int32, endFrame: Int32) { self.endFrame = endFrame }
    func addFrame(_ previous: Data?, _ current: (Data, Int32)) { stored[Int(current.1)] = current.0 }
    func markFinished() { isFinished = true; markedFinished += 1 }
}
struct MediaDecodeVideoFrame { let pixelBuffer: Data }
enum MediaDecodePrefetched<T> { case value(T), end, waiting, failed }
final class IsolatedVideoSource {
    static var current: IsolatedVideoSource?
    var outputs: [MediaDecodePrefetched<MediaDecodeVideoFrame>]
    let framerate = 30
    init(_ outputs: [MediaDecodePrefetched<MediaDecodeVideoFrame>]) { self.outputs = outputs }
    static func open(path: String, isCancelled: @escaping () -> Bool = { false }, completion: @escaping (IsolatedVideoSource?) -> Void) { completion(current) }
    func takeFrame() -> MediaDecodePrefetched<MediaDecodeVideoFrame> { outputs.isEmpty ? .waiting : outputs.removeFirst() }
}
final class DeviceGraphicsContextSettings {
    static let shared = DeviceGraphicsContextSettings()
    let opaqueBitmapInfo = CGBitmapInfo(rawValue: 0)
    func bytesPerRow(forWidth width: Int) -> Int { width * 4 }
}
func isolatedWebmPixels(_ pixel: Data, width: Int, height: Int, bytesPerRow: Int, unpremultiply: Bool) -> Data? { pixel }
''' + retryFunction + '\n' + container + state + webm + '''
final class SynchronousRenderer: RenderContainer {
    var next: RenderedFrame?
    let endFrame: Int32 = 8
    let startFrame: Int32 = 0
    let fps = 30
    let mainFps = 30
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? { next }
    func cacheFrame(_ previous: RenderedFrame?, _ current: RenderedFrame) {}
    func markFinished() {}
    func setColor(_ color: NSColor, keyPath: String) {}
}
final class RefillQueue {
    var delayed: (() -> Void)?
    func after(_ time: Double, _ body: @escaping () -> Void) { delayed = body }
}
enum LottiePlayerState { case failed }
final class RenderToken {
    var removed = false
    func deinstall() { removed = true }
}
final class FailureOwner {
    var layer = Atomic<RenderContainer?>(value: nil)
    var displayReleased = false
    var onDispose: (() -> Void)?
    var renderToken: RenderToken?
    var finished = false
    var failures = 0
    var releases = 0
    func release() { releases += 1 }
    func updateState(_ state: LottiePlayerState) { failures += 1 }
''' + owner_methods + '''
}
final class WebmStarvationTests: XCTestCase {
    func testTerminalCleanupReleasesDisplayOnceAndRejectsStaleSource() {
        let owner = FailureOwner()
        let old = SynchronousRenderer()
        let current = SynchronousRenderer()
        _ = owner.layer.swap(current)
        let token = RenderToken()
        owner.renderToken = token
        var disposed = 0
        owner.onDispose = { disposed += 1 }
        owner.failPlayback(old)
        XCTAssertEqual(owner.releases, 0)
        owner.failPlayback(current)
        owner.failPlayback(current)
        owner.releaseDisplay()
        XCTAssertEqual(owner.failures, 1)
        XCTAssertEqual(owner.releases, 1)
        XCTAssertEqual(disposed, 1)
        XCTAssertTrue(owner.finished)
        XCTAssertTrue(token.removed)
        XCTAssertNil(owner.renderToken)
        XCTAssertNil(owner.layer.with { $0 })
    }

    func testPrefetchRetryRefillsWithoutAdvancingThePresentationClock() {
        let runOnQueue = RefillQueue()
        let retryDelay: Double? = 0.001
        let waitingForFrame = true
        var askedRender = false
        let isRendering = Atomic(value: false)
        struct WaitingState { let cancelled = false }
        let stateValue = WaitingState()
        let currentState: (WaitingState) -> WaitingState? = { $0 }
        var renders = 0
        var refills = 0
        let renderNext: (() -> Void)? = { renders += 1 }
        let add_frames_impl: (() -> Void)? = { refills += 1 }
''' + scheduler + '''
        runOnQueue.delayed?()
        XCTAssertEqual(renders, 0)
        XCTAssertEqual(refills, 1)
        XCTAssertTrue(askedRender)
    }
    func testFirstPresentationWaitsUntilAFrameExists() {
        let producedFrame = false
        var firstTimeRendered = true
        var renders = 0
        let render: () -> Void = { renders += 1 }
''' + initial + '''
        XCTAssertTrue(firstTimeRendered)
        XCTAssertEqual(renders, 0)
    }
    func testSynchronousRenderersKeepTheirValueAndEndSemantics() {
        let renderer = SynchronousRenderer()
        if case .end = renderer.renderResult(at: 0, frames: [], previousFrame: nil) {} else { XCTFail("nil must remain EOF") }
        renderer.next = RenderedWebmFrame(key: 1, frame: 3, fps: 30, size: CGSize(width: 2, height: 2), data: Data([3]), backingScale: 1)
        if case let .value(frame) = renderer.renderResult(at: 3, frames: [], previousFrame: nil) {
            XCTAssertEqual(frame.frame, 3)
            XCTAssertEqual(frame.data, Data([3]))
        } else { XCTFail("frame must remain ready") }
    }
    private func step(_ value: RendererState) -> (proceed: Bool, starved: Bool, delay: Double) {
        let atomic = Atomic<RendererState?>(value: value)
        let source = value.renderInput()
        let input = (state: value, frame: source.frame, container: source.container, frames: source.frames, previousFrame: source.previousFrame)
        let mainFps = 1
        let fps = 30
        var terminalFailure = false
        var failedContainer: RenderContainer?
        var wrappedWithoutFrame = false
        var producedFrame = false
        var starved = false
        var waitingForFrame = false
        let starvation = Atomic<(attempts: Int, retryAt: CFAbsoluteTime)>(value: (0, 0))
''' + step + retry + '''
        return (proceed, starved, retryDelay ?? 0)
    }
    func testTemporaryPrefetchStarvationKeepsFrameIndexAndCachedPrefix() {
        let source = IsolatedVideoSource([.value(MediaDecodeVideoFrame(pixelBuffer: Data([0]))), .waiting, .value(MediaDecodeVideoFrame(pixelBuffer: Data([1])))])
        IsolatedVideoSource.current = source
        let cache = LottieFileSupplyment()
        let renderer = WebmRenderer(animation: LottieAnimation(), path: "fixture", fileSupplyment: cache)
        let state = RendererState(cancelled: false, animation: LottieAnimation(), container: renderer, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: 8)
        XCTAssertTrue(step(state).proceed)
        XCTAssertEqual(state.currentFrame, 1)
        let starved = step(state)
        XCTAssertFalse(starved.proceed)
        XCTAssertFalse(starved.starved)
        XCTAssertLessThanOrEqual(starved.delay, 0.002)
        XCTAssertEqual(state.currentFrame, 1)
        XCTAssertEqual(state.frames.map(\\.frame), [0])
        XCTAssertTrue(state.drewFrameThisLoop)
        XCTAssertEqual(cache.markedFinished, 0)
        XCTAssertTrue(step(state).proceed)
        XCTAssertEqual(state.frames.map(\\.frame), [0, 1])
        XCTAssertEqual(cache.stored[1], Data([1]))
        XCTAssertEqual(cache.markedFinished, 0)
    }
    func testPoisonAfterAFrameCancelsWithoutLoopingOrRetrying() {
        var source: IsolatedVideoSource? = IsolatedVideoSource([.value(MediaDecodeVideoFrame(pixelBuffer: Data([0]))), .failed])
        weak var released = source
        IsolatedVideoSource.current = source
        let cache = LottieFileSupplyment()
        let renderer = WebmRenderer(animation: LottieAnimation(), path: "fixture", fileSupplyment: cache)
        IsolatedVideoSource.current = nil
        source = nil
        let state = RendererState(cancelled: false, animation: LottieAnimation(), container: renderer, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: 8)
        XCTAssertTrue(step(state).proceed)
        let failure = step(state)
        XCTAssertFalse(failure.proceed)
        XCTAssertEqual(failure.delay, 0)
        XCTAssertTrue(state.cancelled)
        XCTAssertTrue(state.frames.isEmpty)
        XCTAssertNil(state.previousFrame)
        XCTAssertEqual(cache.markedFinished, 0)
        XCTAssertNil(released)
        if case .value = renderer.renderResult(at: 0, frames: [], previousFrame: nil) { XCTFail("poison replayed cached prefix") }
    }
    func testConfirmedEndWrapsAndCompletesOnceAfterWaiting() {
        let source = IsolatedVideoSource([.value(MediaDecodeVideoFrame(pixelBuffer: Data([0]))), .waiting, .end])
        IsolatedVideoSource.current = source
        let cache = LottieFileSupplyment()
        cache.endFrame = 0
        let renderer = WebmRenderer(animation: LottieAnimation(), path: "fixture", fileSupplyment: cache)
        let state = RendererState(cancelled: false, animation: LottieAnimation(), container: renderer, frames: [], cachedFrames: [:], currentFrame: 0, startFrame: 0, endFrame: 180)
        XCTAssertTrue(step(state).proceed)
        XCTAssertFalse(step(state).proceed)
        XCTAssertEqual(state.currentFrame, 1)
        XCTAssertTrue(step(state).proceed)
        XCTAssertEqual(state.currentFrame, 0)
        XCTAssertEqual(renderer.endFrame, 1)
        XCTAssertEqual(cache.markedFinished, 1)
        XCTAssertTrue(step(state).proceed)
        XCTAssertEqual(state.frames.map(\\.frame), [0, 0])
        XCTAssertEqual(cache.markedFinished, 1)
    }
}
''')
    env = dict(os.environ, CLANG_MODULE_CACHE_PATH='/tmp/media-clang-cache', SWIFTPM_MODULECACHE_OVERRIDE='/tmp/media-swift-cache')
    raise SystemExit(subprocess.run(['swift', 'test', '--build-system', 'native', '--package-path', str(directory), '--disable-sandbox', '--jobs', '4'], env=env).returncode)
