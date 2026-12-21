import XCTest
import Cocoa
import Postbox
import SwiftSignalKit
@testable import LottiePlayer

final class LottiePlayerStateTests: XCTestCase {
    func testAnimationKeysDistinguishCasesAndPayloads() {
        let file = LottieAnimationKey.media(MediaId(namespace: 0, id: 1))
        let otherFile = LottieAnimationKey.media(MediaId(namespace: 0, id: 2))
        let otherNamespace = LottieAnimationKey.media(MediaId(namespace: 1, id: 1))
        let keys: [LottieAnimationKey] = [file, otherFile, otherNamespace, .media(nil), .bundle("one"), .bundle("two")]
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(Set(keys + [.media(MediaId(namespace: 0, id: 1)), .media(nil), .bundle("one")]).count, keys.count)
    }

    private func makeAnimation(id: String) -> LottieAnimation {
        return LottieAnimation(
            compressed: Data(),
            key: LottieAnimationEntryKey(key: .bundle(id), size: NSMakeSize(32, 32)),
            type: .lottie,
            cachePurpose: .none,
            playPolicy: .loop,
            maximumFps: 30
        )
    }

    func testReplacingAnimationWithoutSaveContextDoesNotEmitStaleStoppedState() {
        let view = LottiePlayerView(frame: NSMakeRect(0, 0, 32, 32))
        let animA = makeAnimation(id: "replace-a")
        let animB = makeAnimation(id: "replace-b")

        view.set(animA, saveContext: false)
        var statesAfterB: [LottiePlayerState] = []
        let disposable = view.state.start(next: { state in
            statesAfterB.append(state)
        })
        defer { disposable.dispose() }

        statesAfterB.removeAll()
        view.set(animB, saveContext: false)

        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertNotEqual(view.currentState, .stoped)
        XCTAssertFalse(statesAfterB.contains(.stoped), "stale .stoped from previous context leaked into replacement animation: \(statesAfterB)")
    }

    func testSetNilFollowedByNewAnimationDoesNotEmitStaleStoppedState() {
        let view = LottiePlayerView(frame: NSMakeRect(0, 0, 32, 32))
        let animA = makeAnimation(id: "nil-a")
        let animB = makeAnimation(id: "nil-b")

        view.set(animA, saveContext: false)
        view.set(nil)

        var statesAfterB: [LottiePlayerState] = []
        let disposable = view.state.start(next: { state in
            statesAfterB.append(state)
        })
        defer { disposable.dispose() }

        statesAfterB.removeAll()
        view.set(animB, saveContext: false)

        RunLoop.main.run(until: Date().addingTimeInterval(0.1))

        XCTAssertNotEqual(view.currentState, .stoped)
        XCTAssertFalse(statesAfterB.contains(.stoped), "stale .stoped from cleared context leaked into new animation: \(statesAfterB)")
    }

    func testWithUpdatedHelpersPreserveCallbacksAndPlayPolicyComparesValues() {
        let animation = makeAnimation(id: "preserve-callbacks")
        animation.onFinish = {}
        animation.triggerOn = (.last, {}, {})

        XCTAssertNotNil(animation.withUpdatedPolicy(.onceEnd).onFinish)
        XCTAssertNotNil(animation.withUpdatedPolicy(.onceEnd).triggerOn)
    }

    func testMaximumFpsSeparatesCacheKeys() {
        let anim30 = LottieAnimation(compressed: Data([1]), key: LottieAnimationEntryKey(key: .bundle("fps-key"), size: NSMakeSize(16, 16)), type: .lottie, cachePurpose: .temporaryLZ4(.effect), playPolicy: .loop, maximumFps: 30)
        let anim60 = LottieAnimation(compressed: Data([1]), key: LottieAnimationEntryKey(key: .bundle("fps-key"), size: NSMakeSize(16, 16)), type: .lottie, cachePurpose: .temporaryLZ4(.effect), playPolicy: .loop, maximumFps: 60)
        XCTAssertNotEqual(anim30.cacheKey, anim60.cacheKey)
    }

