import Foundation
import LoomCore
import PlatformServices
import XCTest
@testable import QrStudioUI

final class QrStudioBackgroundStageTests: XCTestCase {
    private final class Compositor: PlatformCompositor {
        enum Delivery { case registration, commit, deferred }
        let delivery: Delivery
        private(set) var callbacks: [() -> Void] = []
        private(set) var events: [String] = []
        private var commits: [(() -> Void)?] = []

        init(_ delivery: Delivery) { self.delivery = delivery }
        func begin(animated: Bool?) {
            XCTAssertEqual(animated, false)
            events.append("begin")
            commits.append(nil)
        }
        func afterAnimations(_ action: @escaping () -> Void) {
            guard !commits.isEmpty else { XCTFail("Completion outside batch"); return }
            events.append("register")
            callbacks.append(action)
            switch delivery {
            case .registration: action()
            case .commit: commits[commits.count - 1] = action
            case .deferred: break
            }
        }
        func commit() {
            events.append("commit")
            commits.removeLast()?()
        }
        func flush() {}
        func openImplicit() {}
        func beforeCommit(_ body: @escaping () -> Void) {}
    }

    private final class Content: QrStudioBackgroundContent {
        let layer = qrStudioMakeRootLayer(masksToBounds: false)
        let wantsFullFrameRate = false
        private(set) var visibility: [Bool] = []
        private(set) var reveals = 0
        var onVisibility: ((Bool) -> Void)?
        func update(size: CGSize, revealCenter: CGPoint) {}
        func beginReveal(at time: Double) { reveals += 1 }
        func setVisible(_ isVisible: Bool) {
            visibility.append(isVisible)
            onVisibility?(isVisible)
        }
    }

    private final class Factory {
        var items: [Content] = []
        func make(_ backdrop: QrStudioBackdrop) -> QrStudioBackgroundContent {
            let content = Content()
            items.append(content)
            return content
        }
    }

    private func fixture(_ delivery: Compositor.Delivery = .deferred) -> (QrStudioBackgroundStage, Compositor, Factory) {
        let compositor = Compositor(delivery), factory = Factory()
        let stage = QrStudioBackgroundStage(compositor: { compositor })
        stage.makeContent = factory.make
        return (stage, compositor, factory)
    }

    private let size = CGSize(width: 100, height: 100)
    private func update(_ stage: QrStudioBackgroundStage, _ id: Int32, size: CGSize? = nil, animated: Bool = true) {
        stage.update(backdrop: .color(.profile(id: id, center: 0x112233, edge: 0x445566)), size: size ?? self.size, revealCenter: CGPoint(x: 0, y: 0), animated: animated)
    }

    private func assertSettled(_ stage: QrStudioBackgroundStage, on content: Content, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(stage.activeReveals, 0, file: file, line: line)
        XCTAssertFalse(stage.isRevealing, file: file, line: line)
        XCTAssertEqual(stage.layer.sublayers?.count, 1, file: file, line: line)
        XCTAssertTrue(stage.layer.sublayers?.first === content.layer, file: file, line: line)
        XCTAssertNil(content.layer.mask, file: file, line: line)
    }

    private func assertRetired(_ content: Content, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertNil(content.layer.superlayer, file: file, line: line)
        XCTAssertNil(content.layer.mask, file: file, line: line)
        XCTAssertEqual(content.visibility, [true, false], file: file, line: line)
    }

    func testRegistrationCompletionWaitsForInstallAndIgnoresReentrantDuplicates() {
        let compositor = Compositor(.registration)
        var installed = false, cleanups = 0
        qrStudioInstallTransition(using: compositor, install: {
            XCTAssertEqual(cleanups, 0)
            compositor.callbacks[0]()
            XCTAssertEqual(cleanups, 0)
            installed = true
        }, completion: {
            XCTAssertTrue(installed)
            cleanups += 1
            if cleanups == 1 { compositor.callbacks[0]() }
        })
        compositor.callbacks[0]()
        XCTAssertEqual(cleanups, 1)
        XCTAssertEqual(compositor.events, ["begin", "register", "commit"])
    }

    func testEmptyInstallationCanCompleteAtCommit() {
        let compositor = Compositor(.commit)
        var cleanups = 0
        qrStudioInstallTransition(using: compositor, install: {}, completion: { cleanups += 1 })
        XCTAssertEqual(cleanups, 1)
        compositor.callbacks[0]()
        XCTAssertEqual(cleanups, 1)
        XCTAssertEqual(compositor.events, ["begin", "register", "commit"])
    }

