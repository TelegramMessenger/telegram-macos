import XCTest
import Foundation
import CoreFoundation

public final class Atomic<Value> {
    private let lock = NSLock()
    private var value: Value
    init(value: Value) { self.value = value }
    func with<Result>(_ body: (Value) -> Result) -> Result { lock.lock(); defer { lock.unlock() }; return body(value) }
    func swap(_ value: Value) -> Value { lock.lock(); defer { lock.unlock() }; let old = self.value; self.value = value; return old }
}

typealias RenderAtomic<Value> = Atomic<Value>
typealias SE_RenderAtomic<Value> = Atomic<Value>
public struct RenderedFrame { public let frame: Int32 }
public typealias SE_RenderedFrame = RenderedFrame
public struct SE_LottieRunLoop {}
public enum SE_LottiePlayerState { case failed }
struct Token { func deinstall() {} }
public final class ControlledQueue {
    let dispatch = DispatchQueue(label: "animation.test.renderer")
    var immediate = true
    var retryCount = 0
    var delays: [Double] = []
    var retries: [() -> Void] = []
    func async(_ body: @escaping () -> Void) { if immediate { body() } else { dispatch.async(execute: body) } }
    func after(_ delay: Double, _ body: @escaping () -> Void) { retryCount += 1; delays.append(delay); retries.append(body) }
    func runNextRetry() { if !retries.isEmpty { retries.removeFirst()() } }
}
final class ThreadPoolTask {
    final class State { let cancelled = Atomic(value: false) }
    let state = State()
    let body: (State) -> Void
    init(_ body: @escaping (State) -> Void) { self.body = body }
    func execute() { body(state) }
    func cancel() { _ = state.cancelled.swap(true) }
}
class RenderContainer {
    enum Mode { case healthy, terminal, transient }
    let mode: Mode
    var hasTerminalFailure = false
    var loops = 0
    var calls: [Int32] = []
    init(_ mode: Mode) { self.mode = mode }
    func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
        calls.append(frame)
        if frame == 1 && mode != .healthy { hasTerminalFailure = mode == .terminal; return nil }
        return frame < 3 ? RenderedFrame(frame: frame) : nil
    }
}
final class RendererState {
    var cancelled = false
    var frames: [RenderedFrame] = []
    var currentFrame: Int32 = 0
    let startFrame: Int32 = 0
    let endFrame: Int32 = 3
    let container: RenderContainer?
    var drewFrameThisLoop = false
    init(_ container: RenderContainer) { self.container = container }
    func renderInput() -> (frame: Int32, container: RenderContainer?, frames: [RenderedFrame], previousFrame: RenderedFrame?) { (currentFrame, container, frames, nil) }
    func renderFrame(at frame: Int32) -> RenderedFrame? { container?.render(at: frame, frames: frames, previousFrame: nil) }
    func cancel() -> RendererState { cancelled = true; return self }
    func withUpdatedFrames(_ frames: [RenderedFrame]) { self.frames = frames }
    func updateCurrentFrame(_ frame: Int32) { currentFrame = frame }
    func addFrame(_ frame: RenderedFrame) { frames.append(frame); drewFrameThisLoop = true }
    func wrapToStart() { currentFrame = startFrame; drewFrameThisLoop = false }
    func loopComplete() { container?.loops += 1 }
}
typealias SE_RendererState = RendererState
func lottieRetryDelay(attempts: Int) -> Double { min(8, 0.25 * pow(2, Double(min(attempts - 1, 5)))) }
final class PlaybackHarness {
    var renderToken: Token?
    var failures = 0
    func updateState(_ state: SE_LottiePlayerState) { failures += 1 }
    func run(_ container: RenderContainer, share: Bool) -> (RendererState, Int) {
        let initialState = RendererState(container)
        let stateValue = Atomic<RendererState?>(value: initialState)
        let runOnQueue = ControlledQueue()
        let framesLock = NSLock()
        let isRendering = Atomic(value: false)
        let starvation = Atomic<(attempts: Int, retryAt: CFAbsoluteTime)>(value: (0, 0))
        let maximum = 4
        let maximum_renderer_frames = 4
        let mainFps = 1
        let fps = 1
        var framesTask: ThreadPoolTask?
        var askedRender = false
        var firstTimeRendered = true
        var renderNext: (() -> Void)?
        let render: () -> Void = {}
        if share {
__SHARE_TASK__
        } else {
__MAIN_TASK__
        }
        framesTask?.execute()
        return (initialState, runOnQueue.retryCount)
    }
}

