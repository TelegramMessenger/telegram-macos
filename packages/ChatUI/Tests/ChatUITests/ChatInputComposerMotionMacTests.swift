import AppKit
import LoomCore
import LoomUI
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

final class ChatInputComposerMotionMacTests: XCTestCase {
    func testTypingErasingAndRetypingKeepTheComposerMotionInPlace() throws {
        let scene = try ComposerMotionScene(), document = scene.document, sendPrefix = scene.sendPrefix, btnPrefix = scene.buttonsPrefix
        let layer: (String) -> CALayer? = { document.view.element(id: $0)?.renderObject as? CALayer }
        XCTAssertNil(layer(sendPrefix + "field"))
        let box = try XCTUnwrap(layer(sendPrefix + "box")), emoji = try XCTUnwrap(layer(btnPrefix + "fade.entertainments")), gift = try XCTUnwrap(layer(btnPrefix + "fade.gift"))
        let emojiPos = emoji.position, giftPos = gift.position

        scene.update(inField: true, animated: true); XCTAssertTrue(layer(sendPrefix + "box") === box)
        let move = try XCTUnwrap(box.animation(forKey: "position") as? CABasicAnimation), timing = try XCTUnwrap(move.timingFunction)
        XCTAssertTrue((move.fromValue as? NSValue)?.pointValue.x == box.position.x - 8 && move.duration == 0.5 && box.animation(forKey: "bounds") != nil)
        var cp: [Float] = [0, 0]; timing.getControlPoint(at: 1, values: &cp); XCTAssertEqual(cp, [0.35, 1.35]); timing.getControlPoint(at: 2, values: &cp); XCTAssertEqual(cp, [0.5, 1])
        let field = try XCTUnwrap(layer(sendPrefix + "field")), scale = try XCTUnwrap(field.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertTrue((scale.fromValue as? NSValue)?.caTransform3DValue.m11 == 0.1 && [scale.mass, scale.stiffness, scale.damping] == [1, 555.027, 47.118])
        let blur = try XCTUnwrap(layer(sendPrefix + "fieldBlur")?.animation(forKey: "loom.blur") as? CABasicAnimation)
        let flight = try XCTUnwrap(layer(sendPrefix + "icon.send")?.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertTrue(blur.fromValue as? Double == 6 && blur.toValue as? Double == 0 && (flight.values?.first as? NSNumber)?.doubleValue == -22)
        XCTAssertTrue(layer(btnPrefix + "clip")?.animation(forKey: "bounds") != nil && gift.animation(forKey: "opacity") != nil && layer(btnPrefix + "spring.gift")?.animation(forKey: "transform") != nil)

        scene.update(inField: false, animated: true); scene.assertVoiceInteractive()
        XCTAssertTrue(box.animation(forKey: "position")?.duration == 0.22 && document.view.element(id: sendPrefix + "send")?.style.hidden == false && layer(sendPrefix + "field") === field)
        scene.update(inField: true, animated: true); XCTAssertTrue(layer(sendPrefix + "field") === field)
        try scene.tapSend()
        XCTAssertTrue(scene.taps == 1 && layer(btnPrefix + "fade.entertainments") === emoji && layer(btnPrefix + "fade.gift") === gift && emoji.position == emojiPos && gift.position == giftPos && emoji.animation(forKey: "position") == nil && gift.animation(forKey: "position") == nil)
    }
}
