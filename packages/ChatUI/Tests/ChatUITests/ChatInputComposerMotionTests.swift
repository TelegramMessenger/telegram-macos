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
        let document = try XCTUnwrap(ChatInputDocumentHost(environment: env, frame: root.bounds, textView: InputEditingSession(size: .zero))); root.addSubview(document.view)
        var taps = 0
        let cluster = try XCTUnwrap(ChatInputSendClusterLoomHost(environment: env, size: ChatInputSendModel.buttonSize))
        cluster.screen.onEvent = { event, _ in if event == "partTap" { taps += 1 } }; cluster.flush(); cluster.screen.attach(to: document, role: "send")
        let sendPrefix = cluster.screen.prefix, actions = NSRect(x: 62, y: 0, width: 476, height: 40)
        let buttons = try XCTUnwrap(ChatInputPartScreen.fieldButtons(environment: env, size: actions.size)); buttons.attach(to: document, role: "fieldbuttons")
        let btnPrefix = buttons.prefix, transition: ContainedViewLayoutTransition = .animated(duration: 0.22, curve: .easeOut)
        let spring = ChatInputRootGlassLoomHost.Motion.fieldSpring, merge = ChatInputDocumentMotion(duration: spring.duration, curve: spring.curve)
        let button: (String, CGFloat, Bool) -> Value = { ["id": .string($0), "x": .double(Double($1)), "y": .int(8), "w": .int(40), "h": .int(24), "state": .string($2 ? "shown" : "hidden"), "icon": .string("icon.sendMessageLarge"), "press": .double(1), "label": .string($0)] }
        let layer: (String) -> CALayer? = { document.view.element(id: $0)?.renderObject as? CALayer }
        func assertVoiceInteractive() {
            XCTAssertNil(document.view.element(id: sendPrefix + "send.tap"))
            guard let voice = document.view.element(id: sendPrefix + "voice.tap") else { return XCTFail() }
            let f = document.view.absoluteFrame(voice)
            XCTAssertTrue(document.view.deepestElement(at: CGPoint(x: f.midX, y: f.midY)) { $0.style.onTap != nil || $0.style.onMenu != nil } === voice)
        }
        func update(inField: Bool, animated: Bool) {
            let layout = animated ? transition : .immediate, items = [button("entertainments", 436, true), button("gift", 396, !inField)]
            let frame = NSRect(x: inField ? 544 : 548, y: 0, width: inField ? 50 : 40, height: 40)
            document.batch {
                if inField {
                    cluster.mountSendForEntrance(); assertVoiceInteractive(); XCTAssertEqual(layer(sendPrefix + "send")?.opacity, 0)
                    cluster.activate(.send, replacing: .voice, plan: ["appear": "fieldIn", "disappear": "fieldOut", "animated": true, "hideDelay": 0.08]); cluster.showSend(true, motion: "fly")
                } else {
                    if animated { cluster.activate(.voice, replacing: .send, plan: ["appear": "fieldIn", "disappear": "fieldOut", "animated": true, "hideDelay": 0.08]) }
                    cluster.showSend(false, motion: animated ? "animate" : "settle")
                }
                cluster.flush()
                buttons.syncFieldButtons(items: items, size: actions.size, animated: animated, transition: .immediate)
                buttons.syncFieldButtons(items: items, size: actions.size, animated: false, transition: layout)
                document.place(["fieldbuttons": .init(frame: actions, style: ["clip": [62, 0, inField ? 526 : 476, 40], "radius": 20]),
                                "send": .init(frame: frame, style: inField ? ["start": ChatInputRootPlanner.rectValue(frame.offsetBy(dx: -8, dy: 0)), "motion": merge.record] : [:])], order: ["fieldbuttons", "send"], transition: layout)
            }
        }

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
        XCTAssertTrue(blur.fromValue as? Double == 6 && blur.toValue as? Double == 0 && (flight.values?.first as? NSNumber)?.doubleValue == Double(ChatInputSendModel.planeFlightOffset.x))
        XCTAssertTrue(layer(btnPrefix + "clip")?.animation(forKey: "bounds") != nil && gift.animation(forKey: "opacity") != nil && layer(btnPrefix + "spring.gift")?.animation(forKey: "transform") != nil)

        update(inField: false, animated: true); assertVoiceInteractive()
        XCTAssertTrue(box.animation(forKey: "position")?.duration == 0.22 && cluster.isRevealed(.send) && layer(sendPrefix + "field") === field)
        update(inField: true, animated: true); XCTAssertTrue(layer(sendPrefix + "field") === field)
        let tap = try XCTUnwrap(document.view.element(id: sendPrefix + "send.tap"))
        XCTAssertEqual(tap.style.accessibilityRole, "button")
        document.view.runtime.perform(action: try XCTUnwrap(tap.style.onTap), on: tap)
        XCTAssertTrue(taps == 1 && layer(btnPrefix + "fade.entertainments") === emoji && layer(btnPrefix + "fade.gift") === gift && emoji.position == emojiPos && gift.position == giftPos && emoji.animation(forKey: "position") == nil && gift.animation(forKey: "position") == nil)
    }
}