public final class SE_LottieAnimation {
    let runOnQueue = ControlledQueue()
    var renderer: SE_PlayerRenderer?
}
public final class SE_PlayerRenderer {
    var finished = false
    var totalFrames: Int32? = 10
    let displayFrame: (SE_RenderedFrame, SE_LottieRunLoop) -> Void
    init(animation: SE_LottieAnimation, displayFrame: @escaping(SE_RenderedFrame, SE_LottieRunLoop)->Void, release: @escaping()->Void, updateState: @escaping(SE_LottiePlayerState)->Void) { self.displayFrame = displayFrame; animation.renderer = self }
    func initializeAndPlay(maxRefreshRate: Int) {}
    func playAgain() {}
    func setColors(_ colors: [LottieColor]) {}
    func updateSize(_ size: NSSize) {}
    func jump(to frame: Int32) {}
}
public struct LottieColor {}
final class QueueLocalObject<Value> {
    let queue: ControlledQueue
    let value: Value
    init(queue: ControlledQueue, generate: () -> Value) { self.queue = queue; self.value = generate() }
    func with(_ body: @escaping (Value) -> Void) { queue.async { body(self.value) } }
}
func delay(_ duration: Double, closure: @escaping () -> Void) { closure() }
__SHARE_CONTEXT__

private let lottieInitializationQueue: OperationQueue = {
    let queue = OperationQueue()
    queue.maxConcurrentOperationCount = 3
    return queue
}()
private let lottieInitializationAttempts = 6
private final class ImageDecodeTask {
    private var cancellation: (() -> Void)?
    init(_ cancellation: @escaping () -> Void) { self.cancellation = cancellation }
    func cancel() { let action = cancellation; cancellation = nil; action?() }
    deinit { cancel() }
}
private final class RemoteWebPImageDecoder {
    enum Initialization { case ready(RemoteWebPImageDecoder), busy, unavailable, terminalFailure }
    private static let lock = NSLock()
    private static var pending: [UUID: (Initialization) -> Void] = [:]
    static var pendingCount: Int { lock.lock(); defer { lock.unlock() }; return pending.count }
    static func prepare(data: Data, scale: CGFloat, completion: @escaping (Initialization) -> Void) -> ImageDecodeTask {
        let id = UUID()
        lock.lock()
        pending[id] = completion
        lock.unlock()
        return ImageDecodeTask {
            lock.lock()
            pending.removeValue(forKey: id)
            lock.unlock()
        }
    }
    static func reply(_ result: Initialization) {
        lock.lock()
        let callbacks = Array(pending.values)
        pending.removeAll()
        lock.unlock()
        callbacks.forEach { $0(result) }
    }
}
private final class LottieAnimation {
    enum Kind { case lottie, webp, webm }
    enum Initialization { case ready(RenderContainer?), needsRenderer }
    let type: Kind
    let compressed = Data([1])
    let backingScale = 1
    let runOnQueue = ControlledQueue()
    init(_ type: Kind) { self.type = type }
    func initialize(waitingForService: Bool) -> Initialization { .needsRenderer }
    func initialize() -> RenderContainer? {
        if type == .webp { _ = DispatchSemaphore(value: 0).wait(timeout: .now() + 1) }
        return RenderContainer(.healthy)
    }
}
private final class WebPRenderer: RenderContainer {
    init(animation: LottieAnimation, decoder: RemoteWebPImageDecoder) { super.init(.healthy) }
}
private protocol InitializationTesting: AnyObject {
    var animation: LottieAnimation { get }
    var completion: ((RenderContainer?) -> Void)? { get set }
    func start()
}
private final class InitializationHarness: InitializationTesting {
    let animation: LottieAnimation
    var isInitializing = false
    var initializationAttempts = 0
    var webPInitialization: ImageDecodeTask?
    var completion: ((RenderContainer?) -> Void)?
    init(_ type: LottieAnimation.Kind) { self.animation = LottieAnimation(type) }
    func start() { startInitialization() }
    func completeInitialization(_ container: RenderContainer?) { completion?(container) }
    deinit { webPInitialization?.cancel() }
__MAIN_START_INITIALIZATION__
}

private typealias SE_WebPRenderer = WebPRenderer
private final class ShareInitializationHarness: InitializationTesting {
    let animation = LottieAnimation(.webp)
    var webPInitializationAttempts = 0
    var webPInitialization: ImageDecodeTask?
    var completion: ((RenderContainer?) -> Void)?
    func start() { startWebPInitialization() }
    func completeInitialization(_ container: RenderContainer?) { completion?(container) }
    deinit { webPInitialization?.cancel() }
__SHARE_START_INITIALIZATION__
}

