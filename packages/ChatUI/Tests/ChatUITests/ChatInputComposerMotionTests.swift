import Foundation
import InputDataUI
import InputTextView
import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import ChatUI
@testable import ChatInputPanel

final class ComposerMotionScene {
    let document: ChatInputDocumentHost
    let sendPrefix: String
    let buttonsPrefix: String
    private(set) var taps = 0
    private let root = LoomPlatformView(frame: NSRect(x: 0, y: 0, width: 600, height: 52))
    private let parts: [ChatInputPartScreen]

    init() throws {
        UITestBootstrap.install()
        document = try ChatInputDocumentHost.inScene(LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, size: root.bounds.size, frame: root.bounds)
        root.addSubview(document.view)
        let send = ChatInputPartScreen(kind: "sendcluster", state: [:], images: nil), buttons = ChatInputPartScreen(kind: "fieldbuttons", state: [:], images: nil)
        send.attach(to: document, role: "send")
        buttons.attach(to: document, role: "fieldbuttons")
        (sendPrefix, buttonsPrefix, parts) = (send.prefix, buttons.prefix, [send, buttons])
        send.onEvent = { [weak self] event, _ in if event == "partTap" { self?.taps += 1 } }
        document.planningRuntime.set("fieldButtons", ["w": 476, "h": 40, "anim": false, "move": ["duration": 0], "buttons": [], "width": 0])
        update(inField: false, animated: false)
    }

    func update(inField: Bool, animated: Bool) {
        let motion: Value = ["duration": 0.22, "curve": "easeOut"], merge: Value = ["duration": 0.5, "curve": "cubic-bezier(0.35, 1.35, 0.5, 1)"]
        let actions = NSRect(x: 62, y: 0, width: 476, height: 40), frame = NSRect(x: inField ? 544 : 548, y: 0, width: inField ? 50 : 40, height: 40)
        document.batch {
            let plan = document.drive("sendUpdate", [["text": .bool(inField)], ["animated": .bool(animated), "window": true, "normal": true], .double(PlatformClock.now)])
            XCTAssertEqual(plan["active"], inField ? "send" : "voice"); XCTAssertEqual(plan["spring"], .bool(inField && animated))
            document.planningRuntime.set("fieldSlots", ["gift": ["shown": .bool(!inField)]])
            document.drive("fieldButtonsLayout", [[:], .bool(animated), .double(PlatformClock.now)])
            if case let .record(buttons)? = document.planningRuntime.value(of: "fieldButtons") {
                document.planningRuntime.set("fieldButtons", .record(buttons.merging(["w": 476, "h": 40, "move": animated ? motion : ["duration": 0]])))
            }
            document.place(["fieldbuttons": .slot(actions, ["clip": [62, 0, inField ? 526 : 476, 40], "radius": 20]),
                            "send": .slot(frame, inField ? ["start": ChatInputRootPlanner.rectValue(frame.offsetBy(dx: -8, dy: 0)), "motion": merge] : [:])], motion: animated ? motion : .null)
        }
    }

    /// What the Mac test reads from the layer tree: the part is in the document and no ancestor hides it.
    func isDrawn(_ id: String) -> Bool {
        guard var element = document.view.element(id: id) else { return false }
        while !element.style.hidden {
            guard let parent = element.parent else { return true }
            element = parent
        }
        return false
    }

    func assertVoiceInteractive() {
        XCTAssertNil(document.view.element(id: sendPrefix + "send.tap"))
        guard let voice = document.view.element(id: sendPrefix + "voice.tap") else { return XCTFail() }
        let frame = document.view.absoluteFrame(voice)
        XCTAssertTrue(document.view.deepestElement(at: CGPoint(x: frame.midX, y: frame.midY)) { $0.style.onTap != nil || $0.style.onMenu != nil } === voice)
    }

    func tapSend() throws {
        let tap = try XCTUnwrap(document.view.element(id: sendPrefix + "send.tap"))
        XCTAssertEqual(tap.style.accessibilityRole, "button")
        document.view.runtime.perform(action: try XCTUnwrap(tap.style.onTap), on: tap)
    }
}

final class ChatInputComposerMotionTests: XCTestCase {
    func testErasingTheTextBringsTheVoiceButtonBackAndRetypingSendsOnce() throws {
        let scene = try ComposerMotionScene()
        XCTAssertFalse(scene.isDrawn(scene.sendPrefix + "field"))
        scene.assertVoiceInteractive()
        scene.update(inField: true, animated: true)
        XCTAssertTrue(scene.isDrawn(scene.sendPrefix + "field"))
        scene.update(inField: false, animated: true); scene.assertVoiceInteractive()
        XCTAssertEqual(scene.document.view.element(id: scene.sendPrefix + "send")?.style.hidden, false)
        scene.update(inField: true, animated: true)
        XCTAssertEqual(scene.taps, 0)
        try scene.tapSend()
        XCTAssertEqual(scene.taps, 1)
    }
}
