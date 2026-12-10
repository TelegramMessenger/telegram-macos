import Foundation
import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram
import LoomUI

final class CommunityListFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "the title follows the community title, CommunityList.DefaultTitle until it loads: testLiveTitlePendingAndAuthorizedActions",
        "a chat shows its unread count (or an empty badge when marked unread) in the chat list badge colour, the muted colour when the chat is muted, no mention badge (legacy passed none), and the eye badge on chats hidden from the main list above the avatar (zIndex keeps the row out of the flattened raster, which draws below the avatar layers); the Pending Requests count sits on an accent badge: testUnreadMutedMarkedAndHiddenBadgesStayVisible",
        "the Add Chat to Community button carries the legacy white circle with a cut-out plus (icon.communityAddChat, CommunityListLoomLibrary.addChatIcon in the under-selected colour): testAddChatButtonUsesTheRegisteredAddIcon",
        "the More button shows for every member and the Add Chat to Community button for admins and for members the community doesn't ban from adding chats, under the linked chat limit, as PeersListController's community compose button and CommunityListController.canAddChats did: testLiveTitlePendingAndAuthorizedActions, testPickerCancellationDuplicateAndPermissionRevalidation",
        "admins with pending join requests get the Pending Requests row with its count, opening CommunityRequestsController: testLiveTitlePendingAndAuthorizedActions",
        "linked chats split into joined (members, bots with a preview), readable and invite-only sections, each sorted by the latest message with link order for ties; chats hidden from the main list are left out unless they are private hidden chats (communityList.state): testMembershipSectionsSortByRecencyWithLinkOrderForTies",
        "clicking a joined or readable chat updates the global peer and opens the chat, or the forum full width; an invite-only chat shows Community.InviteOnlyInfo and opens nothing (legacy also let the table selection open it, which contradicts the row's own explanation; not copied): testOpenChatOrFullWidthForumAndExplainInviteOnly",
        "Add Chat to Community (the bottom button, hidden while searching or when adding is not allowed, and the More menu item) picks one group or channel not yet linked and opens CommunityAddController, which refreshes the community on completion: testPickerCancellationDuplicateAndPermissionRevalidation",
        "the More menu has Edit Community for admins, Add Chat when allowed and Show as One Chat (checked when collapsed), which turns collapsing off and goes back: testLiveTitlePendingAndAuthorizedActions, testShowAsOneStartsUpdateAndClosesWithoutWaiting",
        "a chat's right click shows the normal chat menu, for admins Show in Main List (private hidden chats) and Remove from Community, which asks to confirm, unlinks and alerts on failure; no menu when the account is frozen: testNormalMenuPrivateUnhideAndAdminConfirmedRemoval",
        "search covers the community's chats and messages with the media filters, the message source menu, tagged hashtag search from the global search field, paging at the end, Return opening the first result and Cmd+F opening search; picking a chat result remembers it and closes search: testSearchFocusQueryPagingNavigationAndReset",
    ]

    func testLiveTitlePendingAndAuthorizedActions() throws {
        let flow = try Flow(data: Self.data(ready: false, admin: false, addAllowed: false, pending: 0))
        XCTAssertNil(flow.element("pending"))
        XCTAssertNil(flow.element("add"))
        try flow.tap("community-more")
        XCTAssertEqual(flow.menuIDs, ["one"])

        flow.update(Self.data(title: "Community on the server", admin: true, addAllowed: true, pending: 5))
        XCTAssertEqual(flow.runtime.value(of: "title"), "Community on the server")
        try flow.tap("pending")
        XCTAssertEqual(flow.calls.last?.name, "communityList.requests")
        try flow.tap("community-more")
        XCTAssertEqual(flow.menuIDs, ["edit", "add", "one"])
        flow.event("communityMenu", ["edit"])
        XCTAssertEqual(flow.calls.last?.name, "community.openViewEdit")

        flow.update(Self.data(admin: false, addAllowed: false, pending: 5))
        flow.clearCalls()
        flow.event("pending")
        flow.event("communityMenu", ["edit"])
        flow.event("communityMenu", ["add"])
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testMembershipSectionsSortByRecencyWithLinkOrderForTies() throws {
        let flow = try Flow(data: Self.data(items: [
            Self.chat("older", joined: true, timestamp: 1),
            Self.chat("invite", readable: false),
            Self.chat("view", readable: true),
            Self.chat("newer", joined: true, timestamp: 20),
            Self.chat("bot", readable: false, bot: true, hasPreview: true, timestamp: 20),
            Self.chat("idleBot", readable: true, bot: true),
        ]))
        let visible = flow.ids.filter { ["older", "view", "invite", "newer", "bot", "idleBot"].contains($0) }
        XCTAssertEqual(visible, ["newer", "bot", "older", "view", "invite", "idleBot"])
        XCTAssertEqual(Set(visible).count, visible.count)
        flow.update(Self.data(items: [Self.chat("invite")]))
        XCTAssertNil(flow.element("older"))
        XCTAssertNotNil(flow.element("invite"))
    }

    func testOpenChatOrFullWidthForumAndExplainInviteOnly() throws {
        let flow = try Flow(data: Self.data(items: [
            Self.chat("normal", readable: true),
            Self.chat("forum", joined: true, forum: true),
            Self.chat("invite"),
        ]))
        try flow.tap("normal")
        XCTAssertEqual(flow.calls, [
            .init("communityList.updateSelection"), .init("communityList.openChat", ["normal"]),
        ])
        flow.clearCalls()
        try flow.tap("forum")
        XCTAssertEqual(flow.calls, [
            .init("communityList.updateSelection"), .init("communityList.openForum", ["forum"]),
        ])
        flow.clearCalls()
        try flow.tap("invite")
        XCTAssertEqual(flow.calls.map(\.name), ["ui.toast"])
    }

    func testPickerCancellationDuplicateAndPermissionRevalidation() throws {
        let flow = try Flow(data: Self.data(addAllowed: true, items: [Self.chat("linked")]))
        try flow.tap("add")
        XCTAssertEqual(flow.calls.map(\.name), ["community.pickViewChat"])
        flow.event("communityViewChatPicked", [""])
        flow.event("communityViewChatPicked", ["linked"])
        XCTAssertEqual(flow.calls.count, 1)
        flow.event("communityViewChatPicked", ["new"])
        XCTAssertEqual(flow.calls.last, .init("community.openViewAddChat", ["new"]))
        flow.event("communityMenu", ["add"])
        XCTAssertEqual(flow.calls.last?.name, "community.pickViewChat")
        flow.update(Self.data(addAllowed: false))
        flow.event("communityViewChatPicked", ["late"])
        XCTAssertEqual(flow.calls.count, 3)
        XCTAssertNil(flow.element("add"))
    }

    func testNormalMenuPrivateUnhideAndAdminConfirmedRemoval() throws {
        let rows = [Self.chat("private", joined: true, canUnhide: true), Self.chat("invite")]
        let flow = try Flow(data: Self.data(admin: false, items: rows))
        try flow.openMenu("private")
        XCTAssertEqual(flow.calls, [.init("communityList.chatMenu", ["private"])])
        flow.clearCalls()
        flow.event("menu", ["invite"])
        XCTAssertTrue(flow.calls.isEmpty)

        flow.update(Self.data(admin: true, items: rows))
        try flow.openMenu("private")
        XCTAssertEqual(flow.menuIDs, ["unhide", "remove"])
        flow.event("chatMenu", ["unhide"])
        XCTAssertEqual(flow.calls.last, .init("communityList.unhide", ["private"]))
        try flow.openMenu("private")
        flow.event("chatMenu", ["remove"])
        XCTAssertEqual(flow.calls.last?.name, "ui.confirm")
        XCTAssertEqual(flow.calls.last?.args.first, "removeConfirmed")
        XCTAssertFalse(flow.calls.contains { $0.name == "community.changeViewLink" })

        try flow.openMenu("private")
        flow.event("chatMenu", ["remove"])
        flow.event("removeConfirmed")
        XCTAssertEqual(flow.runtime.value(of: "unlinking"), "")
        XCTAssertEqual(flow.calls.last, .init("community.changeViewLink", ["private", .null]))
        flow.event("communityViewFailed")
        XCTAssertEqual(flow.calls.last?.name, "ui.info")

        try flow.openMenu("private")
        flow.event("chatMenu", ["remove"])
        flow.update(Self.data(admin: false, items: rows))
        flow.clearCalls()
        flow.event("removeConfirmed")
        XCTAssertTrue(flow.calls.isEmpty)

        flow.update(Self.data(admin: true, frozen: true, items: rows))
        try flow.openMenu("private")
        XCTAssertTrue(flow.calls.isEmpty)
    }

    func testShowAsOneStartsUpdateAndClosesWithoutWaiting() throws {
        let flow = try Flow(data: Self.data(collapsed: true))
        flow.event("rightButton")
        let options = try XCTUnwrap(flow.calls.last?.args.last?.asList)
        XCTAssertEqual(options.last.flatMap { Self.field($0, "icon") }, "menu_check_selected")
        flow.event("communityMenu", ["one"])
        XCTAssertEqual(flow.calls.suffix(2).map(\.name), ["community.setViewCollapsed", "ui.done"])
        XCTAssertEqual(flow.calls.dropLast().last?.args, [false])
    }

    func testSearchFocusQueryPagingNavigationAndReset() throws {
        let flow = try Flow(data: Self.data(addAllowed: true))
        flow.event("searchFocus", [true])
        XCTAssertEqual(flow.runtime.value(of: "searching"), true)
        XCTAssertNil(flow.element("add"))
        XCTAssertEqual(flow.searchArguments.last, [true, "", "", false, 0, "chats", "all"])
        flow.event("search", ["news"])
        XCTAssertEqual(flow.searchArguments.last, [true, "news", "", false, 0, "chats", "all"])
        flow.event("scrollEnd")
        XCTAssertEqual(flow.searchArguments.last, [true, "news", "", false, 1, "chats", "all"])
        try flow.tap("message-chat-0-12")
        XCTAssertEqual(flow.calls.last, .init("communityList.openChat", ["chat", 12, 0, "7"]))
        XCTAssertEqual(flow.runtime.value(of: "searching"), true)
        try flow.tap("message-source")
        XCTAssertEqual(flow.menuIDs, ["all", "private", "groups", "channels"])
        flow.event("searchSource", ["channels"])
        XCTAssertEqual(flow.searchArguments.last, [true, "news", "", false, 0, "chats", "channels"])
        try flow.openMenu("peer-chat")
        XCTAssertEqual(flow.calls.last, .init("communityList.searchMenu", ["chat"]))
        try flow.tap("peer-chat")
        XCTAssertEqual(Array(flow.calls.suffix(3)), [
            .init("communityList.rememberSearchPeer", ["chat"]), .init("communityList.openChat", ["chat", .null, .null, .null]),
            .init("ui.unfocus"),
        ])
        XCTAssertEqual(flow.runtime.value(of: "searching"), false)
        XCTAssertEqual(flow.runtime.value(of: "query"), "")
        XCTAssertEqual(flow.runtime.value(of: "page"), 0)
        XCTAssertNotNil(flow.element("add"))

        flow.event("searchFocus", [true])
        flow.event("search", ["news"])
        try flow.tap("filter-photos")
        XCTAssertEqual(flow.searchArguments.last, [true, "news", "", false, 0, "photos", "all"])
        try flow.tap("message-chat-0-12")
        XCTAssertEqual(flow.runtime.value(of: "searching"), true)

        flow.event("globalSearch", ["#news", "channel", true])
        XCTAssertEqual(flow.searchArguments.last, [true, "#news", "channel", true, 0, "publicPosts", "all"])
        try flow.tap("show-tagged-messages")
        XCTAssertEqual(flow.calls.last, .init("communityList.showTaggedMessages", ["#news", false]))
        try flow.tap("filter-myMessages")
        try flow.tap("show-tagged-messages")
        XCTAssertEqual(flow.calls.last, .init("communityList.showTaggedMessages", ["#news", true]))
        try flow.tap("filter-thisChat")
        XCTAssertNil(flow.element("show-tagged-messages"))
        flow.event("key", ["return"])
        XCTAssertEqual(flow.calls.last, .init("communityList.openChat", ["chat", 12, 0, "7"]))
        XCTAssertEqual(flow.runtime.value(of: "searching"), true)
        flow.runtime.set("searching", false)
        flow.event("search", [""])
        XCTAssertEqual(flow.searchArguments.last, [false, "", "", false, 0, "chats", "all"])
        flow.event("key", ["search"])
        XCTAssertEqual(flow.runtime.value(of: "searching"), true)
        XCTAssertEqual(flow.calls.last, .init("ui.focus", ["search"]))
        flow.event("key", ["escape"])
        XCTAssertEqual(flow.runtime.value(of: "searching"), false)
        XCTAssertEqual(flow.calls.last, .init("ui.unfocus"))
    }

    private static func field(_ value: Value, _ key: String) -> Value? {
        guard case let .record(record) = value else { return nil }
        return record[key]
    }

    func testUnreadMutedMarkedAndHiddenBadgesStayVisible() throws {
        func row(_ id: String, unread: Int = 0, muted: Bool = false, marked: Bool = false, hidden: Bool = false) -> Value {
            guard case var .record(fields) = Self.chat(id, joined: true) else { return .null }
            fields["unread"] = .int(unread)
            fields["badgeMuted"] = .bool(muted)
            fields["markedUnread"] = .bool(marked)
            fields["linkVisible"] = .bool(!hidden)
            return .record(fields)
        }
        let flow = try Flow(data: Self.data(admin: true, pending: 23, items: [
            row("general", unread: 3), row("quiet", unread: 2, muted: true), row("marked", marked: true), row("organizers", hidden: true),
        ]))
        XCTAssertEqual(flow.filled("chatBadge").count, 2)
        XCTAssertEqual(flow.filled("chatBadgeMuted").count, 1)
        XCTAssertEqual(flow.filled("accent").count, 1)
        let hidden = try XCTUnwrap(flow.images("icon.communityHidden").first)
        XCTAssertEqual(flow.images("icon.communityHidden").count, 1)
        XCTAssertEqual(hidden.style.width, 20)
        XCTAssertEqual(hidden.style.height, 20)
        XCTAssertEqual(hidden.style.zIndex, 1)
    }

    func testAddChatButtonUsesTheRegisteredAddIcon() throws {
        let flow = try Flow(data: Self.data(addAllowed: true))
        XCTAssertNotNil(flow.element("add"))
        XCTAssertEqual(flow.images("icon.communityAddChat").count, 1)
        XCTAssertTrue(flow.images("plus.circle.fill").isEmpty)
    }

    func testPreviewChatRendersRichCustomEmojiSpansAndActivityStatus() throws {
        guard case var .record(emojiRow) = Self.chat("emojiChat", joined: true, hasPreview: true) else {
            return XCTFail("Expected record")
        }
        emojiRow["text"] = .string("Hi ⭐")
        var run = LoomRun(location: 3, length: 1)
        run.emoji = "5368324170671202286"
        emojiRow["spans"] = .spans(LoomParsedSpans(LoomRichText(string: "Hi ⭐", runs: [LoomRun(location: 0, length: 3), run])))

        guard case var .record(typingRow) = Self.chat("typingChat", joined: true, hasPreview: true) else {
            return XCTFail("Expected record")
        }
        typingRow["text"] = .string("Earlier message")
        typingRow["typing"] = .string("abc123")
        typingRow["activity"] = .record([
            "text": .string("Alice is typing"),
            "color": .string("#007aff"),
            "selectedColor": .string("#ffffff"),
            "kind": .int(1),
            "width": .double(26),
            "height": .double(20),
            "top": .double(-4),
        ])

        let flow = try Flow(data: Self.data(items: [.record(emojiRow), .record(typingRow)]))

        let emojiElement = try XCTUnwrap(flow.element("emojiChat"))
        var foundEmojiRun = false
        emojiElement.forEachDescendant { el in
            if case let .spans(parsed) = el.style.spans, parsed.rich.runs.contains(where: { $0.emoji == "5368324170671202286" }) {
                foundEmojiRun = true
            }
        }
        XCTAssertTrue(foundEmojiRun)

        let typingElement = try XCTUnwrap(flow.element("typingChat"))
        var foundActivityMedia = false
        var foundActivityText = false
        typingElement.forEachDescendant { el in
            if el.style.image == "chatlist-activity:typingChat#abc123:0" { foundActivityMedia = true }
            if el.style.text == "Alice is typing" { foundActivityText = true }
        }
        XCTAssertTrue(foundActivityMedia)
        XCTAssertTrue(foundActivityText)
    }

    private static func data(title: String = "", ready: Bool = true, admin: Bool = false, addAllowed: Bool = false, pending: Int = 0, collapsed: Bool = false, frozen: Bool = false, items: [Value] = []) -> Value {
        .record(["title": .string(title), "ready": .bool(ready), "hasAdminRights": .bool(admin),
                 "linkedCount": .int(items.count), "linkedLimit": .int(addAllowed ? items.count + 1 : items.count),
                 "pending": .int(pending), "collapsed": .bool(collapsed), "frozen": .bool(frozen), "items": .list(items)])
    }

    private static func chat(_ id: String, joined: Bool = false, readable: Bool = false, bot: Bool = false, hasPreview: Bool = false, forum: Bool = false, canUnhide: Bool = false, timestamp: Int = 0) -> Value {
        .record(["id": .string(id), "avatar": "", "title": .string(id), "text": "", "date": "", "member": .bool(joined),
                 "canViewHistory": .bool(readable), "bot": .bool(bot), "previewCount": .int(hasPreview ? 1 : 0),
                 "isForum": .bool(forum), "canUnhide": .bool(canUnhide), "timestamp": .int(timestamp), "members": 0, "unread": 0])
    }

    private struct Call: Equatable {
        let name: String
        let args: [Value]

        init(_ name: String, _ args: [Value] = []) {
            self.name = name
            self.args = args
        }
    }

    private final class Flow {
        let runtime: LoomRuntime
        private let recorder: Recorder

        private final class Recorder {
            var calls: [Call] = []
            var searchArguments: [[Value]] = []
            var update: ((Value) -> Void)?
        }

        var calls: [Call] { recorder.calls }
        var searchArguments: [[Value]] { recorder.searchArguments }
        var menuIDs: [String] {
            calls.last?.args.last?.asList?.compactMap { CommunityListFlowTests.field($0, "id")?.asString } ?? []
        }

        init(data: Value) throws {
            let recorder = Recorder()
            self.recorder = recorder
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let directory = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom")
            let source = try String(contentsOf: directory.appendingPathComponent("chatlist.community.loom"), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("communityList.state") { [recorder] _, _, update in
                recorder.update = update
                update(data)
                return { [weak recorder] in recorder?.update = nil }
            }
            libraries.implementSource("communityList.search") { args, _, update in
                recorder.searchArguments.append(args)
                var peers: [Value] = []
                var messages: [Value] = []
                if args[0].isTruthy && args[5].text == "chats" {
                    peers.append(.record(["id": "chat", "title": "Peer match", "avatar": ""]))
                }
                if args[0].isTruthy && args[1].text != "" {
                    messages.append(.record(["id": "chat", "message": 12, "namespace": 0, "threadId": "7", "isForum": true,
                                             "title": "Result", "avatar": "", "text": "A match", "date": "Today"]))
                }
                update(.record(["peers": .list(peers), "messages": .list(messages), "loading": false,
                                "completed": .bool(args[1].text == "" || args[4].asInt != 0)]))
                return {}
            }
            for function in LoomTelegramLibraries.communityList.functions where function.kind == .action {
                let name = function.name
                libraries.implementAction(name) { args, _ in recorder.calls.append(.init(name, args)) }
            }
            for name in ["community.openViewEdit", "community.pickViewChat", "community.openViewAddChat", "community.setViewCollapsed", "community.changeViewLink", "ui.menu", "ui.confirm", "ui.info", "ui.toast", "ui.done", "ui.focus", "ui.unfocus", "ui.pass"] {
                libraries.implementAction(name) { args, _ in recorder.calls.append(.init(name, args)) }
            }
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app,
                                                    modules: LoomModules.fileResolver(root: directory))
            runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
            runtime.activateSources()
            settle()
        }

        func clearCalls() { recorder.calls.removeAll() }

        func update(_ data: Value) {
            recorder.update?(data)
            settle()
        }

        private func settle() {
            for _ in 0..<4 {
                _ = runtime.flush()
                RunLoop.main.run(until: Date().addingTimeInterval(0.005))
            }
            for list in runtime.lazyForEaches {
                for index in 0..<list.rowCount { runtime.realize(list, row: index) }
            }
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args), name)
            settle()
        }

        var ids: [String] { elements.map { $0.style.id }.filter { !$0.isEmpty } }

        private var elements: [Element] {
            func descendants(_ element: Element) -> [Element] {
                [element] + element.children.flatMap(descendants)
            }
            return descendants(runtime.root)
        }

        func element(_ id: String) -> Element? { elements.first { $0.style.id == id } }

        func filled(_ token: String) -> [Element] { elements.filter { $0.style.background == .token(token) } }

        func images(_ name: String) -> [Element] { elements.filter { $0.style.image == name } }

        func tap(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onTap, id), on: row)
            settle()
        }

        func openMenu(_ id: String) throws {
            let row = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(row.style.onMenu, id), on: row)
            settle()
        }
    }
}
