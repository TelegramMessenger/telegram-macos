import AppKit
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import TelegramTheme
import LoomAppKit; import FoundationUtils; import Colors
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

final class ChatInputComposerMotionTests: XCTestCase {
    func testTypingErasingAndRetypingKeepTheComposerMotionInPlace() throws {
        UITestBootstrap.install()
        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52)), env = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let document = try ChatInputDocumentHost.inScene(env, size: root.bounds.size, frame: root.bounds); root.addSubview(document.view)
        var taps = 0
        let send = ChatInputPartScreen(kind: "sendcluster", state: [:], images: nil)
        send.onEvent = { event, _ in if event == "partTap" { taps += 1 } }; send.attach(to: document, role: "send")
        let sendPrefix = send.prefix, actions = NSRect(x: 62, y: 0, width: 476, height: 40)
        let buttons = ChatInputPartScreen(kind: "fieldbuttons", state: [:], images: nil); buttons.attach(to: document, role: "fieldbuttons")
        let btnPrefix = buttons.prefix, transition: ContainedViewLayoutTransition = .animated(duration: 0.22, curve: .easeOut)
        let spring = ChatInputRootGlassLoomHost.Motion.fieldSpring, merge = ChatInputDocumentMotion(duration: spring.duration, curve: spring.curve)
        let layer: (String) -> CALayer? = { document.view.element(id: $0)?.renderObject as? CALayer }
        func assertVoiceInteractive() {
            XCTAssertNil(document.view.element(id: sendPrefix + "send.tap"))
            guard let voice = document.view.element(id: sendPrefix + "voice.tap") else { return XCTFail() }
            let f = document.view.absoluteFrame(voice)
            XCTAssertTrue(document.view.deepestElement(at: CGPoint(x: f.midX, y: f.midY)) { $0.style.onTap != nil || $0.style.onMenu != nil } === voice)
        }
        func update(inField: Bool, animated: Bool) {
            let layout = animated ? transition : .immediate
            let frame = NSRect(x: inField ? 544 : 548, y: 0, width: inField ? 50 : 40, height: 40)
            document.batch {
                let plan = document.drive("sendUpdate", [["text": .bool(inField)], ["animated": .bool(animated), "window": true, "normal": true], .double(CACurrentMediaTime())])
                XCTAssertEqual(plan["active"], inField ? "send" : "voice"); XCTAssertEqual(plan["spring"], .bool(inField && animated))
                document.planningRuntime.set("fieldSlots", ["gift": ["shown": .bool(!inField)]])
                document.drive("fieldButtonsLayout", [[:], .bool(animated), .double(CACurrentMediaTime())])
                if case let .record(buttons)? = document.planningRuntime.value(of: "fieldButtons") {
                    document.planningRuntime.set("fieldButtons", .record(buttons.merging(["w": 476, "h": 40, "move": ChatInputButtonsLoomMotion.record(layout)])))
                }
                document.place(["fieldbuttons": .slot(actions, ["clip": [62, 0, inField ? 526 : 476, 40], "radius": 20]),
                                "send": .slot(frame, inField ? ["start": ChatInputRootPlanner.rectValue(frame.offsetBy(dx: -8, dy: 0)), "motion": merge.record] : [:])], transition: layout)
            }
        }

        document.planningRuntime.set("fieldButtons", ["w": 476, "h": 40, "anim": false, "move": ["duration": 0], "buttons": [], "width": 0])
        update(inField: false, animated: false); XCTAssertNil(layer(sendPrefix + "field"))
        let box = try XCTUnwrap(layer(sendPrefix + "box")), emoji = try XCTUnwrap(layer(btnPrefix + "fade.entertainments")), gift = try XCTUnwrap(layer(btnPrefix + "fade.gift"))
        let emojiPos = emoji.position, giftPos = gift.position

        update(inField: true, animated: true); XCTAssertTrue(layer(sendPrefix + "box") === box)
        let move = try XCTUnwrap(box.animation(forKey: "position") as? CABasicAnimation), timing = try XCTUnwrap(move.timingFunction)
        XCTAssertTrue((move.fromValue as? NSValue)?.pointValue.x == box.position.x - 8 && move.duration == 0.5 && box.animation(forKey: "bounds") != nil)
        var cp: [Float] = [0, 0]; timing.getControlPoint(at: 1, values: &cp); XCTAssertEqual(cp, [0.35, 1.35]); timing.getControlPoint(at: 2, values: &cp); XCTAssertEqual(cp, [0.5, 1])
        let field = try XCTUnwrap(layer(sendPrefix + "field")), scale = try XCTUnwrap(field.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertTrue((scale.fromValue as? NSValue)?.caTransform3DValue.m11 == 0.1 && [scale.mass, scale.stiffness, scale.damping] == [1, 555.027, 47.118])
        let blur = try XCTUnwrap(layer(sendPrefix + "fieldBlur")?.animation(forKey: "loom.blur") as? CABasicAnimation)
        let flight = try XCTUnwrap(layer(sendPrefix + "icon.send")?.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertTrue(blur.fromValue as? Double == 6 && blur.toValue as? Double == 0 && (flight.values?.first as? NSNumber)?.doubleValue == -22)
        XCTAssertTrue(layer(btnPrefix + "clip")?.animation(forKey: "bounds") != nil && gift.animation(forKey: "opacity") != nil && layer(btnPrefix + "spring.gift")?.animation(forKey: "transform") != nil)

        update(inField: false, animated: true); assertVoiceInteractive()
        XCTAssertTrue(box.animation(forKey: "position")?.duration == 0.22 && document.view.element(id: sendPrefix + "send")?.style.hidden == false && layer(sendPrefix + "field") === field)
        update(inField: true, animated: true); XCTAssertTrue(layer(sendPrefix + "field") === field)
        let tap = try XCTUnwrap(document.view.element(id: sendPrefix + "send.tap"))
        XCTAssertEqual(tap.style.accessibilityRole, "button")
        document.view.runtime.perform(action: try XCTUnwrap(tap.style.onTap), on: tap)
        XCTAssertTrue(taps == 1 && layer(btnPrefix + "fade.entertainments") === emoji && layer(btnPrefix + "fade.gift") === gift && emoji.position == emojiPos && gift.position == giftPos && emoji.animation(forKey: "position") == nil && gift.animation(forKey: "position") == nil)
    }
}
