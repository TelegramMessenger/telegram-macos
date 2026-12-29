import Colors
import XCTest
import Foundation
import SwiftSignalKit
import TelegramCore
@testable import LottiePlayer

private func timingFrame(key: LottieAnimationEntryKey, frame: Int32, fps: Int) -> RenderedLottieFrame {
    RenderedLottieFrame(key: key, fps: fps, frame: frame, size: key.size, pixels: [], backingScale: 1)
}

final class LottiePlayerStateTests: XCTestCase {
    func testAnimationKeysDistinguishCasesAndPayloads() {
        let file = LottieAnimationKey.media(EngineMedia.Id(namespace: 0, id: 1))
        let otherFile = LottieAnimationKey.media(EngineMedia.Id(namespace: 0, id: 2))
        let otherNamespace = LottieAnimationKey.media(EngineMedia.Id(namespace: 1, id: 1))
        let keys: [LottieAnimationKey] = [file, otherFile, otherNamespace, .media(nil), .bundle("one"), .bundle("two")]
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertEqual(Set(keys + [.media(EngineMedia.Id(namespace: 0, id: 1)), .media(nil), .bundle("one")]).count, keys.count)
    }

    private func makeAnimation(id: String) -> LottieAnimation {
        return LottieAnimation(
            compressed: Data(),
            key: LottieAnimationEntryKey(key: .bundle(id), size: CGSize(width: 32, height: 32)),
            type: .lottie,
            cachePurpose: .none,
            playPolicy: .loop,
            maximumFps: 30
        )
    }

    func testFrameLayerFollowsTheCurrentAnimation() throws {
        let player = LottieLayerPlayer(frame: CGRect(x: 4, y: 6, width: 32, height: 32))
        let animation = makeAnimation(id: "first")
        player.set(animation)
        let first = try XCTUnwrap(player.frameLayer)
        XCTAssertEqual(first.frame, player.layer.bounds)
        player.set(animation)
        XCTAssertTrue(player.frameLayer === first)
        player.set(makeAnimation(id: "second"), saveContext: true)
        let second = try XCTUnwrap(player.frameLayer)
        XCTAssertFalse(second === first)
        XCTAssertTrue(second.superlayer === player.layer)
        player.set(nil)
        XCTAssertNil(player.frameLayer)
    }

    private func states(after animation: LottieAnimation, in player: LottieLayerPlayer) -> [LottiePlayerState] {
        var states: [LottiePlayerState] = []
        let disposable = player.state.start(next: { states.append($0) })
        defer { disposable.dispose() }
        states.removeAll()
        player.set(animation)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        XCTAssertNotEqual(player.currentState, .stoped)
        return states
    }

    func testReplacingAnimationWithoutSaveContextDoesNotEmitStaleStoppedState() {
        let player = LottieLayerPlayer(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
        let animA = makeAnimation(id: "replace-a")
        let animB = makeAnimation(id: "replace-b")

        player.set(animA)
        let statesAfterB = states(after: animB, in: player)
        XCTAssertFalse(statesAfterB.contains(.stoped), "stale .stoped from previous context leaked into replacement animation: \(statesAfterB)")
    }

    func testSetNilFollowedByNewAnimationDoesNotEmitStaleStoppedState() {
        let player = LottieLayerPlayer(frame: CGRect(x: 0, y: 0, width: 32, height: 32))
        let animA = makeAnimation(id: "nil-a")
        let animB = makeAnimation(id: "nil-b")

        player.set(animA)
        player.set(nil)

        let statesAfterB = states(after: animB, in: player)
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
        let anim30 = LottieAnimation(compressed: Data([1]), key: LottieAnimationEntryKey(key: .bundle("fps-key"), size: CGSize(width: 16, height: 16)), type: .lottie, cachePurpose: .temporaryLZ4(.effect), playPolicy: .loop, maximumFps: 30)
        let anim60 = LottieAnimation(compressed: Data([1]), key: LottieAnimationEntryKey(key: .bundle("fps-key"), size: CGSize(width: 16, height: 16)), type: .lottie, cachePurpose: .temporaryLZ4(.effect), playPolicy: .loop, maximumFps: 60)
        XCTAssertNotEqual(anim30.cacheKey, anim60.cacheKey)
    }

    func testFinishedCacheRestoresTimingAndRepeatedFrames() throws {
        let id = UUID().uuidString
        let directory = NSTemporaryDirectory() + "lottie-index-\(id)/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: directory) }
        let animation = makeAnimation(id: id)
        let pixels = [UInt8](repeating: 42, count: animation.bufferSize)
        func openCache() -> LottieFileSupplyment {
            LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue(), directory: directory)
        }
        do {
            let cache = openCache()
            cache.initialize(fps: 24, startFrame: 2, endFrame: 4)
            cache.addFrame(pixels: pixels, frame: 2)
            cache.addFrame(pixels: pixels, frame: 3)
            XCTAssertNil(cache.readFrame(frame: 2))
            cache.markFinished()
            XCTAssertEqual(cache.readFrame(frame: 2), pixels)
        }
        let restored = openCache()
        XCTAssertTrue(restored.isFinished)
        XCTAssertEqual([restored.fps, restored.startFrame, restored.endFrame], [24, 2, 4])
        XCTAssertEqual(restored.readFrame(frame: 2), pixels)
        guard case .sameAsPrevious? = restored.readFrame(frame: 3, previousFrame: 2) else {
            return XCTFail("Expected the repeated frame to reuse its predecessor")
        }
    }