    func testRealHeadlessCompositorCompletesAfterInstallation() {
        var events: [String] = []
        qrStudioInstallTransition(using: Platform.headless().compositor, install: { events.append("install") }, completion: { events.append("cleanup") })
        XCTAssertEqual(events, ["install", "cleanup"])
    }

    func testSynchronousStageCompletionLeavesNoMaskOrRing() {
        for delivery in [Compositor.Delivery.registration, .commit] {
            let (stage, compositor, factory) = fixture(delivery)
            update(stage, 1)
            update(stage, 2)
            assertSettled(stage, on: factory.items[1])
            assertRetired(factory.items[0])
            XCTAssertEqual(factory.items[1].reveals, 1)
            compositor.callbacks[0]()
            assertSettled(stage, on: factory.items[1])
        }
    }

    func testFirstShowZeroSizeAndDisabledAnimationDoNotRegisterCompletion() {
        let (stage, compositor, factory) = fixture()
        update(stage, 1)
        assertSettled(stage, on: factory.items[0])
        update(stage, 1)
        XCTAssertEqual(factory.items.count, 1)
        update(stage, 2, size: CGSize(width: 0, height: 100))
        assertSettled(stage, on: factory.items[1])
        update(stage, 3, size: CGSize(width: 100, height: 0))
        assertSettled(stage, on: factory.items[2])
        update(stage, 4, animated: false)
        assertSettled(stage, on: factory.items[3])
        XCTAssertTrue(compositor.callbacks.isEmpty)
        XCTAssertEqual(factory.items.map(\.reveals), [0, 0, 0, 0])
    }

    func testOverlappingStageTransitionsCompleteInEitherOrder() {
        for order in [[0, 1], [1, 0]] {
            let (stage, compositor, factory) = fixture()
            for id in Int32(1)...3 { update(stage, id) }
            XCTAssertEqual(stage.activeReveals, 2)
            XCTAssertNotNil(factory.items[1].layer.mask)
            XCTAssertNotNil(factory.items[2].layer.mask)
            if #available(macOS 10.14, *) { XCTAssertEqual(stage.layer.sublayers?.count, 5) }
            else { XCTAssertEqual(stage.layer.sublayers?.count, 3) }
            compositor.callbacks[order[0]]()
            compositor.callbacks[order[0]]()
            XCTAssertEqual(stage.activeReveals, 1)
            if order[0] == 0 {
                XCTAssertNil(factory.items[1].layer.mask)
                XCTAssertNotNil(factory.items[1].layer.superlayer)
                XCTAssertNotNil(factory.items[2].layer.mask)
            } else {
                XCTAssertNil(factory.items[1].layer.superlayer)
                XCTAssertNil(factory.items[2].layer.mask)
            }
            compositor.callbacks[order[1]]()
            compositor.callbacks[order[1]]()
            assertSettled(stage, on: factory.items[2])
            assertRetired(factory.items[0])
            assertRetired(factory.items[1])
            weak var first = factory.items[0]
            weak var second = factory.items[1]
            factory.items.removeFirst(2)
            XCTAssertNil(first)
            XCTAssertNil(second)
        }
    }

    func testImmediateTransitionInterruptsAnActiveReveal() {
        let (stage, compositor, factory) = fixture()
        update(stage, 1)
        update(stage, 2)
        update(stage, 3, animated: false)
        XCTAssertEqual(stage.activeReveals, 1)
        XCTAssertNil(factory.items[1].layer.superlayer)
        XCTAssertNil(factory.items[2].layer.mask)
        compositor.callbacks[0]()
        compositor.callbacks[0]()
        assertSettled(stage, on: factory.items[2])
        assertRetired(factory.items[1])
    }

    func testSynchronousCleanupCanStartAnotherTransition() {
        let (stage, _, factory) = fixture(.registration)
        update(stage, 1)
        factory.items[0].onVisibility = { [weak stage] visible in
            guard !visible, let stage else { return }
            self.update(stage, 3)
        }
        update(stage, 2)
        XCTAssertEqual(factory.items.count, 3)
        assertSettled(stage, on: factory.items[2])
        assertRetired(factory.items[0])
        assertRetired(factory.items[1])
    }

