import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputPaidStarsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "StarsSendActionView: an accent capsule 32 pt tall, at least 40 pt wide, the star icon then the price 4 pt apart, centred",
        "Click sends the message (the send button's click handler), with the 1.03 press scale of Control.scaleOnClick",
        "VoiceOver reads the TGUIKit control (Send); the Loom content adds no element of its own",
    ]

    private func runtime(calls: @escaping (String, [Value]) -> Void) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.paidstars.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementAction("chatPaidStars.send") { args, _ in calls("chatPaidStars.send", args) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func tappable(_ root: Element) -> Element? {
        if root.style.onTap != nil { return root }
        return root.children.lazy.compactMap { self.tappable($0) }.first
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func update(_ runtime: LoomRuntime, width: Double) {
        let value: Value = .record(LoomRecord([
            "price": .string("1.5K"), "icon": .string("chatPaidStars:star"), "iconW": .double(14), "iconH": .double(14),
            "iconX": .double(8), "iconY": .double(9), "textX": .double(26), "textY": .double(8), "w": .double(width),
            "bg": .string("#3390ecff"), "fg": .string("#ffffffff"), "label": .string(""),
        ]))
        XCTAssertTrue(runtime.handle("update", [value]))
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: CGSize(width: width, height: 32))
    }

    func testGeometry() throws {
        let runtime = try runtime(calls: { _, _ in })
        update(runtime, width: 56)
        let button = try XCTUnwrap(tappable(runtime.root))
        XCTAssertEqual(frameInRoot(button).size, CGSize(width: 56, height: 32), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("star", in: runtime.root))), CGRect(x: 8, y: 9, width: 14, height: 14), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("price", in: runtime.root))).origin, CGPoint(x: 26, y: 8), legacyBehaviors[0])
    }

    func testClickSends() throws {
        var calls: [String] = []
        let runtime = try runtime(calls: { name, _ in calls.append(name) })
        update(runtime, width: 56)
        let button = try XCTUnwrap(tappable(runtime.root))
        XCTAssertEqual(button.style.pressScale, 1.03, accuracy: 0.001, legacyBehaviors[1])
        runtime.perform(action: try XCTUnwrap(button.style.onTap), on: button)
        XCTAssertEqual(calls, ["chatPaidStars.send"], legacyBehaviors[1])
        XCTAssertEqual(button.style.accessibilityRole, "none", legacyBehaviors[2])
    }
}