    func testFrameStepAdvancesEvenlyAndFiresLastTrigger() {
        final class StubFrame: RenderedFrame {
            let key: LottieAnimationEntryKey
            let frame: Int32
            let duration: TimeInterval
            let size: NSSize
            let backingScale: Int
            let mirror: Bool = false
            let bytesPerRow: Int = 64
            let pixels: [UInt8]? = nil
            let image: CGImage? = nil
            init(key: LottieAnimationEntryKey, frame: Int32, fps: Int) {
                self.key = key
                self.frame = frame
                self.duration = 1.0 / TimeInterval(fps)
                self.size = key.size
                self.backingScale = 1
            }
            func releaseData() {}
        }
        final class StubContainer: RenderContainer {
            let key: LottieAnimationEntryKey
            let lock = NSLock()
            var requestedFrames: [Int32] = []
            let startFrame: Int32 = 0
            let endFrame: Int32 = 10
            let fps: Int = 30
            let mainFps: Int = 60
            init(key: LottieAnimationEntryKey) { self.key = key }
            func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
                guard frame < endFrame else { return nil }
                lock.lock()
                requestedFrames.append(frame)
                lock.unlock()
                return StubFrame(key: key, frame: frame, fps: fps)
            }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
            func cacheFrame(_ current: RenderedFrame) {}
            func markFinished() {}
            func setColor(_ color: NSColor, keyPath: String) {}
        }
        let key = LottieAnimationEntryKey(key: .bundle("step-60-to-30"), size: NSMakeSize(16, 16))
        let container = StubContainer(key: key)
        let animation = LottieAnimation(compressed: Data([1]), key: key, type: .lottie, cachePurpose: .none, playPolicy: .once, maximumFps: 30)
        animation.testContainerFactory = { container }
        let lastFired = expectation(description: "last trigger fired")
        let finished = expectation(description: "animation finished")
        animation.triggerOn = (.last, { lastFired.fulfill() }, {})
        animation.onFinish = { finished.fulfill() }

        var displayedFrames: [Int32] = []
        let context = AnimationPlayerContext(animation, displayFrame: { frame, _ in
            container.lock.lock()
            displayedFrames.append(frame.frame)
            container.lock.unlock()
        }, release: {}, updateState: { _ in })
        wait(for: [finished, lastFired], timeout: 3)
        withExtendedLifetime(context) {}

