import AppKit
import InputDataUI
import InputTextView
import LoomCore
import LoomTelegram
import LoomUI
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatInputComposerMotionTests: XCTestCase {
    func testTypingErasingAndRetypingKeepTheComposerMotionInPlace() throws {
        UITestBootstrap.install()

        let root = NSView(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
        let environment = LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }
        let document = try XCTUnwrap(ChatInputDocumentHost(environment: environment, root: root, textView: UITextView(frame: .zero), fieldHost: ChatInputDocumentFieldHost(frame: .zero)))
        root.addSubview(document.view)
        let sendSize = ChatInputSendModel.fieldSize
        let voiceSize = ChatInputSendModel.buttonSize
        let sendLibraries = LoomLibraries([LoomTelegramLibraries.chatInputSend])
        var taps = 0
        sendLibraries.implementAction("chatInputSend.tap") { _, _ in taps += 1 }
        let cluster = try XCTUnwrap(ChatInputSendClusterLoomHost(environment: environment, size: voiceSize, libraries: sendLibraries))
        cluster.extra(["doc": .bool(true)])
        cluster.build(.voice, on: true)
        cluster.place(.voice, frame: NSRect(origin: .zero, size: voiceSize))
        let send = cluster.buildSend(editing: false, hidden: false, sparkles: false, twinkle: false, theme: theme, size: sendSize,
                                     capsule: ChatInputSendModel.capsule(theme: theme, visible: true), shown: false, pressed: false, on: false,
                                     frame: NSRect(origin: .zero, size: sendSize))
        cluster.screen.attach(to: document, role: "send")
        let sendPrefix = try XCTUnwrap(cluster.screen.part).prefix

        let actions = NSRect(x: 62, y: 0, width: 476, height: 40)
        let buttons = try XCTUnwrap(ChatInputFieldButtonsLoomHost(environment: environment, size: actions.size, libraries: LoomLibraries([LoomTelegramLibraries.chatInputActions])))
        buttons.screen.attach(to: document, role: "fieldbuttons")
        let buttonPrefix = try XCTUnwrap(buttons.screen.part).prefix
        let transition: ContainedViewLayoutTransition = .animated(duration: 0.22, curve: .easeOut)
        let spring = ChatInputRootGlassLoomHost.Motion.fieldSpring
        let merge = ChatInputDocumentMotion(duration: spring.duration, curve: spring.curve)

        func button(_ id: String, x: CGFloat, shown: Bool) -> ChatInputFieldButtonsLoomItem {
            .init(id: id, frame: NSRect(x: x, y: 8, width: 40, height: 24), shown: shown,
                  image: theme.icons.send_message_large, hoverHighlight: false, selected: false,
                  press: 1, help: "", label: id, hoverOpen: false)
        }

        func layer(_ id: String) -> CALayer? {
            document.view.element(id: id)?.renderObject as? CALayer
        }

        func assertVoiceIsInteractive() {
            XCTAssertNil(document.view.element(id: sendPrefix + "send.tap"))
            guard let voice = document.view.element(id: sendPrefix + "voice.tap") else {
                XCTFail("Missing voice control")
                return
            }
            let frame = document.view.absoluteFrame(voice)
            let point = CGPoint(x: frame.midX, y: frame.midY)
            let hit = document.view.deepestElement(at: point) { $0.style.onTap != nil || $0.style.onMenu != nil }
            XCTAssertTrue(hit === voice)
        }

        func update(inField: Bool, animated: Bool) {
            let layout = animated ? transition : .immediate
            let items = [button("entertainments", x: 436, shown: true), button("gift", x: 396, shown: !inField)]
            let frame = NSRect(x: inField ? 544 : 548, y: 0, width: inField ? 50 : 40, height: 40)
            document.batch {
                if inField {
                    cluster.mountSendForEntrance()
                    assertVoiceIsInteractive()
                    XCTAssertEqual(layer(sendPrefix + "send")?.opacity, 0)
                    cluster.visible(.send, true, transition: .fieldIn, reset: false)
                    cluster.visible(.voice, false, transition: .fieldOut, reset: false)
                    let flight = ChatInputSendLoomHost.flightRecord(from: ChatInputSendModel.planeFlightOffset,
                        stiffness: ChatInputSendModel.fieldSpringStiffness, damping: ChatInputSendModel.fieldSpringDamping, revealDelay: nil)
                    send.show(true, flight: flight)
                } else {
                    if animated {
                        cluster.visible(.send, false, transition: .fieldOut, reset: false)
                        cluster.visible(.voice, true, transition: .fieldIn, reset: false)
                    }
                    send.field(shown: false, animated: animated)
                }
                cluster.flush()
                buttons.sync(items: items, size: actions.size, animated: animated, transition: .immediate)
                buttons.sync(items: items, size: actions.size, animated: false, transition: layout)
                document.place([
                    "fieldbuttons": .init(frame: actions, clip: NSRect(x: 62, y: 0, width: inField ? 526 : 476, height: 40), radius: 20),
                    "send": .init(frame: frame, start: inField ? frame.offsetBy(dx: -8, dy: 0) : nil, motion: inField ? merge : nil),
                ], order: ["fieldbuttons", "send"], transition: layout)
            }
        }

        update(inField: false, animated: false)
        XCTAssertNil(layer(sendPrefix + "field"))
        let box = try XCTUnwrap(layer(sendPrefix + "box"))
        let emoji = try XCTUnwrap(layer(buttonPrefix + "fade.entertainments"))
        let gift = try XCTUnwrap(layer(buttonPrefix + "fade.gift"))
        let emojiPosition = emoji.position
        let giftPosition = gift.position

        update(inField: true, animated: true)
        XCTAssertTrue(layer(sendPrefix + "box") === box)
        let movement = try XCTUnwrap(box.animation(forKey: "position") as? CABasicAnimation)
        XCTAssertEqual((movement.fromValue as? NSValue)?.pointValue.x, box.position.x - 8)
        XCTAssertEqual(movement.duration, 0.5)
        let timing = try XCTUnwrap(movement.timingFunction)
        var controlPoint: [Float] = [0, 0]
        timing.getControlPoint(at: 1, values: &controlPoint)
        XCTAssertEqual(controlPoint, [0.35, 1.35])
        timing.getControlPoint(at: 2, values: &controlPoint)
        XCTAssertEqual(controlPoint, [0.5, 1])
        XCTAssertNotNil(box.animation(forKey: "bounds"))
        let field = try XCTUnwrap(layer(sendPrefix + "field"))
        let scale = try XCTUnwrap(field.animation(forKey: "transform") as? CASpringAnimation)
        XCTAssertEqual((scale.fromValue as? NSValue)?.caTransform3DValue.m11, 0.1)
        XCTAssertEqual(scale.mass, 1)
        XCTAssertEqual(scale.stiffness, 555.027)
        XCTAssertEqual(scale.damping, 47.118)
        let blur = try XCTUnwrap(layer(sendPrefix + "fieldBlur")?.animation(forKey: "loom.blur") as? CABasicAnimation)
        XCTAssertEqual(blur.fromValue as? Double, 6)
        XCTAssertEqual(blur.toValue as? Double, 0)
        let flight = try XCTUnwrap(layer(sendPrefix + "icon.send")?.animation(forKey: "loom.kf.x") as? CAKeyframeAnimation)
        XCTAssertEqual((flight.values?.first as? NSNumber)?.doubleValue, Double(ChatInputSendModel.planeFlightOffset.x))
        XCTAssertNotNil(layer(buttonPrefix + "clip")?.animation(forKey: "bounds"))
        XCTAssertNotNil(gift.animation(forKey: "opacity"))
        XCTAssertNotNil(layer(buttonPrefix + "spring.gift")?.animation(forKey: "transform"))

        update(inField: false, animated: true)
        assertVoiceIsInteractive()
        XCTAssertEqual(box.animation(forKey: "position")?.duration, 0.22)
        XCTAssertTrue(cluster.isRevealed(.send))
        XCTAssertTrue(layer(sendPrefix + "field") === field)
        update(inField: true, animated: true)
        XCTAssertTrue(layer(sendPrefix + "field") === field)
        let tap = try XCTUnwrap(document.view.element(id: sendPrefix + "send.tap"))
        XCTAssertEqual(tap.style.accessibilityRole, "button")
        document.view.runtime.perform(action: try XCTUnwrap(tap.style.onTap), on: tap)
        XCTAssertEqual(taps, 1)

        XCTAssertTrue(layer(buttonPrefix + "fade.entertainments") === emoji)
        XCTAssertTrue(layer(buttonPrefix + "fade.gift") === gift)
        XCTAssertEqual(emoji.position, emojiPosition)
        XCTAssertEqual(gift.position, giftPosition)
        XCTAssertNil(emoji.animation(forKey: "position"))
        XCTAssertNil(gift.animation(forKey: "position"))
    }
}
