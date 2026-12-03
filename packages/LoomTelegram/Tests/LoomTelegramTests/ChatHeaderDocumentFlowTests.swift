import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderDocumentFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The whole header is one document: the back button, title pill, right cluster, panel stack and inline pinned bubble are glass members of one blending group (spacing 5) in legacy add order: cluster, pill, back, panels, pinned",
        "The back, pill and cluster bubbles spring and stretch on press like ImageButton / TitlePillView / RightActionsCluster (GlassTouchEffect); the panel and inline pinned glass are pressed by the host so child controls keep their own feedback, and they fade out over 0.2 s (mergeGlassOnRemoval)",
        "ChatHeaderController stacks the panels top to bottom as monoforum, group call, primary, translate, bot ad / bot manager, each at the sum of the heights above it",
        "ChatHeaderController draws a 1 pt separator (text at 0.05) at the bottom of every stacked panel but the last",
        "A panel added with animation fades in over 0.2 s at its final position and a removed one fades out over 0.2 s; without animation both are immediate",
        "The panel glass is 1 pt narrower on each side than the panel container (glassTargetFrame); the panels keep the container's full width",
        "Every click keeps its legacy handler: back and the left edge handle run backHandler, the avatar runs avatarHandler, the rest of the pill runs titleHandler, the cluster buttons and the panels run their own handlers",
        "The pinned message, translate bar and Share My Info move into their own glass bubble beside the title when the bar has room (inlinePinnedMessageFrame)",
        "The search header is the search row with the saved message tags strip 12 pt in from each side at y 35",
        "Part images come from the part's own image source; theme icons stay theme icons",
        "VoiceOver reads the pill as one button labelled with the title and valued with the status, with the avatar as a custom action; the decorative left edge handle and badge are hidden",
        "The unread badge on the avatar is a 16 pt red capsule 4 pt left of and 5 pt above the avatar, at least 16 pt wide",
        "Opening and closing a story zooms from the title avatar (ChatController storyTransitionControl), so the drawn avatar is found under the title part's key",
        "Bars that are there when a chat opens (pinned message, translate, group call, report or add contact, join requests, bot ad) are drawn in place without any animation; only a bar shown or hidden while the chat is open fades",
    ]

    private final class Calls {
        var all: [String] = []
    }

    private func frame(_ rect: CGRect?, _ extra: [String: Value] = [:]) -> Value {
        var fields: [String: Value] = [
            "shown": .bool(rect != nil),
            "x": .double(Double(rect?.minX ?? 0)), "y": .double(Double(rect?.minY ?? 0)),
            "w": .double(Double(rect?.width ?? 0)), "h": .double(Double(rect?.height ?? 0)),
        ]
        for (key, value) in extra { fields[key] = value }
        return .record(fields)
    }

    private func bar(back: CGRect? = CGRect(x: 12, y: 12, width: 40, height: 40), edge: CGRect? = nil, pill: CGRect? = CGRect(x: 62, y: 12, width: 396, height: 40), cluster: CGRect? = CGRect(x: 468, y: 12, width: 120, height: 40), badge: CGRect? = nil, height: Double = 98) -> Value {
        .record([
            "on": .bool(true),
            "height": .double(height),
            "tint": .list([.double(1), .double(1), .double(1), .double(0.4)]),
            "appearance": .string(""),
            "duration": .double(0.2),
            "curve": .string("easeOut"),
            "back": frame(back, ["label": .string("Back")]),
            "edge": frame(edge),
            "pill": frame(pill, ["ax": .double(4), "ay": .double(4), "aw": .double(32), "ah": .double(32)]),
            "cluster": frame(cluster),
            "badge": frame(badge, ["text": .string("3"), "color": .string("#ff3b30")]),
        ])
    }

    private func slot(_ key: String, _ kind: String, h: Double, tags: String = "", fade: String = "fade/0.2|fade/0.2") -> Value {
        .record(["key": .string(key), "kind": .string(kind), "tags": .string(tags), "h": .double(h), "fade": .string(fade)])
    }

    private func stack(_ slots: [Value], frame: CGRect = CGRect(x: 12, y: 62, width: 576, height: 36), exit: String = "|fade/0.2") -> Value {
        .record([
            "shown": .bool(true),
            "x": .double(frame.minX), "y": .double(frame.minY), "h": .double(frame.height),
            "duration": .double(0.2), "curve": .string("easeOut"), "exit": .string(exit), "border": .double(1),
            "slots": .list(slots),
        ])
    }

    private func inline(_ key: String, _ kind: String, frame: CGRect) -> Value {
        .record([
            "shown": .bool(true),
            "x": .double(frame.minX), "y": .double(frame.minY), "w": .double(frame.width), "h": .double(frame.height),
            "duration": .double(0.2), "curve": .string("easeOut"), "exit": .string("|fade/0.2"),
            "slot": .record(["key": .string(key), "kind": .string(kind), "tags": .string("")]),
        ])
    }

    private func button(_ id: String) -> Value {
        .record(["id": .string(id), "title": .string(id), "color": .string("text"), "icon": .string(""), "highlight": .string("")])
    }

    private var actions: Value {
        .record(["buttons": .list([button("add"), button("block")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(35), "fit": .bool(false), "status": .list([]), "statusY": .double(0)])
    }

    private var pinned: Value {
        .record(["dismiss": .string("chatHeaderCluster:dismiss:1"), "dismissWidth": .double(16), "dismissHeight": .double(16), "dismissY": .double(12), "dismissLabel": .string("Close"), "showDismiss": .bool(true),
                 "button": .string(""), "buttonWidth": .double(0), "buttonHeight": .double(0), "buttonY": .double(0), "tasks": .bool(false), "label": .string("Pinned"), "preview": .bool(false), "items": .list([])])
    }

    private var translate: Value {
        .record(["text": .string("Translate"), "lines": .list([.record(["key": .double(1), "text": .string("Translate"), "y": .double(0), "alpha": .double(1), "duration": .double(0), "curve": .string("easeOut")])]),
                 "translated": .bool(false), "actionsWidth": .double(20), "actionsY": .double(8), "height": .double(36), "width": .double(0), "resize": .double(0), "resizeCurve": .string("easeOut")])
    }

    private var cluster: Value {
        .record(["buttons": .list([
            .record(["id": .string("call"), "icon": .string("chatHeaderCluster:call:1"), "w": .double(24), "h": .double(24), "label": .string("Call"), "value": .string(""), "morph": .string("call")]),
            .record(["id": .string("menu"), "icon": .string("chatHeaderCluster:menu:2"), "w": .double(24), "h": .double(24), "label": .string("More"), "value": .string(""), "morph": .string("menu")]),
        ]), "done": .bool(false), "duration": .double(0.2)])
    }

    private func load(_ states: [String: Value], width: CGFloat = 600, height: CGFloat = 98) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chat.header.stack.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, _ in {} }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.all.append(chatHeaderActionDescription(action, arguments)) }
        libraries.implementAction("chatHeader.dismiss") { _, _ in calls.all.append("dismiss") }
        libraries.implementAction("chatHeader.restartTopic") { _, _ in calls.all.append("restartTopic") }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        runtime.set("stackWidth", .double(Double(width - 24)))
        for (name, value) in states {
            runtime.set(name, value)
        }
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: height))
        return (runtime, calls)
    }

    private func element(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func members(_ root: Element) -> [String] {
        guard let group = element("glassGroup", in: root) else { return [] }
        var ids: [String] = []
        group.forEachDescendant { element in
            if element.style.id.hasPrefix("glass.") { ids.append(String(element.style.id.dropFirst("glass.".count))) }
        }
        return ids
    }

    private func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(fields) = value else { return nil }
        return fields[key]
    }

    private func tap(_ id: String, in runtime: LoomRuntime, calls: Calls, file: StaticString = #filePath, line: UInt = #line) throws -> [String] {
        let target = try XCTUnwrap(element(id, in: runtime.root), "no element \(id)", file: file, line: line)
        let handler = try XCTUnwrap(target.style.onTap, "\(id) has no tap", file: file, line: line)
        calls.all.removeAll()
        runtime.perform(action: handler, on: target)
        _ = runtime.flush()
        return calls.all
    }

    private var fullStack: [String: Value] {
        [
            "doc": bar(height: 62 + 40 + 40 + 36 + 36 + 40),
            "cluster": cluster,
            "stack": stack([
                slot("p1", "monoforum", h: 40),
                slot("p2", "groupcall", h: 40),
                slot("p3", "actions", h: 36),
                slot("p4", "translate", h: 36),
                slot("p5", "botmanager", h: 40),
            ], frame: CGRect(x: 12, y: 62, width: 576, height: 192)),
            "parts": .record([
                "p1": .record(["toggle": .string(""), "toggleW": .double(0), "toggleH": .double(0), "textY": .double(10), "tabs": .list([]), "selected": .int(-1), "movable": .list([.int(0), .int(0)])]),
                "p2": .record(["title": .string("Voice Chat"), "titleY": .double(4), "members": .list([]), "membersLabel": .string(""), "rollUp": .bool(true), "membersY": .double(20), "avatars": .list([]), "avatarsShown": .bool(true), "dim": .bool(false), "joinShown": .bool(true), "joinActive": .bool(true), "join": .string("Join"), "joinWidth": .double(60), "joinHeight": .double(24), "joinY": .double(8), "timer": .string(""), "timerSegments": .list([]), "timerAxis": .list([.double(1), .double(1)]), "timerWidth": .double(0), "timerX": .double(0), "timerTextY": .double(0)]),
                "p3": actions,
                "p4": translate,
                "p5": .record(["avatar": .string("peer:1"), "title": .string("Bot"), "status": .string("Full access"), "stop": .string("Stop"), "showStop": .bool(true), "stopWidth": .double(50), "stopHeight": .double(24), "setupWidth": .double(20), "setupY": .double(10)]),
            ]),
        ]
    }

    func testBarAndPanelsAreOneBlendingGroupInLegacyAddOrder() throws {
        var states = fullStack
        states["inline"] = inline("p6", "pinned", frame: CGRect(x: 300, y: 12, width: 158, height: 40))
        if case var .record(parts)? = states["parts"] {
            parts["p6"] = pinned
            states["parts"] = .record(parts)
        }
        let (runtime, _) = try load(states, height: 254)
        let group = try XCTUnwrap(element("glassGroup", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(group.style.glassGroup, 5, legacyBehaviors[0])
        XCTAssertEqual(members(runtime.root), ["cluster", "pill", "back", "panels", "pinned"], legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.cluster", in: runtime.root)).frame, CGRect(x: 468, y: 12, width: 120, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.pill", in: runtime.root)).frame, CGRect(x: 62, y: 12, width: 396, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.back", in: runtime.root)).frame, CGRect(x: 12, y: 12, width: 40, height: 40), legacyBehaviors[0])
        XCTAssertEqual(try XCTUnwrap(element("glass.pinned", in: runtime.root)).frame, CGRect(x: 300, y: 12, width: 158, height: 40), legacyBehaviors[7])
        XCTAssertNotNil(element("p6|open", in: runtime.root), legacyBehaviors[7])
    }

    func testBarBubblesPressLikeLegacyButtonsAndPanelsFade() throws {
        var states = fullStack
        states["inline"] = inline("p6", "pinned", frame: CGRect(x: 300, y: 12, width: 158, height: 40))
        let (runtime, _) = try load(states, height: 254)
        for id in ["cluster", "pill", "back"] {
            let backdrop = try XCTUnwrap(element("glass." + id, in: runtime.root)).style.backdrop
            XCTAssertEqual(field(backdrop, "material"), .string("glass"), legacyBehaviors[1])
            XCTAssertEqual(field(backdrop, "interactive"), .bool(true), legacyBehaviors[1])
            XCTAssertEqual(field(backdrop, "radius")?.asDouble, 20, legacyBehaviors[1])
        }
        for id in ["panels", "pinned"] {
            let glass = try XCTUnwrap(element("glass." + id, in: runtime.root))
            XCTAssertNotEqual(field(glass.style.backdrop, "interactive"), .bool(true), legacyBehaviors[1])
            XCTAssertEqual(field(glass.style.backdrop, "fadesOut"), .bool(true), legacyBehaviors[1])
            XCTAssertEqual(glass.style.transition, "|fade/0.2", legacyBehaviors[1])
        }
    }

    func testPanelsStackInLegacyOrderWithSeparators() throws {
        let (runtime, _) = try load(fullStack, height: 254)
        let expected: [(String, CGFloat, CGFloat)] = [("p1", 0, 40), ("p2", 40, 40), ("p3", 80, 36), ("p4", 116, 36), ("p5", 152, 40)]
        for (key, y, h) in expected {
            let slot = try XCTUnwrap(element("slot." + key, in: runtime.root), legacyBehaviors[2])
            XCTAssertEqual(slot.frame, CGRect(x: -1, y: y, width: 576, height: h), "\(key): \(legacyBehaviors[2])")
        }
        XCTAssertNotNil(element("p1|toggle", in: runtime.root), legacyBehaviors[2])
        XCTAssertNotNil(element("p2|join", in: runtime.root), legacyBehaviors[2])
        XCTAssertNotNil(element("p3|add", in: runtime.root), legacyBehaviors[2])
        XCTAssertNotNil(element("p4|translate", in: runtime.root), legacyBehaviors[2])
        XCTAssertNotNil(element("p5|manage", in: runtime.root), legacyBehaviors[2])
        for (key, y) in [("p1", 40), ("p2", 80), ("p3", 116), ("p4", 152)] {
            let separator = try XCTUnwrap(element("separator." + key, in: runtime.root), legacyBehaviors[3])
            XCTAssertEqual(separator.frame, CGRect(x: -1, y: CGFloat(y), width: 576, height: 1), legacyBehaviors[3])
        }
        XCTAssertNil(element("separator.p5", in: runtime.root), legacyBehaviors[3])
    }

    func testPanelsFadeOnlyWhenAnimated() throws {
        let (animated, _) = try load(fullStack, height: 254)
        XCTAssertEqual(try XCTUnwrap(element("slot.p3", in: animated.root)).style.transition, "fade/0.2|fade/0.2", legacyBehaviors[4])
        var states = fullStack
        states["stack"] = stack([slot("p3", "actions", h: 36, fade: "")], exit: "")
        let (immediate, _) = try load(states)
        XCTAssertEqual(try XCTUnwrap(element("slot.p3", in: immediate.root)).style.transition, "", legacyBehaviors[4])
        XCTAssertEqual(try XCTUnwrap(element("glass.panels", in: immediate.root)).style.transition, "", legacyBehaviors[4])
    }

    func testPanelGlassIsInsetAndPanelsKeepTheContainerWidth() throws {
        var states = fullStack
        states["stack"] = stack([slot("p3", "actions", h: 36)])
        let (runtime, _) = try load(states)
        XCTAssertEqual(try XCTUnwrap(element("glass.panels", in: runtime.root)).frame, CGRect(x: 13, y: 62, width: 574, height: 36), legacyBehaviors[5])
        XCTAssertEqual(try XCTUnwrap(element("slot.p3", in: runtime.root)).frame.width, 576, legacyBehaviors[5])
    }

    func testWidthOnlyUpdateKeepsTheBarAndPanelElements() throws {
        let slots = [slot("p3", "actions", h: 36, fade: "")]
        var states = fullStack
        states["stack"] = stack(slots, exit: "")
        let (runtime, _) = try load(states)
        let bar = try XCTUnwrap(element("glass.pill", in: runtime.root))
        let barFrame = bar.frame
        let panel = try XCTUnwrap(element("slot.p3", in: runtime.root))
        let button = try XCTUnwrap(element("p3|add", in: runtime.root))
        let buttonWidth = button.frame.width
        let glass = try XCTUnwrap(element("glass.panels", in: runtime.root))

        runtime.set("stackWidth", .double(536))
        let update = runtime.flush()
        XCTAssertTrue(update.removed.isEmpty)
        XCTAssertFalse(update.changed.contains { $0 === bar })
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 600, height: 98))
        XCTAssertTrue(element("slot.p3", in: runtime.root) === panel)
        XCTAssertTrue(element("p3|add", in: runtime.root) === button)
        XCTAssertTrue(element("glass.panels", in: runtime.root) === glass)
        XCTAssertEqual(bar.frame, barFrame)
        XCTAssertEqual(glass.frame, CGRect(x: 13, y: 62, width: 534, height: 36))
        XCTAssertEqual(panel.frame, CGRect(x: -1, y: 0, width: 536, height: 36))
        XCTAssertEqual(button.frame.width, buttonWidth - 20)
    }

    func testAPanelAddedAboveAPanelLaidOutWithoutMotionMovesThatPanelsContent() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chat.header.stack.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, _ in {} }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        let requests = Value.record(["avatars": .list([]), "count": .double(0), "title": .string("238 Join Requests"), "titleWidth": .double(100), "dismissWidth": .double(16), "dismissY": .double(10)])
        let heights: [String: Double] = ["pin": 40, "req": 36, "tr": 36]
        let kinds: [String: String] = ["pin": "pinned", "req": "pendingrequests", "tr": "translate"]
        func record(_ keys: [String], animated: Bool) -> Value {
            let total = keys.reduce(0) { $0 + heights[$1]! }
            let slots = keys.map { slot($0, kinds[$0]!, h: heights[$0]!, fade: animated ? "fade/0.2|fade/0.2" : "") }
            var value = stack(slots, frame: CGRect(x: 12, y: 62, width: 576, height: total), exit: animated ? "|fade/0.2" : "")
            if !animated, case var .record(fields) = value {
                fields["duration"] = .double(0)
                value = .record(fields)
            }
            return value
        }
        let sequences: [[[String]]] = [
            [["tr"], ["req", "tr"]],
            [["req"], ["req", "tr"]],
            [["pin"], ["pin", "tr"]],
            [["tr"], ["pin", "tr"]],
            [["req"], ["pin", "req"]],
            [["tr"], ["pin", "req", "tr"], ["req", "tr"], ["tr"], ["req", "tr"]],
        ]
        for sequence in sequences {
            var context = LoomUIContext(theme: .light, localize: { $0 })
            context.libraries = libraries
            var initial = fullStack
            initial["parts"] = .record(["pin": pinned, "req": requests, "tr": translate])
            initial["stack"] = record(sequence[0], animated: false)
            initial["stackWidth"] = .double(576)
            initial["width"] = .double(600)
            let view = LoomView(document: try Document(data: document.encoded()), context: context, initialState: initial, frame: CGRect(x: 0, y: 0, width: 600, height: 62), trust: .app)
            view.keepsLayoutOnResize = true
            view.updateNow()
            var currentWidth = 576.0
            for (step, keys) in sequence.enumerated() {
                let height = 62 + keys.reduce(0) { $0 + heights[$1]! }
                let resized = currentWidth == 576 ? 536.0 : 576.0
                defer { currentWidth = resized }
                for width in [currentWidth, resized] {
                    view.runtime.set("doc", bar(height: height))
                    var moving = translate
                    if step > 0, case var .record(fields) = moving {
                        fields["resize"] = .double(0.2)
                        fields["width"] = .double(width)
                        moving = .record(fields)
                    }
                    view.runtime.set("parts", .record(["pin": pinned, "req": requests, "tr": moving]))
                    view.runtime.set("stack", record(keys, animated: step > 0))
                    view.runtime.set("stackWidth", .double(width))
                    view.frame = CGRect(x: 0, y: 0, width: 600, height: height)
                    if view.hasPendingUpdate { view.updateNow() }
                    let glass = try XCTUnwrap(view.element(id: "glass.panels")?.renderObject as? CALayer)
                    var y: CGFloat = 0
                    for key in keys {
                        let panel = try XCTUnwrap(view.element(id: "slot." + key), "\(sequence) step \(step): \(key)")
                        var drawn: [CALayer] = []
                        panel.forEachDescendant { if let layer = $0.renderObject as? CALayer { drawn.append(layer) } }
                        XCTAssertFalse(drawn.isEmpty, "\(sequence) step \(step): \(key)")
                        let top = drawn.map { $0.convert($0.bounds, to: glass).minY }.min() ?? -1
                        XCTAssertGreaterThanOrEqual(top, y, "\(sequence) step \(step) width \(width): \(key) \(legacyBehaviors[2])")
                        XCTAssertLessThan(top, y + CGFloat(heights[key]!), "\(sequence) step \(step) width \(width): \(key) \(legacyBehaviors[2])")
                        y += CGFloat(heights[key]!)
                    }
                }
            }
        }
    }

    func testClicksKeepTheirLegacyHandlers() throws {
        var states = fullStack
        states["stack"] = stack([slot("p3", "actions", h: 36)])
        let (runtime, calls) = try load(states)
        XCTAssertEqual(try tap("glass.back", in: runtime, calls: calls), ["bar|goBack"], legacyBehaviors[6])
        XCTAssertEqual(try tap("glass.pill", in: runtime, calls: calls), ["bar|openTitle"], legacyBehaviors[6])
        XCTAssertEqual(try tap("bar|avatar", in: runtime, calls: calls), ["bar|openAvatar"], legacyBehaviors[6])
        XCTAssertEqual(try tap("cluster|call", in: runtime, calls: calls), ["cluster|call"], legacyBehaviors[6])
        XCTAssertEqual(try tap("cluster|menu", in: runtime, calls: calls), ["cluster|clusterMenu"], legacyBehaviors[6])
        XCTAssertEqual(try tap("p3|add", in: runtime, calls: calls), ["p3|addContact"], legacyBehaviors[6])
        XCTAssertEqual(try tap("p3|block", in: runtime, calls: calls), ["p3|blockContact"], legacyBehaviors[6])
        XCTAssertEqual(try tap("p3|dismiss", in: runtime, calls: calls), ["dismiss"], legacyBehaviors[6])
        let avatar = try XCTUnwrap(element("bar|avatar", in: runtime.root))
        XCTAssertEqual(avatar.frame, CGRect(x: 4, y: 4, width: 32, height: 32), legacyBehaviors[6])
    }

    func testEdgeHandleReplacesTheBackButton() throws {
        let (runtime, calls) = try load(["doc": bar(back: nil, edge: CGRect(x: 0, y: 12, width: 12, height: 40), height: 62)], height: 62)
        XCTAssertNil(element("glass.back", in: runtime.root), legacyBehaviors[6])
        XCTAssertEqual(try tap("bar|edge", in: runtime, calls: calls), ["bar|goBack"], legacyBehaviors[6])
        XCTAssertEqual(try XCTUnwrap(element("bar|edge", in: runtime.root)).style.accessibilityRole, "none", legacyBehaviors[10])
    }

    func testRestartTopicNeedsNoRecord() throws {
        let (runtime, calls) = try load(["doc": bar(), "stack": stack([slot("p9", "restarttopic", h: 36)])])
        XCTAssertEqual(try tap("p9|restart-topic", in: runtime, calls: calls), ["restartTopic"], legacyBehaviors[6])
    }

    func testSearchComposesTheRowAndTheTagsStrip() throws {
        let row: Value = .record(["searchWidth": .double(300), "buttons": .list([
            .record(["id": .string("prev"), "icon": .string("chatHeaderCluster:prev:3"), "w": .double(20), "h": .double(20), "y": .double(10), "enabled": .bool(true), "label": .string("Previous")]),
            .record(["id": .string("next"), "icon": .string("chatHeaderCluster:next:4"), "w": .double(20), "h": .double(20), "y": .double(10), "enabled": .bool(false), "label": .string("Next")]),
        ]), "count": .string(""), "countX": .double(0), "countY": .double(0), "countShown": .bool(false)])
        let tags: Value = .record(["chips": .list([]), "premium": .record(["shown": .bool(false)])])
        let (runtime, calls) = try load([
            "doc": bar(height: 137),
            "stack": stack([slot("p7", "search", h: 75, tags: "p8")], frame: CGRect(x: 12, y: 62, width: 576, height: 75)),
            "parts": .record(["p7": row, "p8": tags]),
        ], height: 137)
        XCTAssertNotNil(element("p7|field", in: runtime.root), legacyBehaviors[8])
        XCTAssertEqual(try tap("p7|prev", in: runtime, calls: calls), ["p7|previousSearchResult"], legacyBehaviors[8])
        XCTAssertTrue(try XCTUnwrap(element("p7|next", in: runtime.root)).style.disabled)
        XCTAssertEqual(try tap("p7|next", in: runtime, calls: calls), [])
        XCTAssertEqual(try XCTUnwrap(element("p7|prev", in: runtime.root)).style.image, "p7|chatHeaderCluster:prev:3", legacyBehaviors[9])
        var strip: Element?
        try XCTUnwrap(element("slot.p7", in: runtime.root)).forEachDescendant { element in
            if strip == nil, element.frame.minX == 12, element.frame.minY == 35, element.frame.width == 552 { strip = element }
        }
        XCTAssertNotNil(strip, legacyBehaviors[8])
    }

    func testPartImagesAreRoutedThroughTheirPart() throws {
        let (runtime, _) = try load(["doc": bar(), "cluster": cluster, "stack": stack([slot("p6", "pinned", h: 40)], frame: CGRect(x: 12, y: 62, width: 576, height: 40)), "parts": .record(["p6": pinned])], height: 102)
        var clusterImages: [String] = []
        try XCTUnwrap(element("glass.cluster", in: runtime.root)).forEachDescendant { element in
            if element.kind == .image { clusterImages.append(element.style.image) }
        }
        XCTAssertEqual(clusterImages.sorted(), ["cluster|chatHeaderCluster:call:1", "cluster|chatHeaderCluster:menu:2"], legacyBehaviors[9])
        XCTAssertEqual(try XCTUnwrap(element("p6|dismiss", in: runtime.root)).style.image, "p6|chatHeaderCluster:dismiss:1", legacyBehaviors[9])
        let (panels, _) = try load(["doc": bar(), "stack": stack([slot("p3", "actions", h: 36)]), "parts": .record(["p3": actions])])
        XCTAssertEqual(try XCTUnwrap(element("p3|dismiss", in: panels.root)).style.image, "icon.chatHeaderDismiss", legacyBehaviors[9])
    }

    func testPillReadsAsOneButton() throws {
        let (runtime, _) = try load([
            "doc": bar(),
            "pillAX": .record(["label": .string("Alice"), "value": .string("online"), "action": .string("Open Profile Photo")]),
        ], height: 62)
        let pill = try XCTUnwrap(element("glass.pill", in: runtime.root))
        XCTAssertEqual(pill.style.accessibilityRole, "button", legacyBehaviors[10])
        XCTAssertEqual(pill.style.accessibilityLabel, "Alice", legacyBehaviors[10])
        XCTAssertEqual(pill.style.accessibilityValue, .string("online"), legacyBehaviors[10])
        let frame = pill.frame
        runtime.set("pillAX", .record(["label": .string("Alice"), "value": .string("typing"), "action": .string("Open Profile Photo")]))
        let update = runtime.flush()
        XCTAssertFalse(update.needsLayout, legacyBehaviors[10])
        XCTAssertEqual(pill.frame, frame, legacyBehaviors[10])
        XCTAssertEqual(pill.style.accessibilityValue, .string("typing"), legacyBehaviors[10])
        XCTAssertNotEqual(runtime.root.style.accessibilityRole, "none", legacyBehaviors[10])
    }

    func testBadgeSitsOnTheAvatar() throws {
        let (runtime, _) = try load(["doc": bar(badge: CGRect(x: 62, y: 11, width: 16, height: 16))], height: 62)
        let badge = try XCTUnwrap(element("bar|badge", in: runtime.root), legacyBehaviors[11])
        XCTAssertEqual(badge.frame, CGRect(x: 62, y: 11, width: 16, height: 16), legacyBehaviors[11])
        XCTAssertEqual(badge.style.accessibilityRole, "none", legacyBehaviors[11])
    }

    func testDrawnTitleAvatarIsTaggedWithTheTitleKey() throws {
        let av: Value = .record([
            "mode": .string("drawn"), "image": .string("chatHeaderPart:avatar:1"), "size": .double(32), "side": .double(32), "inset": .double(0), "ia": .double(0),
            "ring": .record(["on": .bool(false)]), "holeOn": .bool(false), "holePath": .string("M0 0 H32 V32 H0 Z"), "holeW": .double(32), "holeH": .double(32), "holeY": .double(0),
            "liveOn": .bool(false), "live": .string(""),
        ])
        let title: Value = .record([
            "title": .string("Alice"), "titleColor": .string("text"), "titleX": .double(42), "titleY": .double(4), "status": .list([]), "statusShown": .bool(false), "statusY": .double(0), "shimmer": .bool(false), "baseX": .double(42),
            "avatarW": .double(32), "avatarH": .double(32), "avatarY": .double(4), "topic": .bool(false), "companions": .list([]),
            "leftW": .double(0), "leftH": .double(0), "leftY": .double(0), "lock": .string(""), "lockX": .double(0), "lockY": .double(0), "lockW": .double(0), "lockH": .double(0),
            "rightW": .double(0), "rightH": .double(0), "rightInset": .double(0), "activitiesW": .double(0), "activitiesH": .double(0), "activitiesY": .double(0),
            "act": .record(["on": .bool(false), "kind": .string("")]), "av": av, "mark": .record(["on": .bool(false), "image": .string("")]), "topicIcon": .record(["on": .bool(false), "image": .string("")]),
        ])
        let (runtime, _) = try load(["doc": bar(), "title": title], height: 62)
        let avatar = try XCTUnwrap(element("title|avatar", in: runtime.root), legacyBehaviors[12])
        XCTAssertEqual(avatar.frame.size, CGSize(width: 32, height: 32), legacyBehaviors[12])
        XCTAssertNil(element("avatar", in: runtime.root), legacyBehaviors[12])
    }

    func testDocumentOffKeepsTheGlassOnlyStack() throws {
        let (runtime, _) = try load([:], height: 62)
        XCTAssertNil(element("glass.pill", in: runtime.root), legacyBehaviors[0])
        XCTAssertEqual(runtime.root.style.accessibilityRole, "none", legacyBehaviors[0])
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

    func testBarsPresentStillOnOpenAndFadeWhenToggledWhileOpen() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let directory = root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")
        let source = try String(contentsOf: directory.appendingPathComponent("chat.header.stack.loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, _ in {} }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: directory))
        var context = LoomUIContext(theme: .light, localize: { $0 })
        context.libraries = libraries
        func still(_ value: Value) -> Value {
            guard case var .record(fields) = value else { return value }
            fields["duration"] = .double(0)
            return .record(fields)
        }
        let opened = 62.0 + 40 + 36 + 36
        var initial = fullStack
        initial["doc"] = still(bar(height: opened))
        initial["parts"] = .record(["pin": pinned, "act": actions, "tr": translate])
        initial["stack"] = still(stack([slot("pin", "pinned", h: 40, fade: ""), slot("act", "actions", h: 36, fade: ""), slot("tr", "translate", h: 36, fade: "")],
                                       frame: CGRect(x: 12, y: 62, width: 576, height: 112), exit: ""))
        initial["stackWidth"] = .double(576)
        initial["width"] = .double(600)
        let window = NSWindow(contentRect: CGRect(x: -14000, y: 0, width: 600, height: 300), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let view = LoomView(document: try Document(data: document.encoded()), context: context, initialState: initial, frame: CGRect(x: 0, y: 0, width: 600, height: opened), trust: .app)
        view.keepsLayoutOnResize = true
        window.contentView?.addSubview(view)
        view.updateNow()
        let layer = try XCTUnwrap(view.layer)
        XCTAssertNotNil(view.element(id: "slot.tr"), legacyBehaviors[13])
        XCTAssertEqual(motions(layer), [], legacyBehaviors[13])

        view.runtime.set("stack", stack([slot("pin", "pinned", h: 40), slot("act", "actions", h: 36), slot("tr", "translate", h: 36)], frame: CGRect(x: 12, y: 62, width: 576, height: 112)))
        view.updateNow()
        view.runtime.set("doc", bar(height: opened - 36))
        view.runtime.set("stack", stack([slot("pin", "pinned", h: 40), slot("act", "actions", h: 36)], frame: CGRect(x: 12, y: 62, width: 576, height: 76)))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: opened - 36)
        view.updateNow()
        XCTAssertTrue(motions(layer).contains("retire:opacity"), legacyBehaviors[13])
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.4))

        view.runtime.set("doc", bar(height: opened))
        view.runtime.set("stack", stack([slot("pin", "pinned", h: 40), slot("act", "actions", h: 36), slot("tr", "translate", h: 36)], frame: CGRect(x: 12, y: 62, width: 576, height: 112)))
        view.frame = CGRect(x: 0, y: 0, width: 600, height: opened)
        view.updateNow()
        let shown = try XCTUnwrap(view.element(id: "slot.tr")?.renderObject as? CALayer)
        XCTAssertTrue(motions(shown).contains("appear:opacity"), legacyBehaviors[13])
        XCTAssertFalse(motions(shown).contains { $0.hasSuffix(":position") || $0.hasSuffix(":bounds") }, legacyBehaviors[13])
    }
}