        container.lock.lock()
        let frames = container.requestedFrames
        let displayed = displayedFrames
        container.lock.unlock()
        XCTAssertEqual(Array(frames.prefix(5)), [0, 2, 4, 6, 8])
        XCTAssertEqual(displayed, [0, 2, 4, 6, 8])
    }

    func testTriggerAndCacheFinishGuardsHandlePartialAndFallbackLoops() {
        XCTAssertTrue(lottieShouldFireTrigger(.last, frame: 58, startFrame: 0, endFrame: 60, frameStep: 2))
        XCTAssertFalse(lottieShouldFireTrigger(.last, frame: 56, startFrame: 0, endFrame: 60, frameStep: 2))
        XCTAssertTrue(lottieShouldFireTrigger(.last, frame: 60, startFrame: 0, endFrame: 61, frameStep: 2))
        XCTAssertTrue(lottieShouldFireTrigger(.custom(3), frame: 4, startFrame: 0, endFrame: 60, frameStep: 2))
        XCTAssertFalse(lottieShouldFireTrigger(.custom(3), frame: 6, startFrame: 0, endFrame: 60, frameStep: 2))
        XCTAssertFalse(lottieShouldMarkCacheFinished(playPolicy: .loop, loopHadFallback: true))
        XCTAssertTrue(lottieShouldMarkCacheFinished(playPolicy: .loop, loopHadFallback: false))
        XCTAssertFalse(lottieShouldMarkCacheFinished(playPolicy: .toEnd(from: 10), loopHadFallback: false))
        XCTAssertFalse(lottieShouldMarkCacheFinished(playPolicy: .loopAt(firstStart: nil, range: 5 ... 10), loopHadFallback: false))
    }

    func testSingleFrameAnimationRendersAndDisplaysFrameZero() {
        final class SingleFrame: RenderedFrame {
            let key: LottieAnimationEntryKey
            let frame: Int32
            let duration: TimeInterval = 1.0 / 30.0
            let size: NSSize
            let backingScale: Int = 1
            let mirror: Bool = false
            let bytesPerRow: Int = 64
            let pixels: [UInt8]? = nil
            let image: CGImage? = nil
            init(key: LottieAnimationEntryKey, frame: Int32) {
                self.key = key
                self.frame = frame
                self.size = key.size
            }
            func releaseData() {}
        }
        final class SingleFrameContainer: RenderContainer {
            let key: LottieAnimationEntryKey
            let startFrame: Int32 = 0
            let endFrame: Int32 = 0
            let fps: Int = 30
            let mainFps: Int = 30
            init(key: LottieAnimationEntryKey) { self.key = key }
            func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
                frame == 0 ? SingleFrame(key: key, frame: 0) : nil
            }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
            func cacheFrame(_ current: RenderedFrame) {}
            func markFinished() {}
            func setColor(_ color: NSColor, keyPath: String) {}
        }
        let key = LottieAnimationEntryKey(key: .bundle("single-frame"), size: NSMakeSize(16, 16))
        let animation = LottieAnimation(compressed: Data([1]), key: key, type: .lottie, cachePurpose: .none, playPolicy: .once, maximumFps: 30)
        animation.testContainerFactory = { SingleFrameContainer(key: key) }
        let displayed = expectation(description: "frame 0 displayed")
        displayed.assertForOverFulfill = false
        var displayedFrames: [Int32] = []
        let context = AnimationPlayerContext(animation, displayFrame: { frame, _ in
            displayedFrames.append(frame.frame)
            displayed.fulfill()
        }, release: {}, updateState: { _ in })
        let result = XCTWaiter.wait(for: [displayed], timeout: 0.4)
        withExtendedLifetime(context) {}
        XCTAssertEqual(result, .completed)
        XCTAssertEqual(displayedFrames.first, 0)
    }

    func testZeroSizeOrEmptyRenderedFramesReturnNilWithoutCrashing() {
        let zeroKey = LottieAnimationEntryKey(key: .bundle("zero"), size: .zero)
        let webmZero = RenderedWebmFrame(key: zeroKey, frame: 0, fps: 30, size: .zero, pixels: [], backingScale: 2)
        XCTAssertNil(webmZero.image)
        let lottieZero = RenderedLottieFrame(key: zeroKey, fps: 30, frame: 0, size: .zero, pixels: [], backingScale: 2)
        XCTAssertNil(lottieZero.image)

        let shortKey = LottieAnimationEntryKey(key: .bundle("short"), size: NSMakeSize(16, 16))
        let webmShort = RenderedWebmFrame(key: shortKey, frame: 0, fps: 30, size: NSMakeSize(16, 16), pixels: [1, 2, 3], backingScale: 2)
        XCTAssertNil(webmShort.image)
        let lottieShort = RenderedLottieFrame(key: shortKey, fps: 30, frame: 0, size: NSMakeSize(16, 16), pixels: [1, 2, 3], backingScale: 2)
        XCTAssertNil(lottieShort.image)
    }

    func testWaitingFrameUsesAvailabilityCallbackInsteadOfOneMsBusyPolling() {
        final class WaitingFrame: RenderedFrame {
            let key: LottieAnimationEntryKey
            let frame: Int32
            let duration: TimeInterval = 1.0 / 30.0
            let size: NSSize
            let backingScale: Int = 1
            let mirror: Bool = false
            let bytesPerRow: Int = 64
            let pixels: [UInt8]? = nil
            let image: CGImage? = nil
            init(key: LottieAnimationEntryKey, frame: Int32) {
                self.key = key
                self.frame = frame
                self.size = key.size
            }
            func releaseData() {}
        }
        final class WaitingContainer: RenderContainer {
            let key: LottieAnimationEntryKey
            let lock = NSLock()
            var renderAttempts: Int = 0
            var readyToDeliver: Bool = false
            var onAvailable: (() -> Void)?
            let startFrame: Int32 = 0
            let endFrame: Int32 = 1
            let fps: Int = 30
            let mainFps: Int = 30
            init(key: LottieAnimationEntryKey) { self.key = key }
            func renderResult(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderFrameResult {
                lock.lock()
                renderAttempts += 1
                let ready = readyToDeliver
                lock.unlock()
                if !ready {
                    return .waiting
                }
                return frame == 0 ? .value(WaitingFrame(key: key, frame: 0)) : .end
            }
            func setOnFrameAvailable(_ callback: (() -> Void)?) -> Bool {
                lock.lock()
                onAvailable = callback
                lock.unlock()
                return true
            }
            func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? { nil }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
            func cacheFrame(_ current: RenderedFrame) {}
            func markFinished() {}
            func setColor(_ color: NSColor, keyPath: String) {}
        }
        let key = LottieAnimationEntryKey(key: .bundle("waiting-cb"), size: NSMakeSize(16, 16))
        let container = WaitingContainer(key: key)
        let animation = LottieAnimation(compressed: Data([1]), key: key, type: .lottie, cachePurpose: .none, playPolicy: .once, maximumFps: 30)
        animation.testContainerFactory = { container }
        let displayed = expectation(description: "woken frame displayed")
        displayed.assertForOverFulfill = false
        let context = AnimationPlayerContext(animation, displayFrame: { _, _ in
            displayed.fulfill()
        }, release: {}, updateState: { _ in })

        Thread.sleep(forTimeInterval: 0.02)
        container.lock.lock()
        let attemptsWhileWaiting = container.renderAttempts
        container.readyToDeliver = true
        let wake = container.onAvailable
        container.onAvailable = nil
        container.lock.unlock()

        XCTAssertLessThanOrEqual(attemptsWhileWaiting, 3)
        wake?()
        wait(for: [displayed], timeout: 1.0)
        withExtendedLifetime(context) {}
    }
}
