import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import XCTest

final class ChatInputStateFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputActionButtonView: the title (14 pt, regular in the text colour; medium in underSelectedColor for join and bot start) sits at TextButton's origin round((W - w) / 2), floor((H - h) / 2) inside the glass container, which is the title width + 80 (+ 80 for accent) wide and centred",
        "Accent join: an accent capsule inset 2 pt inside the container, accent at 0.8 while pressed",
        "Bot start: a static white 0.3 shimmer over the whole container, rounded to half its height",
        "An animated title change fades and blurs the old title out and the new one in over 0.2 s",
        "Clicking the title runs the state's action",
        "ChatInputBlockView: centred grey 13 pt markdown text measured at the panel width - 80; the premium link opens Premium",
        "ChatInputRestrictedView: centred grey 13 pt text, not clickable",
        "ChatInputFrozenView: red medium title and grey 11 pt details, centred; a click runs the action",
        "ChatInputSetupView: medium 13 pt title and grey 11 pt text 16 pt from the leading edge, a 3 pt track with an accent fill under them, and an accent 30 pt capsule button 12 pt from the trailing edge",
    ]

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func sourceURL() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/chat.input.state.loom")
    }

    private func runtime() throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let libraries = chatInputCallRegistry { [weak sink] name, args in sink?.emitted.append((name, args)) }
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.delegate = sink
        return (runtime, sink)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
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

    private func action(mode: String, key: Int = 0, title: String = "Join Group", cx: Double = 230, cw: Double = 140, width: Double = 600) -> Value {
        .record(LoomRecord([
            "kind": .string("action"), "mode": .string(mode), "title": .string(title), "key": .int(key),
            "weight": .string(mode == "plain" ? "regular" : "medium"), "color": .string("#000000ff"),
            "accent": .string("#3390ecff"), "accentPressed": .string("#3390eccc"),
            "x": .double(cx + 35), "y": .double(11), "tw": .double(70),
            "cx": .double(cx), "cw": .double(cw), "ch": .double(40),
            "w": .double(width), "h": .double(40),
        ]))
    }

    func testSourceAndBundledDocumentsAreSelfContained() throws {
        let libraries = LoomTelegramLibraries.registry()
        let allowedMeta: Set<String> = ["background", "acceptsFocus", "structuralAnimation"]
        let source = try String(contentsOf: sourceURL(), encoding: .utf8)
        let compiled = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: chatInputLoomModules)
        let bundledURL = sourceURL().deletingPathExtension().appendingPathExtension("loomb")
        let bundled = try Document(data: try LoomScreenBuild.binary(at: bundledURL, profile: .telegram))
        for (name, document) in [("source", compiled), ("bundled", bundled)] {
            XCTAssertTrue(Set(LoomTelegramLibraries.chatInputState.functions.map(\.name)).isSuperset(of: document.functions), "\(name): the state panels call only chatInputState")
            XCTAssertFalse(document.handlers.contains { $0.name == "appear" }, "\(name): no appear work")
            XCTAssertTrue(allowedMeta.isSuperset(of: document.meta.keys), "\(name): only embedded screen metadata")
        }
    }

    func testPlainActionPlacesTheTitleAtTheTextButtonOrigin() throws {
        let (runtime, _) = try runtime()
        XCTAssertTrue(runtime.handle("update", [action(mode: "plain")]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        let title = try XCTUnwrap(element("title.0", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(frameInRoot(title).origin, CGPoint(x: 265, y: 11), legacyBehaviors[0])
        XCTAssertEqual(title.style.maxWidth, 70, legacyBehaviors[0])
        XCTAssertNil(element("accent", in: runtime.root), legacyBehaviors[0])
        XCTAssertNil(element("shimmer", in: runtime.root), legacyBehaviors[0])
    }

    func testAccentActionDrawsAnInsetCapsuleAndTakesThePressedState() throws {
        let (runtime, _) = try runtime()
        XCTAssertTrue(runtime.handle("update", [action(mode: "accent")]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        let accent = try XCTUnwrap(element("accent", in: runtime.root), legacyBehaviors[1])
        XCTAssertEqual(frameInRoot(accent), CGRect(x: 232, y: 2, width: 136, height: 36), legacyBehaviors[1])
        XCTAssertTrue(runtime.handle("press", [.bool(true)]), legacyBehaviors[1])
        XCTAssertEqual(runtime.value(of: "pressed"), .bool(true), legacyBehaviors[1])
    }

    func testBotStartShimmerCoversTheContainer() throws {
        let (runtime, _) = try runtime()
        XCTAssertTrue(runtime.handle("update", [action(mode: "bot", cx: 10, cw: 580)]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        let shimmer = try XCTUnwrap(element("shimmer", in: runtime.root), legacyBehaviors[2])
        XCTAssertEqual(frameInRoot(shimmer), CGRect(x: 10, y: 0, width: 580, height: 40), legacyBehaviors[2])
    }

    func testAnimatedTitleChangeReplacesTheKeyedTitle() throws {
        let (runtime, _) = try runtime()
        XCTAssertTrue(runtime.handle("update", [action(mode: "plain", key: 0, title: "Mute")]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        XCTAssertTrue(runtime.handle("update", [action(mode: "plain", key: 1, title: "Unmute")]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        XCTAssertNil(element("title.0", in: runtime.root), legacyBehaviors[3])
        let title = try XCTUnwrap(element("title.1", in: runtime.root), legacyBehaviors[3])
        XCTAssertEqual(title.style.transition, "fade+blur8/0.2|fade+blur8/0.2", legacyBehaviors[3])
    }

    func testTitleTapEmitsTheAction() throws {
        let (runtime, sink) = try runtime()
        XCTAssertTrue(runtime.handle("update", [action(mode: "plain")]))
        layout(runtime, size: CGSize(width: 600, height: 40))
        let title = try XCTUnwrap(element("title.0", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(title.style.onTap, legacyBehaviors[4]), on: title)
        XCTAssertEqual(sink.emitted.first?.0, "chatInputState.action", legacyBehaviors[4])
    }

    func testBlockTextIsCentredAndRoutesLinks() throws {
        let (runtime, sink) = try runtime()
        let record: Value = .record(LoomRecord([
            "kind": .string("block"), "text": .string("Subscribe to [Telegram Premium](premium) to message this user."),
            "color": .string("#808080ff"), "maxW": .double(520), "w": .double(576), "h": .double(40),
        ]))
        XCTAssertTrue(runtime.handle("update", [record]))
        layout(runtime, size: CGSize(width: 576, height: 40))
        let text = try XCTUnwrap(element("block", in: runtime.root), legacyBehaviors[5])
        XCTAssertEqual(text.style.maxWidth, 520, legacyBehaviors[5])
        let link = try XCTUnwrap(text.style.onLink, legacyBehaviors[5])
        runtime.perform(action: link, on: text, arguments: [.string("premium")])
        XCTAssertEqual(sink.emitted.first?.0, "chatInputState.link", legacyBehaviors[5])
        XCTAssertEqual(sink.emitted.first?.1, [.string("premium")], legacyBehaviors[5])
    }

    func testRestrictedTextIsNotClickable() throws {
        let (runtime, _) = try runtime()
        let record: Value = .record(LoomRecord([
            "kind": .string("restricted"), "text": .string("The admins of this group have restricted your ability to send messages."),
            "color": .string("#808080ff"), "maxW": .double(520), "w": .double(576), "h": .double(40),
        ]))
        XCTAssertTrue(runtime.handle("update", [record]))
        layout(runtime, size: CGSize(width: 576, height: 40))
        let text = try XCTUnwrap(element("restricted", in: runtime.root), legacyBehaviors[6])
        XCTAssertNil(text.style.onTap, legacyBehaviors[6])
        XCTAssertEqual(text.style.maxWidth, 520, legacyBehaviors[6])
    }

    func testFrozenTextTapRunsTheAction() throws {
        let (runtime, sink) = try runtime()
        let spans: Value = .list([
            .record(LoomRecord(["text": .string("Your account is frozen\n"), "weight": .string("medium"), "size": .int(13), "color": .string("#ff3b30ff")])),
            .record(LoomRecord(["text": .string("Click to view details"), "weight": .string("regular"), "size": .int(11), "color": .string("#808080ff")])),
        ])
        let record: Value = .record(LoomRecord([
            "kind": .string("frozen"), "spans": spans, "label": .string("Your account is frozen, Click to view details"),
            "maxW": .double(536), "w": .double(576), "h": .double(40),
        ]))
        XCTAssertTrue(runtime.handle("update", [record]))
        layout(runtime, size: CGSize(width: 576, height: 40))
        let text = try XCTUnwrap(element("frozen", in: runtime.root), legacyBehaviors[7])
        runtime.perform(action: try XCTUnwrap(text.style.onTap, legacyBehaviors[7]), on: text)
        XCTAssertEqual(sink.emitted.first?.0, "chatInputState.action", legacyBehaviors[7])
    }

    func testSetupPlacesCopyTrackAndButton() throws {
        let (runtime, sink) = try runtime()
        let setup: (Bool) -> Value = { progress in
            .record(LoomRecord([
                "kind": .string("setup"), "key": .int(0), "title": .string("Finish setup"), "text": .string("Connect a bot to start"),
                "lines": .int(2), "titleColor": .string("#000000ff"), "textColor": .string("#808080ff"),
                "titleY": .double(5), "textY": .double(23), "textW": .double(420),
                "progress": .bool(progress), "track": .string("#80808033"), "trackY": .double(42), "fillW": .double(140),
                "motion": .record(LoomRecord(["duration": .double(0), "curve": .string("easeOut")])),
                "action": .string("Open"), "actionColor": .string("#ffffffff"), "actionX": .double(14), "actionY": .double(7),
                "accent": .string("#3390ecff"), "accentPressed": .string("#3390eccc"),
                "bw": .double(68), "bx": .double(496), "by": .double(10),
                "w": .double(576), "h": .double(50),
            ]))
        }
        XCTAssertTrue(runtime.handle("update", [setup(true)]))
        layout(runtime, size: CGSize(width: 576, height: 50))
        let title = try XCTUnwrap(element("setupTitle", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(frameInRoot(title).origin, CGPoint(x: 16, y: 5), legacyBehaviors[8])
        let text = try XCTUnwrap(element("setupText", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(frameInRoot(text).origin, CGPoint(x: 16, y: 23), legacyBehaviors[8])
        XCTAssertEqual(text.style.lineLimit, 2, legacyBehaviors[8])
        let track = try XCTUnwrap(element("setupTrack", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(frameInRoot(track), CGRect(x: 16, y: 42, width: 420, height: 3), legacyBehaviors[8])
        let fill = try XCTUnwrap(element("setupFill", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(frameInRoot(fill), CGRect(x: 16, y: 42, width: 140, height: 3), legacyBehaviors[8])
        let button = try XCTUnwrap(element("setupButton", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(frameInRoot(button), CGRect(x: 496, y: 10, width: 68, height: 30), legacyBehaviors[8])
        runtime.perform(action: try XCTUnwrap(button.style.onTap, legacyBehaviors[8]), on: button)
        XCTAssertEqual(sink.emitted.first?.0, "chatInputState.action", legacyBehaviors[8])

        XCTAssertTrue(runtime.handle("update", [setup(false)]))
        layout(runtime, size: CGSize(width: 576, height: 50))
        XCTAssertNil(element("setupTrack", in: runtime.root), legacyBehaviors[8])
        XCTAssertNil(element("setupFill", in: runtime.root), legacyBehaviors[8])
    }
}
