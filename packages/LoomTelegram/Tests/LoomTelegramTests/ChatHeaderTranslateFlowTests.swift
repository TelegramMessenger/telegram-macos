import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderTranslateFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The translate icon and \"Translate to X\" / \"Show Original (Y)\" at 13 pt, centred in the 36 pt panel",
        "A click anywhere on the panel toggles the translation (chatInteraction.toggleTranslate); the text dims to 0.8 while pressed",
        "The options icon 10 pt from the trailing edge opens the translation settings menu (hide, language, do not translate)",
        "Toggling the translation slides the old line out by the panel height (down when translating, up when showing the original) while the new one slides in from the other side and fades in, 0.2 s",
        "A resize moves the centred text and the options icon with the header transition",
        "A bar shown when the chat opens is drawn in place: the title and icon only move with a toggle (0.2 s) or an animated header layout, never on their own",
    ]

    private final class Calls {
        var taps: [String] = []
    }

    private func element(_ id: String, in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    func testTapTogglesAndOptionsOpenMenu() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.translate.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let calls = Calls()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(.record(["text": .string("Translate to English"), "lines": .list([.record(["key": .double(1), "text": .string("Translate to English"), "y": .double(0), "alpha": .double(1), "duration": .double(0), "curve": .string("easeOut")])]),
                          "translated": .bool(false), "actionsWidth": .double(20), "actionsY": .double(8), "height": .double(36), "width": .double(0), "resize": .double(0), "resizeCurve": .string("easeOut")]))
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 36))
        let panel = try XCTUnwrap(element("translate", in: runtime.root))
        XCTAssertEqual(panel.frame.size, CGSize(width: 380, height: 36), legacyBehaviors[0])
        runtime.perform(action: try XCTUnwrap(panel.style.onTap), on: panel)
        let options = try XCTUnwrap(element("options", in: runtime.root))
        XCTAssertEqual(options.frame.minX, 350, legacyBehaviors[2])
        runtime.perform(action: try XCTUnwrap(options.style.onTap), on: options)
        _ = runtime.flush()
        XCTAssertEqual(calls.taps, ["toggleTranslation", "translationMenu"], legacyBehaviors[1])
    }

    private func line(_ key: Int, _ text: String, y: Double, alpha: Double, duration: Double, curve: String) -> Value {
        .record(["key": .double(Double(key)), "text": .string(text), "y": .double(y), "alpha": .double(alpha), "duration": .double(duration), "curve": .string(curve)])
    }

    func testSlideKeepsBothLinesAndResizeAnimates() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.header.translate.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("chatHeader.panel") { _, _, p in
            push = p
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(380))
        let sliding: Value = .record(["text": .string("Show Original"), "lines": .list([
            line(1, "Translate to English", y: 36, alpha: 1, duration: 0.2, curve: "easeInOut"),
            line(2, "Show Original", y: 0, alpha: 1, duration: 0.2, curve: "easeOut"),
        ]), "translated": .bool(true), "actionsWidth": .double(20), "actionsY": .double(8), "height": .double(36), "width": .double(340), "resize": .double(0.2), "resizeCurve": .string("easeOut")])
        try XCTUnwrap(push)(sliding)
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 380, height: 36))
        let panel = try XCTUnwrap(element("translate", in: runtime.root))
        XCTAssertEqual(panel.frame.size, CGSize(width: 340, height: 36), legacyBehaviors[4])
        var texts: [Element] = []
        panel.forEachDescendant { element in
            if element.kind == .text { texts.append(element) }
        }
        XCTAssertEqual(texts.count, 1, legacyBehaviors[3])
        XCTAssertEqual(texts.first?.style.contentTransition, "textMorph", legacyBehaviors[3])
        var animated = 0
        panel.forEachDescendant { element in
            if abs(element.style.animation - 0.2) < 0.0001 { animated += 1 }
        }
        XCTAssertGreaterThanOrEqual(animated, 1, legacyBehaviors[3])
        let options = try XCTUnwrap(element("options", in: runtime.root))
        XCTAssertEqual(options.frame.minX, 310, legacyBehaviors[4])
        XCTAssertEqual(options.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[4])
    }

    private func panel(_ text: String, width: Double, resize: Double, morph: Double) -> Value {
        .record(["text": .string(text), "lines": .list([]), "translated": .bool(text != "Translate to English"), "actionsWidth": .double(20), "actionsY": .double(8),
                 "height": .double(36), "width": .double(width), "resize": .double(resize), "resizeCurve": .string("easeOut"), "morph": .double(morph)])
    }

    private func motions(_ layer: CALayer) -> [String] {
        var found = (layer.animationKeys() ?? []).compactMap { key in
            (layer.animation(forKey: key) as? CAPropertyAnimation).map { key + ":" + ($0.keyPath ?? "") } ?? key
        }
        for sublayer in layer.sublayers ?? [] {
            found += motions(sublayer)
        }
        return found
    }

    func testTitleMovesOnlyWithAToggleOrAnAnimatedLayout() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chat.header.translate.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("chatHeader.panel") { _, _, p in
            push = p
            p(self.panel("Translate to English", width: 0, resize: 0, morph: 0))
            return {}
        }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        let view = LoomView(document: try Document(data: document.encoded()), context: context, initialState: ["width": .double(380)], frame: CGRect(x: 0, y: 0, width: 380, height: 36), trust: .app)
        view.keepsLayoutOnResize = true
        view.updateNow()
        let layer = try XCTUnwrap(view.layer)
        XCTAssertEqual(motions(layer), [], legacyBehaviors[5])

        func title() throws -> (row: Element, text: Element) {
            let panel = try XCTUnwrap(view.element(id: "translate"))
            var text: Element?
            panel.forEachDescendant { if text == nil, $0.kind == .text { text = $0 } }
            let found = try XCTUnwrap(text)
            return (try XCTUnwrap(found.parent), found)
        }

        try XCTUnwrap(push)(panel("Translate to English", width: 340, resize: 0, morph: 0))
        view.updateNow()
        XCTAssertEqual(try title().row.style.animation, 0, legacyBehaviors[5])
        XCTAssertEqual(try title().text.style.animation, 0, legacyBehaviors[5])
        XCTAssertEqual(motions(layer), [], legacyBehaviors[5])

        try XCTUnwrap(push)(panel("Translate to English", width: 380, resize: 0.2, morph: 0))
        view.updateNow()
        XCTAssertEqual(try title().row.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[4])
        XCTAssertEqual(try title().text.style.animation, 0, legacyBehaviors[4])

        try XCTUnwrap(push)(panel("Show Original", width: 380, resize: 0, morph: 0.2))
        view.updateNow()
        XCTAssertEqual(try title().row.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[3])
        XCTAssertEqual(try title().text.style.animation, 0.2, accuracy: 0.0001, legacyBehaviors[3])
        XCTAssertEqual(try title().text.style.contentTransition, "textMorph", legacyBehaviors[3])
        XCTAssertFalse(motions(layer).isEmpty, legacyBehaviors[3])
    }
}