    func testStageUsesOneAbsoluteStartTime() throws {
        let (stage, compositor, factory) = fixture()
        update(stage, 1)
        let before = LoomTraceClock.uptime()
        XCTAssertGreaterThan(before, 1)
        update(stage, 2)
        let after = LoomTraceClock.uptime()
        let mask = try XCTUnwrap(factory.items[1].layer.mask)
        let key: String
        if #available(macOS 10.14, *) { key = "reveal.endPoint" }
        else { key = "reveal.bounds" }
        let animation = try XCTUnwrap(mask.animation(forKey: key))
        XCTAssertGreaterThanOrEqual(animation.beginTime, mask.convertTime(before, from: nil) - 0.0001)
        XCTAssertLessThanOrEqual(animation.beginTime, mask.convertTime(after, from: nil) + 0.0001)
        if #available(macOS 10.14, *) {
            let ring = try XCTUnwrap(stage.layer.sublayers?.first { $0 !== factory.items[0].layer && $0 !== factory.items[1].layer })
            let ringAnimation = try XCTUnwrap(ring.animation(forKey: key))
            XCTAssertEqual(ringAnimation.beginTime, animation.beginTime, accuracy: 0.0001)
        }
        compositor.callbacks[0]()
        assertSettled(stage, on: factory.items[1])
    }

    func testStageResolvesTheCompositorWhileARevealIsPending() {
        let first = Compositor(.deferred), second = Compositor(.registration), factory = Factory()
        var current = first
        let stage = QrStudioBackgroundStage(compositor: { current })
        stage.makeContent = factory.make
        update(stage, 1)
        update(stage, 2)
        XCTAssertEqual(first.callbacks.count, 1)
        XCTAssertEqual(stage.activeReveals, 1)
        XCTAssertNotNil(factory.items[1].layer.mask)

        current = second
        update(stage, 3)
        XCTAssertEqual(first.callbacks.count, 1)
        XCTAssertEqual(second.callbacks.count, 1)
        XCTAssertEqual(stage.activeReveals, 1)
        XCTAssertNil(factory.items[0].layer.superlayer)
        XCTAssertNil(factory.items[1].layer.superlayer)
        XCTAssertNotNil(factory.items[1].layer.mask)
        XCTAssertNil(factory.items[2].layer.mask)
        XCTAssertTrue(factory.items[2].layer.superlayer === stage.layer)
        second.callbacks[0]()
        XCTAssertEqual(stage.activeReveals, 1)

        first.callbacks[0]()
        first.callbacks[0]()
        assertSettled(stage, on: factory.items[2])
        assertRetired(factory.items[0])
        assertRetired(factory.items[1])
    }

    func testDeferredCompletionDoesNotRetainTheStage() throws {
        let compositor = Compositor(.deferred), factory = Factory()
        var stage: QrStudioBackgroundStage? = QrStudioBackgroundStage(compositor: { compositor })
        stage?.makeContent = factory.make
        do {
            let live = try XCTUnwrap(stage)
            update(live, 1)
            update(live, 2)
        }
        XCTAssertNotNil(factory.items[1].layer.mask)
        weak var reference = stage
        stage = nil
        XCTAssertNil(reference)
        compositor.callbacks[0]()
        XCTAssertNil(factory.items[1].layer.mask)
    }

    func testCachedRevealDiscKeepsTheOriginalAlphaProfile() throws {
        let image = try XCTUnwrap(qrStudioRevealDiscImage)
        XCTAssertTrue(qrStudioRevealDiscImage === image)
        guard image.width == 128, image.height == 128, image.bitsPerPixel == 32, image.bitsPerComponent == 8,
              image.alphaInfo == .premultipliedFirst, image.bitmapInfo.intersection(.byteOrderMask) == .byteOrder32Little else {
            XCTFail("Unexpected reveal disc bitmap format")
            return
        }
        let pixels = try XCTUnwrap(image.dataProvider?.data) as Data
        guard image.bytesPerRow >= 512, pixels.count >= image.bytesPerRow * 128 else { XCTFail("Incomplete bitmap"); return }
        for (x, y) in [(64, 64), (109, 64), (119, 64), (64, 119), (8, 64), (127, 64), (0, 0)] {
            let radius = hypot(Double(x) + 0.5 - 64, Double(y) + 0.5 - 64) / 64
            let alpha = 1 - min(1, max(0, (radius - 0.72) / 0.28))
            let actual = Int(pixels[y * image.bytesPerRow + x * 4 + 3])
            XCTAssertLessThanOrEqual(abs(actual - Int((alpha * 255).rounded())), 3, "\(x),\(y)")
        }
    }
}
