import Foundation
import LoomCompiler
import LoomCore
import LoomTelegram
import LoomUI
import XCTest

final class ChatHeaderTapIdsFlowTests: XCTestCase {
    private let legacyBehaviors = [
        "Every clickable part of a header panel runs exactly one legacy action, through its named library action",
        "Dismiss crosses of the peer status panels call dismissPeerStatusOptions (chatHeader.dismiss), Reopen Topic calls restartTopic",
        "Menus open on click, right click and long press where legacy uses Control.contextMenu (translate options, bot manager settings) and on right click of the bot ad",
        "While the translate toggle changes, both lines stay inside one press target: a click on either still toggles the translation",
    ]

    private enum Kind: String {
        case tap, menu, longPress, link
    }

    private struct Expect {
        let element: String
        let kind: Kind
        let call: String
    }

    private final class Calls {
        var all: [String] = []
    }

    private func run(_ id: String, _ panel: Value, width: CGFloat = 380, height: CGFloat = 36, expect: [Expect], file: StaticString = #filePath, line: UInt = #line) throws {
        let calls = Calls()
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom/\(id).loom"), encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("chatHeader.panel") { _, _, push in
            push(panel)
            return {}
        }
        observeChatHeaderActions(in: libraries) { action, arguments in calls.all.append(chatHeaderActionDescription(action, arguments)) }
        libraries.implementAction("chatHeader.dismiss") { _, _ in calls.all.append("dismiss") }
        libraries.implementAction("chatHeader.restartTopic") { _, _ in calls.all.append("restartTopic") }
        let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app, modules: LoomModules.fileResolver(root: root.appendingPathComponent("ChatUI/Sources/ChatUI/Loom")))
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.activateSources()
        runtime.set("width", .double(Double(width)))
        _ = runtime.flush()
        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: width, height: height))
        var handled: [String: [Kind]] = [:]
        let collect: (Element) -> Void = { element in
            let elementId = element.style.id
            guard !elementId.isEmpty else { return }
            var kinds: [Kind] = []
            if element.style.onTap != nil { kinds.append(.tap) }
            if element.style.onMenu != nil { kinds.append(.menu) }
            if element.style.onLongPress != nil { kinds.append(.longPress) }
            if element.style.onLink != nil { kinds.append(.link) }
            if !kinds.isEmpty { handled[elementId, default: []].append(contentsOf: kinds) }
        }
        collect(runtime.root)
        runtime.root.forEachDescendant(collect)
        let expectedIds = Set(expect.map(\.element))
        XCTAssertEqual(Set(handled.keys), expectedIds, "\(id): \(legacyBehaviors[0])", file: file, line: line)
        for item in expect {
            guard let element = find(item.element, in: runtime.root) else {
                XCTFail("\(id): no element \(item.element)", file: file, line: line)
                continue
            }
            let handler: Int32?
            var arguments: [Value] = []
            switch item.kind {
            case .tap:
                handler = element.style.onTap
            case .menu:
                handler = element.style.onMenu
            case .longPress:
                handler = element.style.onLongPress
            case .link:
                handler = element.style.onLink
                arguments = [.string("premium")]
            }
            calls.all.removeAll()
            runtime.perform(action: try XCTUnwrap(handler, "\(id): \(item.element) has no \(item.kind.rawValue)", file: file, line: line), on: element, arguments: arguments)
            _ = runtime.flush()
            XCTAssertEqual(calls.all, [item.call], "\(id): \(item.element) \(item.kind.rawValue)", file: file, line: line)
        }
    }

    private func find(_ id: String, in root: Element) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { element in
            if found == nil, element.style.id == id { found = element }
        }
        return found
    }

    private func button(_ id: String) -> Value {
        .record(["id": .string(id), "title": .string(id), "color": .string("text"), "icon": .string(""), "highlight": .string("")])
    }

    func testActionsPanels() throws {
        let addContact: Value = .record(["buttons": .list([button("add"), button("block"), button("unarchive")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(35), "fit": .bool(false), "status": .list([]), "statusY": .double(0)])
        try run("chat.header.actions", addContact, expect: [
            Expect(element: "add", kind: .tap, call: "addContact"),
            Expect(element: "block", kind: .tap, call: "blockContact"),
            Expect(element: "unarchive", kind: .tap, call: "unarchive"),
            Expect(element: "dismiss", kind: .tap, call: "dismiss"),
        ])
        let report: Value = .record(["buttons": .list([button("report"), button("blockBot"), button("unarchive")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(25), "areaInset": .double(34), "height": .double(65), "fit": .bool(false),
                                     "status": .list([.record(["text": .string("Telegram Premium"), "link": .string("premium")])]), "statusY": .double(40)])
        try run("chat.header.actions", report, height: 66, expect: [
            Expect(element: "report", kind: .tap, call: "reportSpam"),
            Expect(element: "blockBot", kind: .tap, call: "blockContact"),
            Expect(element: "unarchive", kind: .tap, call: "unarchive"),
            Expect(element: "status", kind: .link, call: "profilePremium"),
            Expect(element: "dismiss", kind: .tap, call: "dismiss"),
        ])
        let share: Value = .record(["buttons": .list([button("share")]), "dismiss": .bool(true), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(36), "fit": .bool(true), "status": .list([]), "statusY": .double(0)])
        try run("chat.header.actions", share, expect: [
            Expect(element: "share", kind: .tap, call: "shareContact"),
            Expect(element: "dismiss", kind: .tap, call: "dismiss"),
        ])
        let setPhoto: Value = .record(["buttons": .list([button("setPhoto")]), "dismiss": .bool(false), "dismissWidth": .double(16), "dismissY": .double(10), "areaInset": .double(0), "height": .double(35), "fit": .bool(false), "status": .list([]), "statusY": .double(0)])
        try run("chat.header.actions", setPhoto, expect: [
            Expect(element: "setPhoto", kind: .tap, call: "setBotPhoto"),
        ])
    }

    func testTranslateDuringSlide() throws {
        let line: (Int, Double, Double) -> Value = { key, y, alpha in
            .record(["key": .double(Double(key)), "text": .string("Translate to English"), "y": .double(y), "alpha": .double(alpha), "duration": .double(0.2), "curve": .string("easeOut")])
        }
        let panel: Value = .record(["text": .string("Show Original"), "lines": .list([line(1, 36, 1), line(2, 0, 1)]), "translated": .bool(true), "actionsWidth": .double(20), "actionsY": .double(8), "height": .double(36), "width": .double(380), "resize": .double(0), "resizeCurve": .string("easeOut")])
        try run("chat.header.translate", panel, expect: [
            Expect(element: "translate", kind: .tap, call: "toggleTranslation"),
            Expect(element: "options", kind: .tap, call: "translationMenu"),
            Expect(element: "options", kind: .menu, call: "translationMenu"),
            Expect(element: "options", kind: .longPress, call: "translationMenu"),
        ])
    }

    func testRequestChatAndPending() throws {
        try run("chat.header.requestchat", .record(["spans": .list([.record(["text": .string("Request")])]), "text": .string("Request"), "dismissWidth": .double(16), "dismissY": .double(10), "overflowY": .double(0)]), expect: [
            Expect(element: "request", kind: .tap, call: "requestChat"),
            Expect(element: "dismiss", kind: .tap, call: "dismiss"),
        ])
        try run("chat.header.pendingrequests", .record(["avatars": .list([]), "count": .double(0), "title": .string("3 Join Requests"), "titleWidth": .double(100), "dismissWidth": .double(16), "dismissY": .double(10)]), expect: [
            Expect(element: "open", kind: .tap, call: "openPendingRequests"),
            Expect(element: "dismiss", kind: .tap, call: "dismissPendingRequests"),
        ])
    }

    func testBotManager() throws {
        let panel: Value = .record(["avatar": .string("peer:1"), "title": .string("Bot"), "status": .string("Full access"), "stop": .string("Stop"), "showStop": .bool(true), "stopWidth": .double(40), "stopHeight": .double(20), "setupWidth": .double(20), "setupY": .double(10)])
        try run("chat.header.botmanager", panel, height: 40, expect: [
            Expect(element: "manage", kind: .tap, call: "manageBot"),
            Expect(element: "avatar", kind: .tap, call: "botManagerAvatar"),
            Expect(element: "stop", kind: .tap, call: "toggleBotPaused"),
            Expect(element: "setup", kind: .tap, call: "botSettingsMenu"),
            Expect(element: "setup", kind: .menu, call: "botSettingsMenu"),
            Expect(element: "setup", kind: .longPress, call: "botSettingsMenu"),
        ])
    }

    func testRemovePaidAndRestartTopic() throws {
        try run("chat.header.removepaid", .record(["spans": .list([.record(["text": .string("Fee")])]), "text": .string("Fee")]), height: 40, expect: [
            Expect(element: "removeFee", kind: .tap, call: "removeFee"),
        ])
        try run("chat.header.restarttopic", .null, expect: [
            Expect(element: "restart-topic", kind: .tap, call: "restartTopic"),
        ])
    }

    func testBotAdAndPromo() throws {
        let ad: Value = .record(["ad": .string("Ad"), "adWidth": .double(20), "adHeight": .double(16), "what": .string("what's this?"), "whatWidth": .double(60), "whatHeight": .double(14), "header": .string("Bot"), "headerWidth": .double(200), "headerHeight": .double(16),
                                 "textWidth": .double(300), "textHeight": .double(16), "height": .double(70), "media": .bool(false), "dismiss": .string("icon"), "dismissWidth": .double(16), "dismissHeight": .double(16)])
        try run("chat.header.botad", ad, height: 70, expect: [
            Expect(element: "open", kind: .tap, call: "openBotAd"),
            Expect(element: "open", kind: .menu, call: "botAdMenu"),
            Expect(element: "what", kind: .tap, call: "botAdMenu"),
            Expect(element: "dismiss", kind: .tap, call: "dismissBotAd"),
        ])
        try run("chat.header.promo", .record(["dismissWidth": .double(16), "dismissY": .double(10), "label": .string("Proxy Sponsor")]), expect: [
            Expect(element: "open", kind: .tap, call: "openPromo"),
            Expect(element: "dismiss", kind: .tap, call: "dismissPromo"),
        ])
    }

    func testClusterSegments() throws {
        let button: (String) -> Value = { id in
            .record(["id": .string(id), "icon": .string(""), "w": .double(20), "h": .double(20), "label": .string(id), "value": .string(""), "morph": .string(id)])
        }
        try run("chat.header.cluster", .record(["buttons": .list([button("call"), button("forum"), button("search"), button("menu")]), "done": .bool(false), "duration": .double(0.2)]), width: 160, height: 40, expect: [
            Expect(element: "call", kind: .tap, call: "call"),
            Expect(element: "forum", kind: .tap, call: "toggleForum"),
            Expect(element: "search", kind: .tap, call: "search"),
            Expect(element: "menu", kind: .tap, call: "clusterMenu"),
        ])
    }
}