final class AnimationFailureTests: XCTestCase {
    func testCapacityBecomingAvailableAfterTwelveBusyProbesStartsBothPlayers() {
        let players: [InitializationTesting] = [InitializationHarness(.webp), ShareInitializationHarness()]
        for player in players {
            var completions = 0
            player.completion = { container in
                completions += 1
                XCTAssertNotNil(container)
            }
            player.start()
            for attempt in 1 ... 12 {
                XCTAssertEqual(RemoteWebPImageDecoder.pendingCount, 1)
                RemoteWebPImageDecoder.reply(.busy)
                XCTAssertEqual(completions, 0)
                XCTAssertEqual(player.animation.runOnQueue.retryCount, attempt)
                XCTAssertEqual(player.animation.runOnQueue.retries.count, 1)
                player.animation.runOnQueue.runNextRetry()
            }
            RemoteWebPImageDecoder.reply(.ready(RemoteWebPImageDecoder()))
            XCTAssertEqual(completions, 1)
            XCTAssertTrue(player.animation.runOnQueue.retries.isEmpty)
            XCTAssertTrue(player.animation.runOnQueue.delays.allSatisfy { $0 > 0 && $0 <= 8 })
        }
    }
    func testRemovingBothPlayersDuringBusyBackoffDoesNotRetry() {
        for share in [false, true] {
            var player: InitializationTesting? = share ? ShareInitializationHarness() : InitializationHarness(.webp)
            let queue = player!.animation.runOnQueue
            weak var weakPlayer = player
            player?.start()
            RemoteWebPImageDecoder.reply(.busy)
            player = nil
            XCTAssertNil(weakPlayer)
            queue.runNextRetry()
            XCTAssertEqual(RemoteWebPImageDecoder.pendingCount, 0)
        }
    }
    func testTerminalInitializationStopsBothPlayersWithoutRetry() {
        let players: [InitializationTesting] = [InitializationHarness(.webp), ShareInitializationHarness()]
        for player in players {
            var failures = 0
            player.completion = { container in XCTAssertNil(container); failures += 1 }
            player.start()
            RemoteWebPImageDecoder.reply(.terminalFailure)
            XCTAssertEqual(failures, 1)
            XCTAssertEqual(player.animation.runOnQueue.retryCount, 0)
        }
    }

    func testTwentyFourPendingWebPEmojiDoNotOccupyTGSOrWebMInitializationWorkers() {
        let webP = (0 ..< 24).map { _ in InitializationHarness(.webp) }
        webP.forEach { $0.start() }
        XCTAssertEqual(RemoteWebPImageDecoder.pendingCount, 24)
        let tgs = InitializationHarness(.lottie)
        let webm = InitializationHarness(.webm)
        let initialized = expectation(description: "TGS and WebM initialize while WebP admission is pending")
        initialized.expectedFulfillmentCount = 2
        for player in [tgs, webm] {
            player.completion = { container in XCTAssertNotNil(container); initialized.fulfill() }
            player.start()
        }
        wait(for: [initialized], timeout: 0.5)
        RemoteWebPImageDecoder.reply(.busy)
        for player in webP {
            XCTAssertTrue(player.isInitializing)
            XCTAssertEqual(player.initializationAttempts, 1)
            XCTAssertEqual(player.animation.runOnQueue.retryCount, 1)
        }
    }
    func testRemovingPendingWebPEmojiCancelsInitialization() {
        var player: InitializationHarness? = InitializationHarness(.webp)
        player?.start()
        XCTAssertEqual(RemoteWebPImageDecoder.pendingCount, 1)
        player = nil
        XCTAssertEqual(RemoteWebPImageDecoder.pendingCount, 0)
    }
    func testAttributedFailureStopsWithoutWrapOrRetryInBothPlayers() {
        for share in [false, true] {
            let player = PlaybackHarness()
            let container = RenderContainer(.terminal)
            let (state, retries) = player.run(container, share: share)
            XCTAssertTrue(state.cancelled)
            XCTAssertTrue(state.frames.isEmpty)
            XCTAssertEqual(container.calls, [0, 1])
            XCTAssertEqual(container.loops, 0)
            XCTAssertEqual(retries, 0)
            XCTAssertEqual(player.failures, 1)
        }
    }
    func testTransientFailureRetriesSameFrameWithoutWrappingInBothPlayers() {
        for share in [false, true] {
            let player = PlaybackHarness()
            let container = RenderContainer(.transient)
            let (state, retries) = player.run(container, share: share)
            XCTAssertFalse(state.cancelled)
            XCTAssertEqual(state.currentFrame, 1)
            XCTAssertEqual(container.loops, 0)
            XCTAssertEqual(retries, 1)
            XCTAssertEqual(player.failures, 0)
        }
    }
    func testNormalEndWrapsInBothPlayers() {
        for share in [false, true] {
            let player = PlaybackHarness()
            let container = RenderContainer(.healthy)
            let (state, retries) = player.run(container, share: share)
            XCTAssertFalse(state.cancelled)
            XCTAssertEqual(container.calls, [0, 1, 2, 3, 0])
            XCTAssertEqual(container.loops, 1)
            XCTAssertEqual(state.frames.count, 4)
            XCTAssertEqual(retries, 0)
        }
    }
    func testShareFrameReadReturnsCachedPublicationWhileRendererQueueIsBlocked() {
        let animation = SE_LottieAnimation()
        let context = SE_AnimationPlayerContext(animation, displayFrame: { _, _ in }, release: {}, updateState: { _ in })
        animation.renderer?.displayFrame(RenderedFrame(frame: 7), SE_LottieRunLoop())
        animation.runOnQueue.immediate = false
        let blocked = DispatchSemaphore(value: 0)
        let unblock = DispatchSemaphore(value: 0)
        animation.runOnQueue.async { blocked.signal(); unblock.wait() }
        XCTAssertEqual(blocked.wait(timeout: .now() + 1), .success)
        let start = ProcessInfo.processInfo.systemUptime
        XCTAssertEqual(context.currentFrame, 7)
        XCTAssertEqual(context.totalFrames, 10)
        XCTAssertLessThan(ProcessInfo.processInfo.systemUptime - start, 0.05)
        unblock.signal()
    }
}
