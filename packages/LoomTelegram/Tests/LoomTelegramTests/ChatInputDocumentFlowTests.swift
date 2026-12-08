import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatInputDocumentFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "ChatInputView with the document switch on: one chat.input document draws every input part at the frame its legacy controller lays out, in the controller's back-to-front order",
        "A part inside a clipping legacy view (the text field container, the reply markup scroll view) is clipped to that view's rect with its corner radius",
        "A part draws exactly the views of its own chat.input.<part> screen, offset by its frame",
        "Part taps and links call the action of the part's role library with the screen's own arguments",
        "The composer text is the chat's own input text view, hosted by one rich TextField at the text field container's frame; it is absent while the field is hidden",
        "Menu picks from the accessory, chips and staged files call their own libraries",
        "With the switch off the document keeps its layout-only geometry and draws nothing",
        "A legacy fade (performSubviewRemoval, morph fades) fades the part with the same opacity and timing",
        "The input glass is one glass group behind every part: attach, text, voice, bot menu and keyboard members from the chat.input.glass state, plus the paused recording's delete button (legacy morphs attach into it); a member that is off leaves the group, and the whole group is off when the screen chrome draws the input glass",
    ]

    private static let kinds: [(kind: String, screen: String)] = [
        ("state", "chat.input.state"), ("news", "chat.input.news"), ("selection", "chat.input.selection"), ("keyboard", "chat.input.keyboard"),
        ("chips", "chat.input.chips"), ("staged", "chat.input.staged"), ("accessory", "chat.input.accessory"), ("fieldbuttons", "chat.input.fieldbuttons"),
        ("iconbutton", "chat.input.iconbutton"), ("botmenu", "chat.input.botmenu"), ("icon", "chat.input.icon"), ("recordmode", "chat.input.recordmode"),
        ("send", "chat.input.send"), ("sendcluster", "chat.input.sendcluster"), ("slowmode", "chat.input.slowmode"),
        ("recording", "chat.input.recording"), ("recording.trim", "chat.input.recording.trim"), ("trimpill", "chat.input.trimpill"), ("trimwave", "chat.input.trimwave"),
        ("glass", "chat.input.glass"), ("sendas", "chat.input.sendas"),
    ]

    private final class Sink: LoomRuntimeDelegate {
        var emitted: [(String, [Value])] = []
        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) { emitted.append((name, args)) }
        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}
    }

    private func directory() -> URL {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
    }

    private func compile(_ name: String) throws -> Document {
        let directory = self.directory()
        let source = try String(contentsOf: directory.appendingPathComponent(name + ".loom"), encoding: .utf8)
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app, modules: { path, _ in
            LoomModuleSource(id: path, text: try String(contentsOf: directory.appendingPathComponent(path), encoding: .utf8))
        })
        return try Document(data: document.encoded())
    }

    func testInputLayoutOverrideCanHostPaidStarsWithoutImportingItsAction() throws {
        let directory = directory()
        let id = "chat.input"
        let source = try String(contentsOf: directory.appendingPathComponent(id + ".loom"), encoding: .utf8)
        let saved = LoomCompilation.compileWithModules
        defer { LoomCompilation.compileWithModules = saved }
        LoomCompilation.compileWithModules = { source, prelude, libraries, trust, modules, sourceID in
            (try LoomCompiler.compile(source, prelude: prelude, libraries: libraries, trust: trust, modules: modules, sourceID: sourceID), [:])
        }
        var resolver = LoomScreenResolver(directory: directory, prelude: LoomPrelude.telegram)
        resolver.libraries = LoomTelegramLibraries.registry()
        resolver.grantsAppAccess = true
        let bundled = try compile(id)
        let customized = source.replacingOccurrences(of: #""inputBottomInset": 12"#, with: #""inputBottomInset": 8"#)
        XCTAssertNotEqual(customized, source)
        XCTAssertNil(resolver.validate(id: id, source: customized, bundled: bundled))
        let paid = try compile("chat.input.paidstars")
        XCTAssertNotNil(resolver.overrideLibraries.violation(paid, trust: resolver.documentTrust))
    }

    private func runtime(_ name: String) throws -> (LoomRuntime, Sink) {
        let sink = Sink()
        let runtime = LoomRuntime(document: try compile(name), libraries: chatInputCallRegistry { [weak sink] name, args in sink?.emitted.append((name, args)) }, trust: .app)
        runtime.delegate = sink
        return (runtime, sink)
    }

    private func layout(_ runtime: LoomRuntime, size: CGSize) {
        _ = runtime.flush()
        let engine = LayoutEngine(measurer: FixedMeasurer())
        engine.scale = 2
        runtime.root.invalidateSubtreeLayout()
        engine.layout(runtime.root, in: size)
    }

    private func frames(_ runtime: LoomRuntime, under scope: String? = nil) -> [String: CGRect] {
        var result: [String: CGRect] = [:]
        func collect(_ element: Element, origin: CGPoint, inside: Bool) {
            let transparent = element.kind.isTransparent
            let frame = transparent ? CGRect(origin: origin, size: .zero) : element.frame.offsetBy(dx: origin.x, dy: origin.y)
            let inside = inside || element.style.id == scope
            if inside, !transparent, !element.style.id.isEmpty, result[element.style.id] == nil { result[element.style.id] = frame }
            for child in element.children { collect(child, origin: transparent ? origin : frame.origin, inside: inside) }
        }
        collect(runtime.root, origin: .zero, inside: scope == nil)
        return result
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        return root.children.lazy.compactMap { self.element(id, in: $0) }.first
    }

    private func initialState(_ document: Document) -> Value {
        var fields: [String: Value] = [:]
        for slot in document.state { fields[slot.name] = slot.initial }
        return .record(LoomRecord(fields))
    }

    private func row(key: String, kind: String, frame: CGRect, state: Value, clip: (rect: CGRect, radius: Double)? = nil, opacity: Double = 1, motion: (Double, String) = (0, "easeOut")) -> Value {
        let clipRect: CGRect = clip?.rect ?? frame
        let clipRadius: Double = clip?.radius ?? 0
        var fields: [String: Value] = [:]
        fields["key"] = .string(key)
        fields["kind"] = .string(kind)
        fields["x"] = .double(Double(frame.minX))
        fields["y"] = .double(Double(frame.minY))
        fields["w"] = .double(Double(frame.width))
        fields["h"] = .double(Double(frame.height))
        fields["d"] = .double(motion.0)
        fields["c"] = .string(motion.1)
        fields["o"] = .double(opacity)
        fields["od"] = .double(motion.0)
        fields["oc"] = .string(motion.1)
        fields["cl"] = .bool(clip != nil)
        fields["cx"] = .double(Double(clipRect.minX))
        fields["cy"] = .double(Double(clipRect.minY))
        fields["cw"] = .double(Double(clipRect.width))
        fields["ch"] = .double(Double(clipRect.height))
        fields["cr"] = .double(clipRadius)
        fields["st"] = state
        return .record(LoomRecord(fields))
    }

    private func open(_ runtime: LoomRuntime, rows: [Value], size: CGSize = CGSize(width: 600, height: 120), field: CGRect? = nil) {
        XCTAssertTrue(runtime.handle("document", [.record(LoomRecord(["on": .bool(true), "w": .double(size.width), "h": .double(size.height)]))]))
        XCTAssertTrue(runtime.handle("parts", [.list(rows)]))
        let f = field ?? .zero
        XCTAssertTrue(runtime.handle("field", [.record(LoomRecord(["on": .bool(field != nil), "x": .double(f.minX), "y": .double(f.minY), "w": .double(f.width), "h": .double(f.height)]))]))
        layout(runtime, size: size)
    }

    func testEveryPartKindRendersInsideItsFrame() throws {
        let (runtime, _) = try runtime("chat.input")
        var rows: [Value] = []
        for (index, entry) in Self.kinds.enumerated() {
            let document = try compile(entry.screen)
            rows.append(row(key: "k\(index)", kind: entry.kind, frame: CGRect(x: Double(index * 3), y: 10, width: 40, height: 40), state: initialState(document)))
        }
        open(runtime, rows: rows)
        let frames = frames(runtime)
        for (index, entry) in Self.kinds.enumerated() {
            let box = try XCTUnwrap(frames["k\(index).box"], "\(entry.kind): \(legacyBehaviors[0])")
            XCTAssertEqual(box, CGRect(x: Double(index * 3), y: 10, width: 40, height: 40), "\(entry.kind): \(legacyBehaviors[0])")
        }
    }

    func testDocumentRowsKeepLegacyOrder() throws {
        let (runtime, _) = try runtime("chat.input")
        let glass = try compile("chat.input.glass")
        let state = try compile("chat.input.state")
        open(runtime, rows: [
            row(key: "k1", kind: "glass", frame: CGRect(x: 0, y: 0, width: 600, height: 120), state: initialState(glass)),
            row(key: "k2", kind: "state", frame: CGRect(x: 12, y: 0, width: 576, height: 40), state: initialState(state)),
        ])
        let glassIndex = try XCTUnwrap(deepIndex("k1.box", runtime), legacyBehaviors[0])
        let stateIndex = try XCTUnwrap(deepIndex("k2.box", runtime), legacyBehaviors[0])
        XCTAssertLessThan(glassIndex, stateIndex, legacyBehaviors[0])
    }

    private func deepIndex(_ id: String, _ runtime: LoomRuntime) -> Int? {
        var ids: [String] = []
        func walk(_ element: Element) {
            if !element.style.id.isEmpty { ids.append(element.style.id) }
            element.children.forEach(walk)
        }
        walk(runtime.root)
        return ids.firstIndex(of: id)
    }

    func testClippedPartsUseTheLegacyClipRect() throws {
        let (runtime, _) = try runtime("chat.input")
        let keyboard = try compile("chat.input.keyboard")
        let clip = CGRect(x: 16, y: 3, width: 568, height: 80)
        open(runtime, rows: [row(key: "k1", kind: "keyboard", frame: CGRect(x: 16, y: -20, width: 568, height: 150), state: initialState(keyboard), clip: (clip, 16))])
        let frames = frames(runtime)
        XCTAssertEqual(frames["k1.clip"], clip, legacyBehaviors[1])
        XCTAssertEqual(frames["k1.box"], CGRect(x: 16, y: -20, width: 568, height: 150), legacyBehaviors[1])
        let container = try XCTUnwrap(element("k1.clip", in: runtime.root), legacyBehaviors[1])
        XCTAssertTrue(container.style.clip, legacyBehaviors[1])
        XCTAssertEqual(container.style.cornerRadius, 16, legacyBehaviors[1])
    }

    private func assertParity(kind: String, screen: String, slots: [String: Value], size: CGSize, file: StaticString = #filePath, line: UInt = #line) throws {
        let standalone = LoomRuntime(document: try compile(screen), libraries: LoomTelegramLibraries.registry(), trust: .app)
        for (name, value) in slots { standalone.set(name, value) }
        layout(standalone, size: size)
        let expected = frames(standalone)
        XCTAssertFalse(expected.isEmpty, "\(kind): \(legacyBehaviors[2])", file: file, line: line)
        let (runtime, _) = try runtime("chat.input")
        var state = initialState(standalone.document)
        if case let .record(record) = state {
            state = .record(record.merging(slots))
        }
        let origin = CGPoint(x: 37, y: 11)
        open(runtime, rows: [row(key: "p", kind: kind, frame: CGRect(origin: origin, size: size), state: state)])
        let actual = frames(runtime)
        for (id, frame) in expected {
            let got = try XCTUnwrap(actual["p." + id], "\(kind) \(id): \(legacyBehaviors[2])", file: file, line: line)
            XCTAssertEqual(got.minX - origin.x, frame.minX, accuracy: 0.001, "\(kind) \(id) x", file: file, line: line)
            XCTAssertEqual(got.minY - origin.y, frame.minY, accuracy: 0.001, "\(kind) \(id) y", file: file, line: line)
            XCTAssertEqual(got.width, frame.width, accuracy: 0.001, "\(kind) \(id) width", file: file, line: line)
            XCTAssertEqual(got.height, frame.height, accuracy: 0.001, "\(kind) \(id) height", file: file, line: line)
        }
    }

    func testPartsMatchTheirScreens() throws {
        try assertParity(kind: "state", screen: "chat.input.state", slots: ["s": .record(LoomRecord([
            "kind": .string("action"), "mode": .string("accent"), "title": .string("Join"), "key": .int(1), "weight": .string("medium"),
            "color": .string("#ffffffff"), "accent": .string("#3390ecff"), "accentPressed": .string("#3390eccc"),
            "x": .double(240), "y": .double(11), "tw": .double(60), "cx": .double(100), "cw": .double(376), "ch": .double(40), "w": .double(576), "h": .double(40),
        ]))], size: CGSize(width: 576, height: 40))
        try assertParity(kind: "botmenu", screen: "chat.input.botmenu", slots: ["s": .record(LoomRecord([
            "w": .double(110), "h": .double(40), "fx": .double(3), "fy": .double(3), "fw": .double(104), "fh": .double(34), "fill": .string("accent"),
            "title": .string("Menu"), "fg": .string("white"), "tx": .double(38), "ty": .double(11), "motion": .record(LoomRecord(["duration": .double(0)])),
        ]))], size: CGSize(width: 110, height: 40))
        try assertParity(kind: "slowmode", screen: "chat.input.slowmode", slots: ["s": .record(LoomRecord([
            "text": .string("0:42"), "color": .string("text"), "x": .double(6), "y": .double(12), "w": .double(40), "h": .double(40),
        ]))], size: CGSize(width: 40, height: 40))
        try assertParity(kind: "iconbutton", screen: "chat.input.iconbutton", slots: ["s": .record(LoomRecord([
            "icon": .string("icon.attach"), "iw": .double(24), "ih": .double(24), "tap": .bool(true), "press": .double(1.03),
        ]))], size: CGSize(width: 40, height: 40))
        try assertParity(kind: "sendas", screen: "chat.input.sendas", slots: ["s": .record(LoomRecord([
            "w": .double(34), "h": .double(34), "d": .double(0.3),
            "items": .list([.record(LoomRecord(["key": .int(1), "avatar": .string("a"), "side": .double(30), "scale": .double(1), "ks": .list([.double(1), .double(1)]), "kt": .list([.double(0), .double(1)]), "since": .double(0), "x": .double(2), "y": .double(2)]))]),
        ]))], size: CGSize(width: 34, height: 34))
    }

    func testAttachmentMenuUsesTheMovingButtonBounds() throws {
        let (runtime, sink) = try runtime("chat.input")
        let state = Value.record([
            "s": .record(["icon": "icon.attach", "iw": .int(24), "ih": .int(24),
                          "tap": .bool(true), "press": .int(1), "role": "attach"]),
        ])
        let first = CGRect(x: 12, y: 30, width: 40, height: 40)
        open(runtime, rows: [row(key: "attachment", kind: "iconbutton", frame: first, state: state)])
        let id = "attachment.button"
        let button = try XCTUnwrap(element(id, in: runtime.root))
        XCTAssertEqual(frames(runtime)[id], first)
        runtime.perform(action: try XCTUnwrap(button.style.onMenu), on: button)
        XCTAssertEqual(sink.emitted.map(\.0), ["chatInputAttach.menu"])

        let second = CGRect(x: 28, y: 18, width: 40, height: 40)
        open(runtime, rows: [row(key: "attachment", kind: "iconbutton", frame: second, state: state)], size: CGSize(width: 360, height: 120))
        XCTAssertEqual(frames(runtime)[id], second)
        open(runtime, rows: [])
        XCTAssertNil(element(id, in: runtime.root))
    }

    func testPartEventsCallTheirRoleLibrary() throws {
        let (runtime, sink) = try runtime("chat.input")
        let state = try compile("chat.input.state")
        var value = initialState(state)
        if case let .record(record) = value {
            value = .record(record.merging(["s": .record(LoomRecord([
                "kind": .string("action"), "mode": .string("plain"), "title": .string("Unmute"), "key": .int(3), "weight": .string("regular"),
                "color": .string("text"), "accent": .string("accent"), "accentPressed": .string("accent"),
                "x": .double(10), "y": .double(10), "tw": .double(60), "cx": .double(0), "cw": .double(200), "ch": .double(40), "w": .double(200), "h": .double(40),
            ]))]))
        }
        open(runtime, rows: [row(key: "k7", kind: "state", frame: CGRect(x: 0, y: 0, width: 200, height: 40), state: value)])
        let title = try XCTUnwrap(element("k7.title.3", in: runtime.root), legacyBehaviors[3])
        runtime.perform(action: try XCTUnwrap(title.style.onTap, legacyBehaviors[3]), on: title)
        XCTAssertEqual(sink.emitted.first?.0, "chatInputState.action", legacyBehaviors[3])
        XCTAssertEqual(sink.emitted.first?.1, [], legacyBehaviors[3])
    }

    func testTextFieldIsTheHostedRichEditor() throws {
        let (runtime, _) = try runtime("chat.input")
        open(runtime, rows: [], field: CGRect(x: 62, y: 12, width: 464, height: 40))
        let field = try XCTUnwrap(element("chat.input.text", in: runtime.root), legacyBehaviors[4])
        XCTAssertEqual(field.kind, .textField, legacyBehaviors[4])
        XCTAssertEqual(frames(runtime)["chat.input.text"], CGRect(x: 62, y: 12, width: 464, height: 40), legacyBehaviors[4])
        XCTAssertTrue(runtime.handle("field", [.record(LoomRecord(["on": .bool(false), "x": .double(0), "y": .double(0), "w": .double(0), "h": .double(0)]))]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        XCTAssertNil(element("chat.input.text", in: runtime.root), legacyBehaviors[4])
    }

    func testMenuPicksHaveHandlers() throws {
        let document = try compile("chat.input")
        let names = Set(document.handlers.map(\.name))
        XCTAssertTrue(names.isSuperset(of: ["accessoryPicked", "chipsPicked", "stagedPicked"]), legacyBehaviors[5])
        XCTAssertTrue(names.isSuperset(of: ["update", "document", "parts", "field"]), legacyBehaviors[0])
    }

    func testSwitchOffDrawsNothing() throws {
        let (runtime, _) = try runtime("chat.input")
        layout(runtime, size: CGSize(width: 600, height: 120))
        let ids = Set(frames(runtime).keys)
        XCTAssertFalse(ids.contains("document.bounds"), legacyBehaviors[6])
        XCTAssertFalse(ids.contains("chat.input.text"), legacyBehaviors[6])
        XCTAssertTrue(ids.contains("content"), legacyBehaviors[6])
    }

    private func member(_ id: String, _ frame: CGRect, on: Bool = true, usesDefaultTint: Bool = false) -> Value {
        .record(LoomRecord(["id": .string(id), "on": .bool(on), "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height), "d": .double(0), "c": .string("easeOut"), "defaultTint": .bool(usesDefaultTint)]))
    }

    private func glass(on: Bool, members: [Value]) -> Value {
        .record(LoomRecord(["on": .bool(on), "w": .double(600), "h": .double(120), "tint": .list([.double(1), .double(1), .double(1), .double(0.4)]), "appearance": .string(""), "members": .list(members)]))
    }

    func testInputGlassIsOneGroupBehindTheParts() throws {
        let (runtime, _) = try runtime("chat.input")
        let slow = try compile("chat.input.slowmode")
        open(runtime, rows: [row(key: "k1", kind: "slowmode", frame: CGRect(x: 548, y: 68, width: 40, height: 40), state: initialState(slow))])
        XCTAssertTrue(runtime.handle("glass", [glass(on: true, members: [
            member("glass.attach", CGRect(x: 12, y: 68, width: 40, height: 40)),
            member("glass.text", CGRect(x: 62, y: 68, width: 476, height: 40)),
            member("glass.voice", CGRect(x: 548, y: 68, width: 40, height: 40)),
            member("glass.botMenu", .zero, on: false),
            member("glass.keyboard", .zero, on: false),
            member("glass.delete", CGRect(x: 12, y: 68, width: 40, height: 40), usesDefaultTint: true),
        ])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        let frames = frames(runtime, under: "glass.group")
        XCTAssertEqual(frames["glass.text"], CGRect(x: 62, y: 68, width: 476, height: 40), legacyBehaviors[8])
        XCTAssertEqual(frames["glass.delete"], CGRect(x: 12, y: 68, width: 40, height: 40), legacyBehaviors[8])
        let group = try XCTUnwrap(element("glass.group", in: runtime.root), legacyBehaviors[8])
        var backdrops: [String: LoomRecord] = [:]
        group.forEachDescendant { element in
            if case let .record(backdrop) = element.style.backdrop {
                backdrops[element.style.id] = backdrop
            }
        }
        let textGlass = try XCTUnwrap(backdrops["glass.text"])
        let deleteGlass = try XCTUnwrap(backdrops["glass.delete"])
        XCTAssertEqual(textGlass["tint"], .list([.double(1), .double(1), .double(1), .double(0.4)]))
        XCTAssertEqual(deleteGlass["tint"] ?? .null, .null)
        XCTAssertNil(frames["glass.botMenu"], legacyBehaviors[8])
        XCTAssertLessThan(try XCTUnwrap(deepIndex("glass.group", runtime)), try XCTUnwrap(deepIndex("k1.box", runtime)), legacyBehaviors[8])
        XCTAssertTrue(runtime.handle("glass", [glass(on: false, members: [member("glass.text", CGRect(x: 62, y: 68, width: 476, height: 40))])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        XCTAssertNil(element("glass.group", in: runtime.root), legacyBehaviors[8])
    }

    private func textLock(on: Bool = true, boost: Bool, allowed: [String]) -> Value {
        .record(LoomRecord([
            "on": .bool(on), "x": .double(74), "y": .double(12), "w": .double(400), "h": .double(40),
            "boost": .bool(boost), "allowed": .list(allowed.map(Value.string)), "color": .string("#8e8e93ff"),
        ]))
    }

    func testTextLockExplainsAllowedKindsOrOpensBoost() throws {
        let behaviors = [
            "Where a group bans text but allows other messages, the text field shows a lock and Text is not Allowed over it",
            "A click on the lock lists what the group still allows, as iOS does; with nothing allowed it says that sending messages is not allowed",
            "A click opens the boost flow instead when boosting the group lifts the text ban, and the cover reads as that action",
            "Pasting text into the locked field answers with the same hint, and never opens the boost flow by itself",
        ]
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementAction("chatInputDisallow.tap") { _, _ in calls.append("boost") }
        libraries.implementAction("ui.toast") { args, _ in calls.append("toast:" + args[0].text) }
        let strings = DefaultEnvironment(strings: [
            "Channel.Persmission.MessageBlock": "Text is not Allowed",
            "Channel.Persmission.Denied.SendMessages.DefaultRestrictedText": "Sending messages is not allowed in this group.",
            "Chat.SendAllowedContentText": "The admins of this group only allow to send %@.",
            "Chat.SendAllowedContentTypePhoto": "photos",
            "Chat.SendAllowedContentTypeVideo": "videos",
            "Chat.SendAllowedContentTypeSticker": "stickers & GIFs",
            "BoostGroup.ChatInput.Action": "Boost this group to send messages",
        ])
        let runtime = LoomRuntime(document: try compile("chat.input"), environment: strings, libraries: libraries, trust: .app)
        open(runtime, rows: [], field: CGRect(x: 62, y: 12, width: 464, height: 40))
        XCTAssertTrue(runtime.handle("disallow", [textLock(boost: false, allowed: ["photo", "video", "sticker"])]))
        layout(runtime, size: CGSize(width: 600, height: 120))

        let overlay = try XCTUnwrap(element("chat.input.disallow", in: runtime.root), behaviors[0])
        XCTAssertEqual(frames(runtime)["chat.input.disallow"], CGRect(x: 74, y: 12, width: 400, height: 40), behaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("chat.input.disallow.lock", in: runtime.root)).style.image, "icon.menuLock", behaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("chat.input.disallow.text", in: runtime.root)).style.text, "Text is not Allowed", behaviors[0])
        XCTAssertEqual(overlay.style.cursor, "arrow", behaviors[1])
        let hint = "The admins of this group only allow to send photos, videos, stickers & GIFs."
        XCTAssertEqual(overlay.style.accessibilityLabel, hint, behaviors[1])
        runtime.perform(action: try XCTUnwrap(overlay.style.onTap), on: overlay)
        XCTAssertEqual(calls, ["toast:" + hint], behaviors[1])

        XCTAssertTrue(runtime.handle("disallowTap", [.bool(true)]))
        XCTAssertEqual(calls, ["toast:" + hint, "toast:" + hint], behaviors[3])

        calls.removeAll()
        XCTAssertTrue(runtime.handle("disallow", [textLock(boost: false, allowed: [])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        let empty = try XCTUnwrap(element("chat.input.disallow", in: runtime.root))
        runtime.perform(action: try XCTUnwrap(empty.style.onTap), on: empty)
        XCTAssertEqual(calls, ["toast:Sending messages is not allowed in this group."], behaviors[1])

        calls.removeAll()
        XCTAssertTrue(runtime.handle("disallow", [textLock(boost: true, allowed: ["photo"])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        let boostable = try XCTUnwrap(element("chat.input.disallow", in: runtime.root))
        XCTAssertEqual(boostable.style.cursor, "pointingHand", behaviors[2])
        XCTAssertEqual(boostable.style.accessibilityLabel, "Boost this group to send messages", behaviors[2])
        runtime.perform(action: try XCTUnwrap(boostable.style.onTap), on: boostable)
        XCTAssertEqual(calls, ["boost"], behaviors[2])
        XCTAssertTrue(runtime.handle("disallowTap", [.bool(true)]))
        XCTAssertEqual(calls, ["boost", "toast:The admins of this group only allow to send photos."], behaviors[3])

        XCTAssertTrue(runtime.handle("disallow", [textLock(on: false, boost: false, allowed: [])]))
        layout(runtime, size: CGSize(width: 600, height: 120))
        XCTAssertNil(element("chat.input.disallow", in: runtime.root))
    }

    func testKeyboardRowScrollsInsideItsViewport() throws {
        let (runtime, _) = try runtime("chat.input")
        let keyboard = try compile("chat.input.keyboard")
        var record = row(key: "k1", kind: "keyboard", frame: CGRect(x: 16, y: 3, width: 568, height: 80), state: initialState(keyboard), clip: nil)
        if case let .record(fields) = record { record = .record(fields.merging(["vh": .double(150), "cr": .double(16)])) }
        open(runtime, rows: [record])
        XCTAssertEqual(frames(runtime)["k1.scroll"], CGRect(x: 16, y: 3, width: 568, height: 80))
        XCTAssertEqual(try XCTUnwrap(element("k1.scroll", in: runtime.root)).kind.isScroll, true)
    }

    func testFadeUsesRowOpacityAndTiming() throws {
        let (runtime, _) = try runtime("chat.input")
        let slow = try compile("chat.input.slowmode")
        open(runtime, rows: [row(key: "k1", kind: "slowmode", frame: CGRect(x: 0, y: 0, width: 40, height: 40), state: initialState(slow), opacity: 0, motion: (0.2, "easeOut"))])
        let fade = try XCTUnwrap(element("k1.fade", in: runtime.root), legacyBehaviors[7])
        XCTAssertEqual(fade.style.opacity, 0, accuracy: 0.0001, legacyBehaviors[7])
    }
}
