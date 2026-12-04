import AppKit
import LoomCore
import LoomTelegram
@_spi(LoomTools) import LoomUI
import XCTest
import LoomCompiler

final class StoryViewerOverlayMotionTests: XCTestCase {
    private final class OverlayView: NSView {
        override var isFlipped: Bool { true }
    }

    private final class Overlay: LoomNativeMotionControl {
        let view: NSView = OverlayView()
        let backingScale: CGFloat?

        init(backingScale: CGFloat?) {
            self.backingScale = backingScale
            view.wantsLayer = true
        }

        var appearanceSpringPivot: CGPoint? {
            guard let backingScale else { return nil }
            return CGPoint(
                x: floor(view.bounds.width * backingScale / 2) / backingScale,
                y: floor(view.bounds.height * backingScale / 2) / backingScale
            )
        }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

        func move(to frame: CGRect, curve: LoomCurve?) {
            view.frame = frame
        }
    }

    func testReplyReactionsSpringInAndFadeOutAtOneX() throws {
        try checkReplyReactionMotion(backingScale: 1, expectedPivotX: 168)
    }

    func testReplyReactionsSpringInAndFadeOutAtTwoX() throws {
        try checkReplyReactionMotion(backingScale: 2, expectedPivotX: 168.5)
    }

    func testDefaultSpringUsesGeometricCenter() throws {
        try checkReplyReactionMotion(backingScale: nil, expectedPivotX: 168.5)
    }

    private func checkReplyReactionMotion(backingScale: CGFloat?, expectedPivotX: CGFloat) throws {
        let packages = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let resource = packages.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewer.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: resource, profile: .telegram))
        let overlay = Overlay(backingScale: backingScale)
        var activeOverlay = overlay
        var context = LoomUIContext(theme: .dark, localize: { $0 })
        context.libraries = LoomTelegramLibraries.registry()
        var data: LoomRecord = [
            "viewportWidth": .int(900),
            "viewportHeight": .int(700),
            "storyBottom": .int(610),
            "reactionsWidth": .int(337),
            "reactionsHeight": .int(60),
        ]
        let view = LoomView(
            document: document,
            context: context,
            initialState: ["data": .record(data)],
            frame: NSRect(x: 0, y: 0, width: 900, height: 700),
            media: { element, _ in element.style.image == "storyViewer:reactions" ? activeOverlay : nil },
            trust: .app,
            startsSources: false
        )
        if let backingScale { view.setDeveloperRasterScale(backingScale) }
        view.updateNow()
        XCTAssertNil(overlay.view.superview)

        data["hasReactions"] = .bool(true)
        view.runtime.set("data", .record(data))
        view.updateNow()
        let element = try XCTUnwrap(view.element(id: "reactionsOverlay"))
        XCTAssertTrue(view.nativeView(for: element) === overlay.view)
        XCTAssertEqual(overlay.view.frame, NSRect(x: 281.5, y: 565, width: 337, height: 60))
        let layer = try XCTUnwrap(overlay.view.layer)
        let spring = try XCTUnwrap(layer.animation(forKey: "loom.appear") as? CASpringAnimation)
        XCTAssertEqual(spring.mass, 5)
        XCTAssertEqual(spring.stiffness, 900)
        XCTAssertEqual(spring.damping, 88)
        XCTAssertEqual(spring.initialVelocity, 0)
        XCTAssertEqual(spring.duration / Double(spring.speed), 0.2, accuracy: 0.0001)
        let from = try XCTUnwrap((spring.fromValue as? NSValue)?.caTransform3DValue)
        let to = try XCTUnwrap((spring.toValue as? NSValue)?.caTransform3DValue)
        let centerX = expectedPivotX - layer.bounds.width * layer.anchorPoint.x
        let centerY = layer.bounds.height * (0.5 - layer.anchorPoint.y)
        XCTAssertEqual(from.m11, 0.1, accuracy: 0.0001)
        XCTAssertEqual(from.m22, 0.1, accuracy: 0.0001)
        XCTAssertEqual(from.m11 * centerX + from.m41, centerX, accuracy: 0.0001)
        XCTAssertEqual(from.m22 * centerY + from.m42, centerY, accuracy: 0.0001)
        XCTAssertTrue(CATransform3DIsIdentity(to))
        let appearance = try XCTUnwrap(layer.animation(forKey: "loom.appearOpacity") as? CABasicAnimation)
        XCTAssertEqual((appearance.fromValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual((appearance.toValue as? NSNumber)?.doubleValue, 1)
        checkFade(appearance)

        data["storyBottom"] = .int(580)
        view.runtime.set("data", .record(data))
        view.updateNow()
        XCTAssertEqual(overlay.view.frame.origin.y, 535)
        XCTAssertNil(layer.animation(forKey: "position"))
        XCTAssertNil(layer.animation(forKey: "bounds"))

        data["hasReactions"] = .bool(false)
        view.runtime.set("data", .record(data))
        view.updateNow()
        XCTAssertNil(view.element(id: "reactionsOverlay"))
        XCTAssertTrue(overlay.view.superview === view)
        let dismissal = try XCTUnwrap(layer.animation(forKey: "loom.retire") as? CABasicAnimation)
        XCTAssertEqual((dismissal.toValue as? NSNumber)?.doubleValue, 0)
        XCTAssertNil(layer.animation(forKey: "loom.retireScale"))
        checkFade(dismissal)

        let reopened = Overlay(backingScale: backingScale)
        activeOverlay = reopened
        data["hasReactions"] = .bool(true)
        view.runtime.set("data", .record(data))
        view.updateNow()
        XCTAssertTrue(reopened.view.superview === view)
        XCTAssertNotNil(reopened.view.layer?.animation(forKey: "loom.appear"))
        let deadline = Date().addingTimeInterval(5)
        while overlay.view.superview != nil && Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        XCTAssertNil(overlay.view.superview)
        XCTAssertTrue(reopened.view.superview === view)
    }

    private func checkFade(_ animation: CABasicAnimation) {
        XCTAssertEqual(animation.duration, 0.2, accuracy: 0.0001)
        let easeOut = CAMediaTimingFunction(name: .easeOut)
        for index in 0..<4 {
            var expected: [Float] = [0, 0]
            var actual: [Float] = [0, 0]
            easeOut.getControlPoint(at: index, values: &expected)
            animation.timingFunction?.getControlPoint(at: index, values: &actual)
            XCTAssertEqual(actual, expected)
        }
    }
}
