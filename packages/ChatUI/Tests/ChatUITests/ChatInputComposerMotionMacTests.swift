import AppKit
import LoomCore
@testable import LoomUI
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

extension LoomMacPageView {
    func advanceMotion(by delta: TimeInterval) {
        if !frameClock.driven { frameClock.drive(period: 1 / 60, from: CACurrentMediaTime()) }
        frameClock.advanceManual(to: frameClock.frameTarget + delta)
        updateNow()
    }
}

final class ChatInputComposerMotionMacTests: XCTestCase {
    func testTypingErasingAndRetypingKeepTheComposerMotionInPlace() throws {
        let scene = try ComposerMotionScene(), document = scene.document, sendPrefix = scene.send.prefix, btnPrefix = scene.buttons.prefix
        let view = document.view, page = try XCTUnwrap(view as? LoomMacPageView), layer = view.attachmentLayer(id:)
        let boxID = sendPrefix + "box", fieldID = sendPrefix + "field", giftID = btnPrefix + "fade.gift", emojiID = btnPrefix + "fade.entertainments"
        page.advanceMotion(by: 0); XCTAssertNil(layer(fieldID))
        let original = try XCTUnwrap(view.element(withId: boxID)?.renderObject as? LoomRowReference)
        let emoji = try XCTUnwrap(layer(emojiID)), gift = try XCTUnwrap(layer(giftID))
        let emojiPos = emoji.position, giftPos = gift.position, update = view.onUpdate
        var frames: [CGRect] = []
        view.onUpdate = { [unowned view] in update?($0); if let frame = view.pageRect(id: boxID) { frames.append(frame) } }
        scene.update(inField: true, animated: true); view.onUpdate = update
        let box = try XCTUnwrap(view.element(withId: boxID))
        XCTAssertEqual(try XCTUnwrap(box.renderObject as? LoomRowReference).handle.last, original.handle.last)
        XCTAssertEqual(frames.suffix(2).map { [$0.midX, $0.width] }, [[569 - 8, 40], [569, 50]]); XCTAssertEqual(box.style.animation, 0.5)
        XCTAssertEqual(box.style.animationCurve?.kind, .bezier(0.35, 1.35, 0.5, 1))
        let field = try XCTUnwrap(layer(fieldID)), clip = try XCTUnwrap(layer(btnPrefix + "clip"))
        XCTAssertEqual(field.transform.m11, 0.1)
        XCTAssertEqual(view.element(withId: fieldID)?.style.animationCurve?.kind, .spring(mass: 1, stiffness: 555.027, damping: 47.118, springDuration: 0))
        func blur() throws -> CGFloat { LoomBlur.radius(try XCTUnwrap(layer(sendPrefix + "fieldBlur"))) }
        let flight = try XCTUnwrap(layer(sendPrefix + "icon.send")?.animation(forKey: "transform.translation.x") as? CAKeyframeAnimation)
        XCTAssertEqual((flight.values?.first as? NSNumber)?.doubleValue, -22)
        XCTAssertEqual(try blur(), 6); XCTAssertEqual(clip.bounds.width, 476)
        page.advanceMotion(by: 0.1)
        let spring = try XCTUnwrap(layer(btnPrefix + "spring.gift")), fade = try XCTUnwrap(layer(giftID))
        XCTAssertTrue(clip.bounds.width > 476 && clip.bounds.width < 526 && fade.opacity > 0 && fade.opacity < 1 && spring.transform.m11 > 0 && spring.transform.m11 < 1)
        let radius = try blur(); XCTAssertTrue(field.transform.m11 > 0.1 && field.transform.m11 < 1 && radius > 0 && radius < 6)
        page.advanceMotion(by: 0.06); XCTAssertEqual(try blur(), 0)
        scene.update(inField: false, animated: true); scene.assertVoiceInteractive()
        XCTAssertTrue(view.element(withId: boxID)?.style.animation == 0.22 && view.element(withId: sendPrefix + "send")?.style.hidden == false && layer(fieldID) === field)
        scene.update(inField: true, animated: true); XCTAssertTrue(layer(fieldID) === field)
        try scene.tapSend()
        XCTAssertTrue(sequence(first: gift, next: { $0.superlayer }).contains { $0 === fade })
        XCTAssertTrue(scene.taps == 1 && layer(emojiID) === emoji && layer(giftID) === fade && emoji.position == emojiPos && gift.position == giftPos && emoji.animation(forKey: "position") == nil && gift.animation(forKey: "position") == nil)
    }
}