    func testFrameStepAdvancesEvenlyAndFiresLastTrigger() {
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
                return timingFrame(key: key, frame: frame, fps: fps)
            }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
        }
        let key = LottieAnimationEntryKey(key: .bundle("step-60-to-30"), size: CGSize(width: 16, height: 16))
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
        final class SingleFrameContainer: RenderContainer {
            let key: LottieAnimationEntryKey
            let startFrame: Int32 = 0
            let endFrame: Int32 = 0
            let fps: Int = 30
            let mainFps: Int = 30
            init(key: LottieAnimationEntryKey) { self.key = key }
            func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? {
                frame == 0 ? timingFrame(key: key, frame: frame, fps: fps) : nil
            }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
        }
        let key = LottieAnimationEntryKey(key: .bundle("single-frame"), size: CGSize(width: 16, height: 16))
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

        let shortKey = LottieAnimationEntryKey(key: .bundle("short"), size: CGSize(width: 16, height: 16))
        let webmShort = RenderedWebmFrame(key: shortKey, frame: 0, fps: 30, size: shortKey.size, pixels: [1, 2, 3], backingScale: 2)
        XCTAssertNil(webmShort.image)
        let lottieShort = RenderedLottieFrame(key: shortKey, fps: 30, frame: 0, size: shortKey.size, pixels: [1, 2, 3], backingScale: 2)
        XCTAssertNil(lottieShort.image)
    }

    func testRenderedPixelFramesKeepCacheAndReleaseSemantics() {
        let size = CGSize(width: 2, height: 1)
        let key = LottieAnimationEntryKey(key: .bundle("mirrored"), size: size, backingScale: 1, mirror: true)
        let otherKey = LottieAnimationEntryKey(key: .bundle("other"), size: size, backingScale: 1)
        let padding = [UInt8](repeating: 0, count: 56)
        let pixels: [UInt8] = [1, 2, 3, 255, 4, 5, 6, 255] + padding
        let mirrored: [UInt8] = [4, 5, 6, 255, 1, 2, 3, 255] + padding
        let webm = RenderedWebmFrame(key: key, frame: 1, fps: 30, size: size, pixels: pixels, backingScale: 1)
        let lottie = RenderedLottieFrame(key: key, fps: 30, frame: 1, size: size, pixels: pixels, backingScale: 1)
        let cachedWebm = RenderedWebmFrame(key: key, frame: 2, fps: 30, size: size, pixels: pixels, backingScale: 1, fromCache: true)
        let cachedLottie = RenderedLottieFrame(key: key, fps: 30, frame: 2, size: size, pixels: pixels, backingScale: 1, fromCache: true)
        let reuse = RenderedLottieFrame(reusing: lottie, frame: 3)
        XCTAssertTrue(webm.isValueEqual(to: cachedWebm))
        XCTAssertFalse(lottie.isValueEqual(to: cachedLottie))
        XCTAssertFalse(webm.isValueEqual(to: RenderedWebmFrame(key: otherKey, frame: 1, fps: 30, size: size, pixels: [], backingScale: 1)))
        XCTAssertTrue(lottie.isValueEqual(to: RenderedLottieFrame(key: otherKey, fps: 30, frame: 1, size: size, pixels: [], backingScale: 1)))
        XCTAssertFalse(webm.fromCache || lottie.fromCache)
        XCTAssertTrue(cachedWebm.fromCache && cachedLottie.fromCache && reuse.fromCache)
        XCTAssertNil(reuse.pixels)
        XCTAssertEqual(reuse.frame, 3)
        XCTAssertEqual(reuse.key, key)
        XCTAssertTrue(reuse.image === lottie.image)
        for (frame, expected) in [(webm as RenderedFrame, mirrored), (lottie as RenderedFrame, mirrored), (cachedWebm as RenderedFrame, pixels), (cachedLottie as RenderedFrame, pixels)] {
            XCTAssertEqual(frame.pixels, expected)
            XCTAssertEqual(frame.duration, 1.0 / 30.0)
            let image = frame.image
            XCTAssertNotNil(image)
            frame.releaseData()
            frame.releaseData()
            XCTAssertNil(frame.pixels)
            XCTAssertTrue(frame.image === image)
        }
        XCTAssertFalse((webm as RenderedFrame) is RenderedLottieFrame)
        XCTAssertFalse((lottie as RenderedFrame) is RenderedWebmFrame)
        XCTAssertNotNil(reuse.image)
        XCTAssertTrue(reuse.image === lottie.image)
    }

    func testWaitingFrameUsesAvailabilityCallbackInsteadOfOneMsBusyPolling() {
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
                return frame == 0 ? .value(timingFrame(key: key, frame: frame, fps: fps)) : .end
            }
            func setOnFrameAvailable(_ callback: (() -> Void)?) -> Bool {
                lock.lock()
                onAvailable = callback
                lock.unlock()
                return true
            }
            func render(at frame: Int32, frames: [RenderedFrame], previousFrame: RenderedFrame?) -> RenderedFrame? { nil }
            func renderWaiting(at frame: Int32, timeout: TimeInterval) -> RenderedFrame? { nil }
        }
        let key = LottieAnimationEntryKey(key: .bundle("waiting-cb"), size: CGSize(width: 16, height: 16))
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

    private func makeWebm(cachedEnd: Int32 = 0, frames: Int = 0) throws -> (animation: LottieAnimation, cache: LottieFileSupplyment) {
        let id = UUID().uuidString
        let directory = NSTemporaryDirectory() + "webm-end-\(id)/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: directory) }
        let key = LottieAnimationEntryKey(key: .bundle("webm-\(id)"), size: CGSize(width: 16, height: 16), backingScale: 1)
        let animation = LottieAnimation(compressed: Data((directory + "missing.webm").utf8), key: key, type: .webm, cachePurpose: .temporaryLZ4(.chat))
        let cache = LottieFileSupplyment(animation, bufferSize: animation.bufferSize, queue: Queue(), comparesFrames: false, directory: directory)
        cache.initialize(fps: 24, startFrame: 0, endFrame: cachedEnd)
        for frame in 0 ..< frames {
            cache.addFrame(pixels: [UInt8](repeating: UInt8(frame), count: animation.bufferSize), frame: Int32(frame))
        }
        return (animation, cache)
    }

    private func webmRenderer(isolated: Bool, _ webm: (animation: LottieAnimation, cache: LottieFileSupplyment)) throws -> RenderContainer {
        isolated ? WebmRenderer(animation: webm.animation, path: "", fileSupplyment: webm.cache) : try XCTUnwrap(webm.animation.initialize())
    }

    private func assertEnd(_ renderer: RenderContainer, at frame: Int32, file: StaticString = #filePath, line: UInt = #line) {
        guard case .end = renderer.renderResult(at: frame, frames: [], previousFrame: nil) else {
            return XCTFail("Expected the end at frame \(frame)", file: file, line: line)
        }
    }

    func testWebmRenderersKeepTheFirstPositiveEndFrameAndCacheItOnce() throws {
        for isolated in [false, true] {
            let webm = try makeWebm()
            webm.cache.markFinished()
            let renderer = try webmRenderer(isolated: isolated, webm)
            let other = try webmRenderer(isolated: isolated, webm)
            func check(end: Int32, cachedEnd: Int32, cachedFps: Int32, line: UInt = #line) {
                XCTAssertEqual(renderer.endFrame, end, "isolated \(isolated)", line: line)
                XCTAssertEqual(webm.cache.endFrame, cachedEnd, "isolated \(isolated)", line: line)
                XCTAssertEqual(webm.cache.fps, cachedFps, "isolated \(isolated)", line: line)
            }
            let fps = Int32(renderer.fps)
            assertEnd(renderer, at: 0)
            check(end: 180, cachedEnd: 0, cachedFps: 24)
            assertEnd(renderer, at: 4)
            check(end: 4, cachedEnd: 4, cachedFps: fps)
            XCTAssertEqual(other.endFrame, 180)

            webm.cache.initialize(fps: 7, startFrame: 0, endFrame: 4)
            for frame: Int32 in [4, 6, 2, 0] {
                assertEnd(renderer, at: frame)
                check(end: 4, cachedEnd: 4, cachedFps: 7)
            }
            webm.cache.initialize(fps: 7, startFrame: 0, endFrame: 9)
            assertEnd(renderer, at: 9)
            check(end: 4, cachedEnd: 9, cachedFps: 7)
            assertEnd(renderer, at: 4)
            check(end: 4, cachedEnd: 4, cachedFps: fps)
        }
    }

    func testWebmRenderersReuseACachedEndAndRestartAfterTheLastFrame() throws {
        for isolated in [false, true] {
            let known = try makeWebm(cachedEnd: 12)
            known.cache.markFinished()
            let cached = try webmRenderer(isolated: isolated, known)
            XCTAssertEqual(cached.endFrame, 12)
            assertEnd(cached, at: 5)
            XCTAssertEqual(cached.endFrame, 12)
            XCTAssertEqual(known.cache.endFrame, 12)
            XCTAssertEqual(known.cache.fps, 24)

            let webm = try makeWebm(frames: 3)
            webm.cache.markFinished()
            let renderer = try webmRenderer(isolated: isolated, webm)
            for _ in 0 ..< 2 {
                for frame: Int32 in 0 ..< 3 {
                    XCTAssertEqual(renderer.render(at: frame, frames: [], previousFrame: nil)?.frame, frame)
                }
                assertEnd(renderer, at: 3)
                XCTAssertEqual(renderer.endFrame, 3)
                XCTAssertEqual(webm.cache.endFrame, 3)
            }
        }
    }

    func testWebmPlaybackLoopsAtTheDetectedEnd() throws {
        let webm = try makeWebm(frames: 3)
        webm.cache.markFinished()
        let looped = expectation(description: "Played two loops")
        var displayed: [Int32] = []
        let context = AnimationPlayerContext(webm.animation, displayFrame: { frame, _ in
            displayed.append(frame.frame)
            if displayed.count == 7 { looped.fulfill() }
        }, release: {}, updateState: { _ in })
        wait(for: [looped], timeout: 4)
        XCTAssertEqual(context.totalFrames, 3)
        XCTAssertEqual(webm.cache.endFrame, 3)
        webm.animation.runOnQueue.sync {
            XCTAssertEqual(Array(displayed.prefix(7)), [0, 1, 2, 0, 1, 2, 0])
        }
    }

    func testFramesDoNotPileUpWhileTheMainThreadIsBusy() throws {
        let webm = try makeWebm(frames: 3), drawn = Atomic(value: 0)
        webm.cache.markFinished()
        let shown = expectation(description: "Goes on afterwards")
        shown.expectedFulfillmentCount = 5
        shown.assertForOverFulfill = false
        let context = AnimationPlayerContext(webm.animation, displayFrame: { _, _ in
            _ = drawn.modify { $0 + 1 }
            lottieDispatchMain { shown.fulfill() }
        }, release: {}, updateState: { _ in })
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThanOrEqual(drawn.with { $0 }, 2)
        wait(for: [shown], timeout: 4)
        withExtendedLifetime(context) {}
    }

    func testWebmExportDistinguishesAStoppedDecoderFromTheLastFrame() throws {
        let webm = try makeWebm()
        for failed in [false, true] {
            var first = true
            let renderer = WebmExportRenderer(animation: webm.animation, reader: .init(fps: 24) {
                guard first else { return failed ? .unavailable : .end }
                first = false
                return .pixels([UInt8](repeating: 0, count: webm.animation.bufferSize), fromCache: false)
            }, fileSupplyment: nil)
            XCTAssertNotNil(renderer.renderWaiting(at: 0, timeout: 1))
            XCTAssertNil(renderer.renderWaiting(at: 1, timeout: 1))
            XCTAssertEqual(renderer.hasTerminalFailure, failed)
            XCTAssertEqual(renderer.endFrame, failed ? 180 : 1)
        }
    }

    func testWebmDecoderEndIsRecordedButWaitingAndFailureAreNot() throws {
        let exported = try makeWebm()
        let export = try webmRenderer(isolated: false, exported)
        assertEnd(export, at: 3)
        XCTAssertEqual(export.endFrame, 3)
        XCTAssertEqual(exported.cache.endFrame, 3)

        let webm = try makeWebm()
        let opening = DispatchSemaphore(value: 0)
        let failed = expectation(description: "Rejected the source")
        let renderer = WebmRenderer(animation: webm.animation, path: "", fileSupplyment: webm.cache, isCancelled: {
            opening.wait()
            return true
        }) { accepted in
            XCTAssertFalse(accepted)
            failed.fulfill()
        }
        guard case .waiting = renderer.renderResult(at: 3, frames: [], previousFrame: nil) else { return XCTFail("Expected to wait") }
        XCTAssertEqual(renderer.endFrame, 180)
        opening.signal()
        wait(for: [failed], timeout: 4)
        guard case .failed = renderer.renderResult(at: 3, frames: [], previousFrame: nil) else { return XCTFail("Expected a failure") }
        XCTAssertEqual(renderer.endFrame, 180)
        XCTAssertEqual(webm.cache.endFrame, 0)
    }
}
