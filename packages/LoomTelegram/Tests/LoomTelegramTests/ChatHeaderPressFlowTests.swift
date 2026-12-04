import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderPressFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "The panels' dismiss crosses are ImageButtons without autohighlight: a press does not dim them (Add Contact, Report, Share My Info, Pending Requests, Promo, Request Chat, Pinned)",
        "Header TextButtons only change their title colour on press when legacy sets a Highlight colour: Set Profile Photo turns accent.highlighted, Add Contact / Block / Unarchive / Report / Share My Info keep their colour",
        "The group call Join button's background turns accent.highlighted while pressed; a press on the rest of the panel dims the title and member count to 0.6",
        "The title bar cluster's buttons and the search row's prev / next / from / calendar / cancel icons do not dim on press",
        "The back button's Loom content only draws the icon: the legacy ImageButton keeps the click, the glass press and VoiceOver",
        "Translate options, the bot manager settings icon and the pinned bar open their menu on click, right click and a 0.35 s long press (Control.contextMenu); translate options spring to 1.03 while pressed (scaleOnClick)",
        "The bot manager avatar takes the click without dimming (AvatarControl without handlers)",
        "Share My Info and Translate shown inline beside the title are laid out in the 40 pt bubble frame: the button, the text and the trailing icon are centred in 40 pt, not 36",
    ]

    private final class Calls {
        var taps: [String] = []
        var dismissed = 0
    }

    private func load(_ id: String, _ panel: Value, width: CGFloat = 380, height: CGFloat = 36) throws -> (LoomRuntime, Calls) {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(id).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.taps.append(chatHeaderActionDescription(action, arguments)) }
        libraries.implementAction("chatHeader.dismiss") { _, _ in calls.dismissed += 1 }
        libraries.implementAction("chatHeader.restartTopic") { _, _ in }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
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

    private func firstText(in root: Element) -> Element? {
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.kind == .text { found = element }
        }
        return found
    }

    private func button(_ id: String, _ color: String, highlight: String = "") -> Value {
        .record(["id": .string(id), "title": .string(id), "color": .string(color), "icon": .string(""), "highlight": .string(highlight)])
    }

    private func actions(_ buttons: [Value], height: Double = 35, dismissY: Double = 10, fit: Bool = false) -> Value {
        .record(["buttons": .list(buttons), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(dismissY), "areaInset": .double(0), "height": .double(height), "fit": .bool(fit)])
    }

    private func perform(_ handler: Int32?, on element: Element, in runtime: LoomRuntime) throws {
        runtime.perform(action: try XCTUnwrap(handler), on: element)
        _ = runtime.flush()
    }

    func testDismissCrossesDoNotDim() throws {
        let panels: [(String, Value)] = [
            ("chat.header.actions", actions([button("add", "text")])),
            ("chat.header.pendingrequests", .record(["avatars": .list([]), "count": .double(0), "title": .string("3 Join Requests"), "titleWidth": .double(100), "dismissWidth": .double(16), "dismissY": .double(10)])),
            ("chat.header.promo", .record(["dismissWidth": .double(16), "dismissY": .double(10), "label": .string("Proxy Sponsor")])),
            ("chat.header.requestchat", .record(["spans": .list([.record(["text": .string("Request")])]), "text": .string("Request"), "dismissWidth": .double(16), "dismissY": .double(10), "overflowY": .double(0)])),
            ("chat.header.pinned", .record(["dismiss": .string(""), "dismissWidth": .double(16), "dismissHeight": .double(16), "dismissY": .double(12), "dismissLabel": .string("Close"), "showDismiss": .bool(true),
                                            "button": .string(""), "buttonWidth": .double(0), "buttonHeight": .double(0), "buttonY": .double(0), "tasks": .bool(false), "label": .string("Pinned")])),
        ]
        for (id, panel) in panels {
            let (runtime, _) = try load(id, panel, height: id == "chat.header.pinned" ? 40 : 36)
            let dismiss = try XCTUnwrap(element("dismiss", in: runtime.root), id)
            XCTAssertEqual(dismiss.style.pressOpacity, 1, "\(id): \(legacyBehaviors[0])")
        }
    }

    func testTextButtonsTintOnlyWhereLegacySetsAHighlightColour() throws {
        let (runtime, calls) = try load("chat.header.actions", actions([button("add", "text"), button("setPhoto", "accent", highlight: "accentHighlight")]))
        let add = try XCTUnwrap(element("add", in: runtime.root))
        XCTAssertNil(try XCTUnwrap(firstText(in: add)).style.pressTint, legacyBehaviors[1])
        let setPhoto = try XCTUnwrap(element("setPhoto", in: runtime.root))
        XCTAssertEqual(try XCTUnwrap(firstText(in: setPhoto)).style.pressTint, .token("accentHighlight"), legacyBehaviors[1])
        try perform(setPhoto.style.onTap, on: setPhoto, in: runtime)
        XCTAssertEqual(calls.taps, ["setBotPhoto"], legacyBehaviors[1])
    }

    func testGroupCallJoinHighlightsAndThePanelDims() throws {
        let panel: Value = .record([
            "title": .string("Video Chat"), "titleY": .double(4), "members": .list([]), "membersLabel": .string("12 participants"), "rollUp": .bool(true), "membersY": .double(20), "avatars": .list([]),
            "joinShown": .bool(true), "joinActive": .bool(true), "join": .string("Join"), "joinWidth": .double(44), "joinHeight": .double(24), "joinY": .double(8),
            "timer": .string(""), "timerSegments": .list([]), "timerAxis": .list([.double(1), .double(0.1)]), "timerWidth": .double(0), "timerX": .double(0), "timerTextY": .double(0),
        ])
        let (runtime, calls) = try load("chat.header.groupcall", panel, height: 40)
        let join = try XCTUnwrap(element("join", in: runtime.root))
        XCTAssertEqual(join.style.pressColor, .token("accentHighlight"), legacyBehaviors[2])
        let open = try XCTUnwrap(element("open", in: runtime.root))
        XCTAssertEqual(open.style.pressOpacity, 0.6, legacyBehaviors[2])
        try perform(open.style.onTap, on: open, in: runtime)
        try perform(join.style.onTap, on: join, in: runtime)
        XCTAssertEqual(calls.taps, ["joinGroupCall", "joinGroupCall"], legacyBehaviors[2])
    }

    func testClusterAndSearchButtonsDoNotDim() throws {
        let clusterButton: Value = .record(["id": .string("search"), "icon": .string(""), "w": .double(24), "h": .double(24), "label": .string("Search"), "value": .string(""), "morph": .string("search")])
        let (cluster, clusterCalls) = try load("chat.header.cluster", .record(["buttons": .list([clusterButton]), "done": .bool(false), "duration": .double(0.2)]), width: 40, height: 40)
        let segment = try XCTUnwrap(element("search", in: cluster.root))
        XCTAssertEqual(segment.style.pressOpacity, 1, legacyBehaviors[3])
        try perform(segment.style.onTap, on: segment, in: cluster)
        XCTAssertEqual(clusterCalls.taps, ["search"], legacyBehaviors[3])

        let searchButtons: [Value] = ["prev", "next", "from", "calendar", "cancel"].map { id in
            .record(["id": .string(id), "icon": .string(""), "w": .double(20), "h": .double(20), "y": .double(10), "enabled": .bool(true), "label": .string(id)])
        }
        let (search, _) = try load("chat.header.search", .record(["searchWidth": .double(200), "buttons": .list(searchButtons), "count": .string(""), "countX": .double(0), "countY": .double(0), "countShown": .bool(false)]), width: 400, height: 40)
        for id in ["prev", "next", "from", "calendar", "cancel"] {
            XCTAssertEqual(try XCTUnwrap(element(id, in: search.root)).style.pressOpacity, 1, "\(id): \(legacyBehaviors[3])")
        }
    }

    func testBackOnlyDrawsTheIcon() throws {
        let (runtime, _) = try load("chat.header.back", .record(["icon": .string("icon"), "w": .double(24), "h": .double(24)]), width: 40, height: 40)
        var handlers = 0
        runtime.root.forEachDescendant { element in
            if element.style.onTap != nil || element.style.onMenu != nil || element.style.onLongPress != nil { handlers += 1 }
        }
        if runtime.root.style.onTap != nil { handlers += 1 }
        XCTAssertEqual(handlers, 0, legacyBehaviors[4])
        let back = try XCTUnwrap(element("back", in: runtime.root))
        XCTAssertEqual(back.style.pressScale, 1, legacyBehaviors[4])
    }

    func testMenusOpenOnClickRightClickAndLongPress() throws {
        let (translate, translateCalls) = try load("chat.header.translate", .record(["text": .string("Translate to English"), "translated": .bool(false), "actionsWidth": .double(20), "actionsY": .double(8), "height": .double(36)]))
        let options = try XCTUnwrap(element("options", in: translate.root))
        XCTAssertEqual(options.style.pressScale, 1.03, legacyBehaviors[5])
        try perform(options.style.onTap, on: options, in: translate)
        try perform(options.style.onMenu, on: options, in: translate)
        try perform(options.style.onLongPress, on: options, in: translate)
        XCTAssertEqual(translateCalls.taps, ["translationMenu", "translationMenu", "translationMenu"], legacyBehaviors[5])

        let botPanel: Value = .record(["avatar": .string("peer:1"), "title": .string("Support Bot"), "status": .string("bot manages this chat"), "stop": .string("STOP"), "showStop": .bool(true),
                                       "stopWidth": .double(40), "stopHeight": .double(20), "setupWidth": .double(24), "setupY": .double(8)])
        let (bot, botCalls) = try load("chat.header.botmanager", botPanel, height: 40)
        let setup = try XCTUnwrap(element("setup", in: bot.root))
        try perform(setup.style.onTap, on: setup, in: bot)
        try perform(setup.style.onMenu, on: setup, in: bot)
        try perform(setup.style.onLongPress, on: setup, in: bot)
        XCTAssertEqual(botCalls.taps, ["botSettingsMenu", "botSettingsMenu", "botSettingsMenu"], legacyBehaviors[5])
        let avatar = try XCTUnwrap(element("avatar", in: bot.root))
        XCTAssertEqual(avatar.style.pressOpacity, 1, legacyBehaviors[6])

        let pinnedPanel: Value = .record(["dismiss": .string(""), "dismissWidth": .double(16), "dismissHeight": .double(16), "dismissY": .double(12), "dismissLabel": .string("Close"), "showDismiss": .bool(true),
                                          "button": .string(""), "buttonWidth": .double(0), "buttonHeight": .double(0), "buttonY": .double(0), "tasks": .bool(false), "label": .string("Pinned")])
        let (pinned, pinnedCalls) = try load("chat.header.pinned", pinnedPanel, height: 40)
        let open = try XCTUnwrap(element("open", in: pinned.root))
        try perform(open.style.onMenu, on: open, in: pinned)
        try perform(open.style.onLongPress, on: open, in: pinned)
        XCTAssertEqual(pinnedCalls.taps, ["pinnedMenu", "pinnedMenu"], legacyBehaviors[5])
    }

    func testInlinePanelsUseTheFortyPointFrame() throws {
        let (share, _) = try load("chat.header.actions", actions([button("share", "text")], height: 40, dismissY: 12, fit: true), height: 40)
        let shareButton = try XCTUnwrap(element("share", in: share.root))
        XCTAssertEqual(shareButton.frame.midY, 20, accuracy: 0.5, legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(element("dismiss", in: share.root)).frame.minY, 12, legacyBehaviors[7])

        let (translate, _) = try load("chat.header.translate", .record(["text": .string("Translate to English"), "translated": .bool(false), "actionsWidth": .double(20), "actionsY": .double(10), "height": .double(40)]), height: 40)
        XCTAssertEqual(try XCTUnwrap(element("translate", in: translate.root)).frame.size, CGSize(width: 380, height: 40), legacyBehaviors[7])
        XCTAssertEqual(try XCTUnwrap(element("options", in: translate.root)).frame.minY, 10, legacyBehaviors[7])
    }
}
