import MediaDecodeXPC
import Colors
import PlatformServices
import XCTest
import Foundation
import SwiftSignalKit
import TelegramCore
@testable import LottiePlayer

private func timingFrame(key: LottieAnimationEntryKey, frame: Int32, fps: Int) -> RenderedPixelFrame {
    RenderedPixelFrame(key: key, frame: frame, fps: fps, size: key.size, pixels: [], backingScale: 1)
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
        XCTAssertTrue(lottieShouldMarkCacheFinished(playPolicy: .loop))
        XCTAssertFalse(lottieShouldMarkCacheFinished(playPolicy: .toEnd(from: 10)))
        XCTAssertFalse(lottieShouldMarkCacheFinished(playPolicy: .loopAt(firstStart: nil, range: 5 ... 10)))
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
        XCTAssertNil(RenderedPixelFrame(key: zeroKey, frame: 0, fps: 30, size: .zero, pixels: [], backingScale: 2).image)
        let shortKey = LottieAnimationEntryKey(key: .bundle("short"), size: CGSize(width: 16, height: 16))
        XCTAssertNil(RenderedPixelFrame(key: shortKey, frame: 0, fps: 30, size: shortKey.size, pixels: [1, 2, 3], backingScale: 2).image)
    }

    func testRenderedPixelFramesKeepMirrorAndReuseSemantics() {
        let size = CGSize(width: 2, height: 1)
        let key = LottieAnimationEntryKey(key: .bundle("mirrored"), size: size, backingScale: 1, mirror: true)
        let pixels: [UInt8] = [1, 2, 3, 255, 4, 5, 6, 255] + [UInt8](repeating: 0, count: 56)
        let rendered = RenderedPixelFrame(key: key, frame: 1, fps: 30, size: size, pixels: pixels, backingScale: 1)
        let cached = RenderedPixelFrame(key: key, frame: 2, fps: 30, size: size, pixels: pixels, backingScale: 1, fromCache: true)
        let reuse = RenderedPixelFrame(reusing: rendered, frame: 3)
        XCTAssertFalse(rendered.isValueEqual(to: cached))
        XCTAssertFalse(rendered.fromCache)
        XCTAssertTrue(cached.fromCache && reuse.fromCache)
        XCTAssertEqual(reuse.frame, 3)
        XCTAssertEqual(reuse.key, key)
        XCTAssertEqual(rendered.duration, 1.0 / 30.0)
        XCTAssertNotNil(rendered.image)
        XCTAssertTrue(reuse.image === rendered.image)
    }

    private final class MockWebmSource: FrameSourceProviding {
        private let lock = NSLock()
        private var sinks: [FrameSourceSink] = []
        let totalFrames: Int
        let initialFrames: Int?
        var failAfter: Int?
        var openCalls: [String] = []
        var parkedKeys: [String] = []
        var closedKeys: [String] = []
        var cachedFlags: [Bool] = []
        var lastDescriptor: FrameSourceDescriptor?

        init(totalFrames: Int, initialFrames: Int? = nil, failAfter: Int? = nil) {
            (self.totalFrames, self.initialFrames, self.failAfter) = (totalFrames, initialFrames, failAfter)
        }

        func register(_ descriptor: FrameSourceDescriptor, load: @escaping FrameSourceLoader) -> FrameSourceRegistration? {
            lock.withLock { lastDescriptor = descriptor }
            return FrameSourceRegistration(key: "\(descriptor.kind.rawValue)-\(descriptor.contentId)-\(descriptor.mirror)-\(descriptor.keyPathColors.count)") {}
        }
        func resolve(_: String, _: @escaping (String) -> FrameSourceResolved?) {}
        func attach(_ sink: FrameSourceSink?) {
            lock.withLock {
                guard let sink else { return sinks.removeAll() }
                if !sinks.contains(where: { $0 === sink }) { sinks.append(sink) }
            }
        }
        func open(_ key: String) {
            let recipients = lock.withLock { () -> [FrameSourceSink] in
                openCalls.append(key)
                return sinks
            }
            let info = FrameSourceInfo(width: 16, height: 16, frames: initialFrames, rate: 24, tintable: false)
            recipients.forEach { $0.opened(key, info: info) }
        }
        func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32) {
            frames(request, key: key, first: first, count: count, step: step, width: width, height: height, cache: false)
        }
        func frames(_ request: UInt64, key: String, first: Int, count: Int, step: Int, width: Int32, height: Int32, cache: Bool) {
            let recipients = lock.withLock { () -> [FrameSourceSink] in
                cachedFlags.append(cache)
                return sinks
            }
            if let failAfter, first >= failAfter {
                recipients.forEach { $0.framesFailed(request, reason: .loadFailed) }
                return
            }
            guard first < totalFrames else {
                recipients.forEach { $0.framesFailed(request, reason: .invalidRequest) }
                return
            }
            let rowBytes = Int(width) * 4
            let bytes = Data((0 ..< count).flatMap { Data(repeating: UInt8(truncatingIfNeeded: first + $0 * step + 1), count: rowBytes * Int(height)) })
            recipients.forEach { $0.frames(request, pixels: FrameSourcePixels(rowBytes: rowBytes, bytes: bytes, isLast: first + (count - 1) * step + 1 >= totalFrames)) }
        }
        func park(_ key: String) { lock.withLock { parkedKeys.append(key) } }
        func close(_ key: String) { lock.withLock { closedKeys.append(key) } }
    }

    private func makeWebmAnimation(id: String = UUID().uuidString) throws -> LottieAnimation {
        let directory = NSTemporaryDirectory() + "webm-end-\(id)/"
        try FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(atPath: directory) }
        let path = directory + "sample.webm"
        try Data([0x1A, 0x45, 0xDF, 0xA3]).write(to: URL(fileURLWithPath: path))
        let key = LottieAnimationEntryKey(key: .bundle("webm-\(id)"), size: CGSize(width: 16, height: 16), backingScale: 1)
        return LottieAnimation(compressed: Data(path.utf8), key: key, type: .webm, cachePurpose: .temporaryLZ4(.chat))
    }

    private func assertEnd(_ renderer: RenderContainer, at frame: Int32, file: StaticString = #filePath, line: UInt = #line) {
        guard case .end = renderer.renderResult(at: frame, frames: [], previousFrame: nil) else {
            return XCTFail("Expected .end at frame \(frame)", file: file, line: line)
        }
    }

    func testWebmFrameSourceRendererDiscoversEndLoopsAndDistinguishesFailure() throws {
        let previousSource = FrameSource.shared
        let mock = MockWebmSource(totalFrames: 3)
        FrameSource.install(mock)
        defer { FrameSource.install(previousSource) }
        let animation = try makeWebmAnimation()
        let failAnim = try makeWebmAnimation()
        let done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            defer { done.signal() }
            guard let active = animation.initialize() else { return XCTFail("Expected WebM renderer") }
            XCTAssertEqual(mock.lastDescriptor?.kind, .videoWebm)
            XCTAssertEqual(active.fps, 24)
            XCTAssertEqual(active.endFrame, 180)
            for _ in 0 ..< 2 {
                for frame: Int32 in 0 ..< 3 {
                    XCTAssertEqual(active.render(at: frame, frames: [], previousFrame: nil)?.frame, frame)
                }
                self.assertEnd(active, at: 3)
                XCTAssertEqual(active.endFrame, 3)
            }
            active.markFinished()
            XCTAssertEqual(mock.parkedKeys.count, 1)

            let failing = MockWebmSource(totalFrames: 4, failAfter: 1)
            FrameSource.install(failing)
            guard let bad = failAnim.initialize() else { return XCTFail("Expected failing WebM renderer") }
            XCTAssertNotNil(bad.renderWaiting(at: 0, timeout: 1))
            XCTAssertNil(bad.renderWaiting(at: 1, timeout: 1))
            XCTAssertTrue(bad.hasTerminalFailure)
            XCTAssertEqual(bad.endFrame, 180)
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
    }

    func testWebmPlaybackLoopsAtTheDetectedEndAndDoesNotPileUpOnBusyMainThread() throws {
        let previousSource = FrameSource.shared
        let mock = MockWebmSource(totalFrames: 3)
        FrameSource.install(mock)
        defer { FrameSource.install(previousSource) }
        let animation = try makeWebmAnimation()
        let looped = expectation(description: "Played two loops")
        var displayed: [Int32] = []
        let context = AnimationPlayerContext(animation, displayFrame: { frame, _ in
            displayed.append(frame.frame)
            if displayed.count == 7 { looped.fulfill() }
        }, release: {}, updateState: { _ in })
        wait(for: [looped], timeout: 4)
        XCTAssertEqual(context.totalFrames, 3)
        animation.runOnQueue.sync { XCTAssertEqual(Array(displayed.prefix(7)), [0, 1, 2, 0, 1, 2, 0]) }

        let busyAnim = try makeWebmAnimation(), drawn = Atomic(value: 0)
        let shown = expectation(description: "Goes on afterwards")
        shown.expectedFulfillmentCount = 5
        shown.assertForOverFulfill = false
        let busyContext = AnimationPlayerContext(busyAnim, displayFrame: { _, _ in
            _ = drawn.modify { $0 + 1 }
            lottieDispatchMain { shown.fulfill() }
        }, release: {}, updateState: { _ in })
        Thread.sleep(forTimeInterval: 1)
        XCTAssertLessThanOrEqual(drawn.with { $0 }, 2)
        wait(for: [shown], timeout: 4)
        withExtendedLifetime(busyContext) {}
    }

    func testFrameSourceHundredIdenticalEmojiOpenOnceAndPreserveBehavior() throws {
        let previousSource = FrameSource.shared
        let previousRenderer = makeLottieRenderer
        let mock = MockWebmSource(totalFrames: 4, initialFrames: 4)
        defer {
            FrameSource.install(previousSource)
            makeLottieRenderer = previousRenderer
        }
        FrameSource.install(mock)
        makeLottieRenderer = nil
        let key = LottieAnimationEntryKey(key: .media(EngineMedia.Id(namespace: 0, id: 999)), size: CGSize(width: 16, height: 16), backingScale: 1, mirror: true)
        let makeAnim = { LottieAnimation(compressed: Data([1, 2, 3]), key: key, cachePurpose: .temporaryLZ4(.chat), playPolicy: .once, maximumFps: 30) }
        XCTAssertNil(makeAnim().initialize())
        let done = DispatchSemaphore(value: 0)
        var items: [RenderContainer] = []
        var rendered: RenderedFrame?
        DispatchQueue.global().async {
            items = (0 ..< 100).compactMap { _ in makeAnim().initialize() }
            rendered = items.first?.render(at: 0, frames: [], previousFrame: nil)
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 5), .success)
        XCTAssertEqual([items.count, Set(mock.openCalls).count], [100, 1])
        let first = try XCTUnwrap(rendered)
        XCTAssertTrue(mock.lastDescriptor?.mirror == true && first.frame == 0 && first.image != nil && mock.cachedFlags.contains(true))
        items[0].markFinished()
        items.removeAll()
        XCTAssertEqual([mock.parkedKeys.count, mock.closedKeys.count], [1, 100])
    }

    func testLottieRemoteHooksInstallOpensWebmAndWebpThroughFrameSource() throws {
        let prev = (Platform.current, FrameSource.shared, makeLottieRenderer)
        defer {
            Platform.install(prev.0)
            FrameSource.install(prev.1)
            makeLottieRenderer = prev.2
        }
        func enc(_ r: MediaDecodeReply, _ b: MediaPlaneBuffer? = nil) -> Data {
            #if canImport(MacVideoPixels)
            return r.data
            #else
            return MediaDecodeFrames.message(r, b).data
            #endif
        }
        let helpers = HeadlessIsolatedHelpers(), lock = NSLock()
        var opens = 0, reads = 0, imgs = 0
        helpers.handle(IsolatedHelper.mediaDecode.name) { req, ans in
            switch MediaDecodeCommand.Kind(req.operation) {
            case .open:
                lock.withLock { opens += 1 }
                ans(.reply(enc(MediaDecodeReply(.opened, info: [4, 4, 0, 0, 30, 1, 0, Int64(bitPattern: 1.0.bitPattern)] + Array(repeating: 0, count: 8)))))
            case .read:
                let first = lock.withLock { () -> Bool in
                    reads += 1
                    return reads == 1
                }
                #if !canImport(MacVideoPixels)
                if first, let buf = MediaPlaneBuffer(format: .bgra, width: 4, height: 4, bytes: [UInt8](repeating: 0xCC, count: 64)) {
                    return ans(.reply(enc(MediaDecodeReply(.frame, values: [0, 33, 1000, 1, 0, 0, 0, 0, 0]), buf)))
                }
                #endif
                ans(.reply(enc(MediaDecodeReply(.ended))))
            case .some: ans(.reply(enc(MediaDecodeReply(.done))))
            case .none: ans(.failure(.malformedInput))
            }
        }
        helpers.handle(IsolatedHelper.imageDecode.name) { _, ans in
            lock.withLock { imgs += 1 }
            var h = IsolatedWriter()
            for v: Int64 in [2, 2, 1, 1, 2, 2, 8] { h.put(v) }
            h.put(false)
            for v: UInt8 in [0, 0, 0, 0, 4] { h.put(v) }
            h.put(UInt32(0))
            ans(.message(IsolatedMessage(head: h.data, bulk: Data(repeating: 0xAA, count: 16))))
        }
        Platform.install(Platform.headless(isolatedHelpers: helpers))
        FrameSource.install(nil)
        LottieRemoteHooks.install()
        XCTAssertNotNil(FrameSource.shared)
        let webp = Data([0x52, 0x49, 0x46, 0x46, 0x10, 0, 0, 0, 0x57, 0x45, 0x42, 0x50, 0x56, 0x50, 0x38, 0x4C])
        let webmURL = FileManager.default.temporaryDirectory.appendingPathComponent("hooks-\(UUID().uuidString).webm")
        try Data([0x1A, 0x45, 0xDF, 0xA3, 1, 0, 0, 0, 0x42, 0x82, 0x84, 0x77, 0x65, 0x62, 0x6D]).write(to: webmURL)
        defer { try? FileManager.default.removeItem(at: webmURL) }
        let done = DispatchSemaphore(value: 0)
        var fWebp: RenderedFrame?, fWebm: RenderedFrame?
        DispatchQueue.global().async {
            fWebp = LottieAnimation(compressed: webp, key: LottieAnimationEntryKey(key: .bundle("hooks-webp"), size: CGSize(width: 2, height: 2), backingScale: 1), type: .webp, cachePurpose: .none).initialize()?.render(at: 0, frames: [], previousFrame: nil)
            fWebm = LottieAnimation(compressed: Data(webmURL.path.utf8), key: LottieAnimationEntryKey(key: .bundle("hooks-webm"), size: CGSize(width: 4, height: 4), backingScale: 1), type: .webm, cachePurpose: .none).initialize()?.render(at: 0, frames: [], previousFrame: nil)
            done.signal()
        }
        XCTAssertEqual(done.wait(timeout: .now() + 10), .success)
        XCTAssertTrue(lock.withLock { imgs > 0 && opens > 0 })
        XCTAssertNotNil(fWebp?.image)
        #if !canImport(MacVideoPixels)
        XCTAssertNotNil(fWebm?.image)
        #endif
    }
}
