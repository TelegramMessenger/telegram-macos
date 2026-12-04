import AppKit
import LoomCore
import XCTest
@testable import LoomUI
import LoomTelegram
import LoomCompiler

final class ChatInputSendAnimationTests: XCTestCase {
    private func mount(shown: Bool) throws -> LoomView {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.send.loomb")
        let document = try Document(data: try LoomScreenBuild.binary(at: url, profile: .telegram))
        return LoomView(document: document, initialState: [
            "s": .record([
                "icon": .string("chatSend:send:1"), "key": .string("send"),
                "iconX": .double(9), "iconY": .double(5.5), "iconW": .double(22), "iconH": .double(21),
                "hidden": .bool(false), "morph": .bool(false), "sparkles": .bool(false), "twinkle": .bool(true),
                "spark": .string("white"), "w": .double(40), "h": .double(32),
            ]),
            "capsule": .record(["visible": .bool(true), "fill": .string("accent"), "pressedFill": .string("accent"), "radius": .double(16)]),
            "shown": .bool(shown),
        ], frame: NSRect(x: 0, y: 0, width: 40, height: 32), trust: .app)
    }

    private func layer(_ id: String, in view: LoomView) throws -> CALayer {
        try XCTUnwrap(view.element(id: id)?.renderObject as? CALayer)
    }

    func testShowStartsFieldAnimationAndFlightInOneFlush() throws {
        let view = try mount(shown: false)
        let field = try layer("field", in: view)
        let blur = try layer("fieldBlur", in: view)
        XCTAssertEqual(field.transform.m11, 0.1, accuracy: 0.001)
        XCTAssertEqual(LoomBlur.radius(blur), 6)
        XCTAssertNil(field.animation(forKey: "transform"))
        XCTAssertNil(blur.animation(forKey: LoomBlur.animationKey))

        let flight = Value.record([
            "since": .double(CACurrentMediaTime()), "x": .list([.double(-22), .double(0)]), "y": .list([.double(18), .double(0)]),
            "o": .list([.double(1), .double(1)]), "t": .list([.double(0), .double(1)]), "d": .double(0.4),
        ])
        let flushes = view.runtime.stats.flushes
        XCTAssertTrue(view.handle("show", [.bool(true), flight]))
        XCTAssertEqual(view.runtime.stats.flushes, flushes + 1)
        XCTAssertEqual(view.runtime.value(of: "shown"), .bool(true))
        XCTAssertEqual(view.runtime.value(of: "flight"), flight)

        let spring = try XCTUnwrap(field.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual(spring.keyPath, "transform")
        XCTAssertEqual(spring.mass, 1)
        XCTAssertEqual(spring.stiffness, 555.027, accuracy: 0.001)
        XCTAssertEqual(spring.damping, 47.118, accuracy: 0.001)
        let start = try XCTUnwrap(spring.fromValue as? NSValue).caTransform3DValue
        XCTAssertEqual(start.m11, 0.1, accuracy: 0.001)
        XCTAssertEqual(field.transform.m11, 1)

        let blurAnimation = try XCTUnwrap(blur.animation(forKey: LoomBlur.animationKey) as? CABasicAnimation)
        XCTAssertEqual(blurAnimation.keyPath, LoomBlur.keyPath)
        XCTAssertEqual((blurAnimation.fromValue as? NSNumber)?.doubleValue, 6)
        XCTAssertEqual((blurAnimation.toValue as? NSNumber)?.doubleValue, 0)
        XCTAssertEqual(blurAnimation.duration, 0.15, accuracy: 0.001)
        XCTAssertEqual(blurAnimation.timingFunction, CAMediaTimingFunction(name: .easeOut))

        let icon = try layer("icon.send", in: view)
        let flightAnimation = try XCTUnwrap(icon.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertEqual(flightAnimation.values?.compactMap { ($0 as? NSNumber)?.doubleValue }, [-22, 0])
        XCTAssertEqual(flightAnimation.duration, 0.4, accuracy: 0.001)
    }

    func testShownMountHasNoFieldAnimations() throws {
        let view = try mount(shown: true)
        let field = try layer("field", in: view)
        let blur = try layer("fieldBlur", in: view)
        XCTAssertEqual(field.transform.m11, 1)
        XCTAssertEqual(LoomBlur.radius(blur), 0)
        XCTAssertTrue(field.animationKeys()?.isEmpty ?? true)
        XCTAssertTrue(blur.animationKeys()?.isEmpty ?? true)
    }
}
