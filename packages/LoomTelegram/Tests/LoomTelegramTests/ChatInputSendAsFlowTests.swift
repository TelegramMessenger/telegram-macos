import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputSendAsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputSendAsView: the AvatarControl is photoSize square, centred with round((W - w) / 2) unless it is 30 pt, which sits at the trailing edge centred vertically",
        "Switching the send-as peer shrinks the old avatar 1 -> 0.1 with animateScaleSpring (bounce, 0.3 s, kept at 0.1 until it is removed) and grows the new one 0.1 -> 1 the same way, with no fade",
        "Mouse, menu and scaleOnClick stay on the native control: the document has no tap handlers",
    ]

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.sendas.loom")
    }

    private func runtime() throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        return LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func all(in root: Element, _ matches: (Element) -> Bool) -> [Element] {
        (matches(root) ? [root] : []) + root.children.flatMap { all(in: $0, matches) }
    }

    private func frameInRoot(_ element: Element) -> CGRect {
        guard let parent = element.parent else { return element.frame }
        if element.kind.isTransparent { return frameInRoot(parent) }
        let origin = frameInRoot(parent).origin
        return element.frame.offsetBy(dx: origin.x, dy: origin.y)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func bounce(from: Double, to: Double) -> [Value] {
        (0 ... 60).map { .double(to + (from - to) * (1 - Double($0) / 60)) }
    }

    private func item(key: Int, peer: Int64, x: Double, y: Double, side: Double, leaving: Bool = false, since: Double = 0) -> Value {
        .record(LoomRecord([
            "key": .int(key), "avatar": .string("peer:\(peer)"), "x": .double(x), "y": .double(y), "side": .double(side),
            "scale": .double(leaving ? 0.1 : 1),
            "ks": since > 0 ? .list(leaving ? bounce(from: 1, to: 0.1) : bounce(from: 0.1, to: 1)) : .list([]),
            "kt": since > 0 ? .list((0 ... 60).map { .double(Double($0) / 60) }) : .list([]),
            "since": .double(since),
        ]))
    }

    private func update(_ runtime: LoomRuntime, _ items: [Value], size: CGSize = CGSize(width: 34, height: 34)) {
        XCTAssertTrue(runtime.handle("update", [.record(LoomRecord(["w": .double(Double(size.width)), "h": .double(Double(size.height)), "d": .double(0.3), "items": .list(items)]))]))
        layout(runtime, size: size)
    }

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        let libraries = LoomTelegramLibraries.registry()
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let bundled = try Document(data: try LoomScreenBuild.binary(at: sourceURL().deletingPathExtension().appendingPathExtension("loomb"), profile: .telegram))
        for (name, document) in [("source", compiled), ("bundled", bundled)] {
            XCTAssertEqual(document.functions, ["chatInputSendAs.tap"], "\(name): the send-as avatar calls only chatInputSendAs")
        }
    }

    func testAvatarFillsTheChatInputSlot() throws {
        let runtime = try runtime()
        update(runtime, [item(key: 1, peer: 42, x: 0, y: 0, side: 34)])
        let avatar = try XCTUnwrap(element("avatar.1", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(avatar), CGRect(x: 0, y: 0, width: 34, height: 34), legacyBehaviors[0])
        XCTAssertEqual(avatar.style.image, "peer:42", legacyBehaviors[0])
        XCTAssertNil(avatar.style.keyframes, legacyBehaviors[0])
        XCTAssertTrue(all(in: runtime.root) { $0.style.onTap != nil }.isEmpty, legacyBehaviors[2])
    }

    func testThirtyPointAvatarSitsAtTheTrailingEdge() throws {
        let runtime = try runtime()
        update(runtime, [item(key: 1, peer: 42, x: 10, y: 5, side: 30)], size: CGSize(width: 40, height: 40))
        XCTAssertEqual(frameInRoot(try XCTUnwrap(element("avatar.1", in: runtime.root))), CGRect(x: 10, y: 5, width: 30, height: 30), legacyBehaviors[0])
    }

    func testSwitchShrinksTheOldAvatarAndGrowsTheNewOneWithoutFading() throws {
        let runtime = try runtime()
        update(runtime, [item(key: 1, peer: 42, x: 0, y: 0, side: 34)])
        update(runtime, [item(key: 1, peer: 42, x: 0, y: 0, side: 34, leaving: true, since: 20), item(key: 2, peer: 77, x: 0, y: 0, side: 34, since: 20)])
        let old = try XCTUnwrap(element("avatar.1", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(old.style.scale, 0.1, legacyBehaviors[1])
        XCTAssertEqual(old.style.opacity, 1, legacyBehaviors[1])
        XCTAssertEqual(old.style.transition, "", legacyBehaviors[1])
        XCTAssertEqual(old.style.keyframes?.values["scale"]?.first ?? 0, 1, accuracy: 1e-9, legacyBehaviors[1])
        XCTAssertEqual(old.style.keyframes?.values["scale"]?.last ?? 0, 0.1, accuracy: 1e-9, legacyBehaviors[1])
        XCTAssertEqual(old.style.keyframes?.duration ?? 0, 0.3, accuracy: 1e-9, legacyBehaviors[1])
        XCTAssertNil(old.style.keyframes?.values["opacity"], legacyBehaviors[1])
        let new = try XCTUnwrap(element("avatar.2", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(new.style.scale, 1, legacyBehaviors[1])
        XCTAssertEqual(new.style.keyframes?.values["scale"]?.first ?? 0, 0.1, accuracy: 1e-9, legacyBehaviors[1])
        XCTAssertEqual(new.style.keyframes?.since, 20, legacyBehaviors[1])
        update(runtime, [item(key: 2, peer: 77, x: 0, y: 0, side: 34, since: 20)])
        XCTAssertNil(element("avatar.1", in: runtime.root), legacyBehaviors[1])
    }
}
