import XCTest
import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ChatListSearchFlowTests: XCTestCase {
    private enum LegacyBehavior {
        static let peer = "Open the peer, show its context menu, or add a filter directly from the result."
        static let stories = "A found-stories row opens the stories search, including from keyboard selection."
        static let sponsor = "The sponsored badge offers its own actions independently of opening the peer."
        static let sections = "Section controls clear recent searches or expand, collapse and filter result groups."
        static let approval = "A paid global search displays its price and approves exactly the offered query."
        static let filters = "Tab and forum icon filters each expose distinct accessible choices."
    }

    private final class Events: LoomRuntimeDelegate {
        var actions: [String] = []
        var arguments: [[Value]] = []

        func loomRuntimeNeedsFlush(_ runtime: LoomRuntime) {}

        func loomRuntime(_ runtime: LoomRuntime, emitted name: String, args: [Value]) {
            actions.append(name)
            arguments.append(args)
        }
    }

    private final class SearchMeasurer: TextMeasurer {
        func measureText(_ element: Element, maxWidth: CGFloat) -> CGSize {
            CGSize(width: min(maxWidth, CGFloat(element.style.text.count * 5)), height: 14)
        }

        func imageSize(_ element: Element) -> CGSize { CGSize(width: 20, height: 20) }
    }

    private func runtime(_ name: String, events: Events, configure: (LoomLibraries) -> Void = { _ in }) throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let url = root.appendingPathComponent("ChatListUI/Sources/ChatListUI/Loom/\(name).loom")
        let libraries = LoomTelegramLibraries.registry()
        configure(libraries)
        let document = try LoomCompiler.compile(String(contentsOf: url, encoding: .utf8), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let runtime = LoomRuntime(document: try Document(data: document.encoded()), libraries: libraries, trust: .app)
        runtime.delegate = events
        return runtime
    }

    private func elements(_ runtime: LoomRuntime) -> [Element] {
        var all: [Element] = []
        func collect(_ element: Element) {
            all.append(element)
            for index in 0..<element.rowCount { _ = runtime.realize(element, row: index) }
            element.children.forEach(collect)
        }
        collect(runtime.root)
        return all
    }

    private func row(_ kind: String, key: String, token: Int, height: Int = 50, fields: [String: Value]) -> Value {
        var fields = fields
        fields["kind"] = .string(kind)
        fields["id"] = .string(key)
        fields["token"] = .int(token)
        fields["height"] = .int(height)
        return .record(fields)
    }

    private func invoke(_ runtime: LoomRuntime, _ element: Element, menu: Bool = false) throws {
        runtime.perform(action: try XCTUnwrap(menu ? element.style.onMenu : element.style.onTap), on: element)
    }

    func testPopularPeersUseLegacySpacingAboveRecentSearches() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        let names = ["Saved", "Mikhail", "A Longer Peer Display Title", "Evgeny", "Ruslan"]
        let tiles = names.enumerated().map { index, title in
            Value.record(["id": .string("tile\(index)"), "title": .string(title), "avatar": .string("avatar\(index)"),
                          "badge": .string(""), "muted": .bool(false), "online": .bool(false)])
        }
        runtime.set("results", .list([
            row("popular", key: "popular", token: 1, height: 84, fields: ["tiles": .list(tiles)]),
            row("separator", key: "recent", token: 2, height: 20, fields: ["title": .string("RECENT")]),
            row("peer", key: "recent.peer", token: 3, fields: [
                "title": .string("Recent Peer"), "status": .string("Last seen recently"), "avatar": .string("recentAvatar")
            ])
        ]))
        _ = runtime.flush()
        let views = elements(runtime)
        LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: CGSize(width: 292, height: 320))

        func frame(_ element: Element) -> CGRect {
            var frame = element.frame
            var parent = element.layoutParent
            while let ancestor = parent {
                frame = frame.offsetBy(dx: ancestor.frame.minX, dy: ancestor.frame.minY)
                parent = ancestor.layoutParent
            }
            return frame
        }

        for (index, name) in names.enumerated() {
            let avatar = try XCTUnwrap(views.first { $0.style.image == "avatar\(index)" })
            let title = try XCTUnwrap(views.first { $0.style.text == name })
            let tile = try XCTUnwrap(views.first { $0.style.accessibilityLabel == name })
            XCTAssertEqual(frame(avatar), CGRect(x: 12 + 66 * index, y: 10, width: 45, height: 45))
            XCTAssertEqual(frame(title).minY - frame(avatar).maxY, 5)
            let titleWidth = min(name.count * 5, 64)
            let titleX = 1 + 66 * index + Int((Double(66 - titleWidth) / 2).rounded())
            XCTAssertEqual(frame(title), CGRect(x: titleX, y: 60, width: titleWidth, height: 14))
            XCTAssertEqual(frame(tile), CGRect(x: 5 + 66 * index, y: 10, width: 66, height: 74))
        }
        let separator = try XCTUnwrap(views.first { $0.style.id == "recent" })
        XCTAssertEqual(frame(separator), CGRect(x: 0, y: 84, width: 292, height: 20))
        let recentAvatar = try XCTUnwrap(views.first { $0.style.image == "recentAvatar" })
        let recentTitle = try XCTUnwrap(views.first { $0.style.text == "Recent Peer" })
        XCTAssertEqual(frame(recentAvatar), CGRect(x: 10, y: 111, width: 36, height: 36))
        XCTAssertEqual(frame(recentTitle).minX, 56)

        let saved = try XCTUnwrap(views.first { $0.style.accessibilityLabel == "Saved" })
        try invoke(runtime, saved)
        try invoke(runtime, saved, menu: true)
        XCTAssertEqual(events.actions, ["popular", "popularMenu"])
        XCTAssertEqual(events.arguments, Array(repeating: [.string("popular"), .int(1), .string("tile0")], count: 2))
    }

    func testPopularPeersRenderLazyHorizontalListBadgesAndOnlineIndicator() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        let tiles: [Value] = [
            .record(["id": .string("1"), "title": .string("Online"), "avatar": .string("a1"), "badge": .string(""), "muted": .bool(false), "online": .bool(true)]),
            .record(["id": .string("2"), "title": .string("Unread"), "avatar": .string("a2"), "badge": .string("3"), "muted": .bool(false), "online": .bool(true)]),
            .record(["id": .string("3"), "title": .string("Muted"), "avatar": .string("a3"), "badge": .string("9"), "muted": .bool(true), "online": .bool(false)]),
        ]
        runtime.set("results", .list([row("popular", key: "popular", token: 5, height: 84, fields: ["tiles": .list(tiles)])]))
        _ = runtime.flush()
        let views = elements(runtime)
        XCTAssertNotNil(views.first { $0.kind == .hscroll && $0.style.id == "popular" })
        XCTAssertNotNil(views.first { $0.kind == .hlist })
        XCTAssertEqual(views.filter { $0.kind == .circle && $0.style.background == .token("green") }.count, 1)
        XCTAssertEqual(views.filter { $0.style.background == .token("chatBadge") }.count, 1)
        XCTAssertEqual(views.filter { $0.style.background == .token("chatBadgeMuted") }.count, 1)
        let muted = try XCTUnwrap(views.first { $0.style.accessibilityLabel == "Muted" })
        try invoke(runtime, muted, menu: true)
        XCTAssertEqual(events.actions, ["popularMenu"])
        XCTAssertEqual(events.arguments, [[.string("popular"), .int(5), .string("3")]])
    }

    func testPeerActionsCarryTheirPlacementAndOnlyMountPointerControlsOnHover() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        runtime.set("results", .list([row("peer", key: "local.1", token: 18, fields: [
            "title": .string("Leila"), "control": .string("add"), "controlLabel": .string("Add"), "ad": .string("Ad")
        ])]))
        _ = runtime.flush()
        let views = elements(runtime)
        let peer = try XCTUnwrap(views.first { $0.style.id == "local.1" }, LegacyBehavior.peer)
        XCTAssertFalse(views.contains { $0.style.accessibilityLabel == "Add" })
        let ad = try XCTUnwrap(views.first { $0.style.accessibilityLabel == "Ad" }, LegacyBehavior.sponsor)
        try invoke(runtime, peer)
        try invoke(runtime, peer, menu: true)
        try invoke(runtime, ad)
        XCTAssertEqual(peer.style.accessibilityAction, "Add")
        runtime.perform(action: try XCTUnwrap(peer.style.onAccessibilityAction), on: peer, arguments: [.int(0)])
        runtime.perform(action: try XCTUnwrap(peer.style.onHover), on: peer, arguments: [.bool(true)])
        _ = runtime.flush()
        let add = try XCTUnwrap(elements(runtime).first { $0.style.accessibilityLabel == "Add" }, LegacyBehavior.peer)
        try invoke(runtime, add)
        runtime.perform(action: try XCTUnwrap(peer.style.onHover), on: peer, arguments: [.bool(false)])
        _ = runtime.flush()
        XCTAssertFalse(elements(runtime).contains { $0 === add })
        XCTAssertEqual(events.actions, ["open", "menu", "ad", "control", "control"])
        XCTAssertEqual(events.arguments, Array(repeating: [.string("local.1"), .int(18)], count: 5))
    }

    func testStoryAvatarAndVoiceOverActionOpenTheStoryIndependentlyOfThePeer() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        let storyLabel = "VoiceOver.Common.Stories"
        runtime.set("results", .list([
            row("peer", key: "recent.1", token: 18, fields: [
                "title": .string("Leila"), "avatar": .string("leilaAvatar"), "ring": .string("chatlist-ring:1:1:0"),
                "control": .string("remove"), "controlLabel": .string("Remove")
            ]),
            row("peer", key: "local.1", token: 20, fields: [
                "title": .string("Iona"), "avatar": .string("ionaAvatar"), "ring": .string("chatlist-ring:2:1:0")
            ]),
            row("peer", key: "recent.2", token: 21, fields: ["title": .string("Reed"), "avatar": .string("reedAvatar")])
        ]))
        _ = runtime.flush()
        let views = elements(runtime)
        LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: CGSize(width: 292, height: 320))

        let peer = try XCTUnwrap(views.first { $0.style.id == "recent.1" })
        let avatar = try XCTUnwrap(views.first { $0.style.id == "story-recent.1" })
        XCTAssertEqual(avatar.style.accessibilityLabel, storyLabel)
        XCTAssertEqual(avatar.style.accessibilityRole, "button")
        XCTAssertEqual(avatar.frame.size, CGSize(width: 36, height: 36))
        let transitionSource = try XCTUnwrap(views.first { $0.style.id == "avatar-recent.1" })
        XCTAssertEqual(transitionSource.style.image, "leilaAvatar")
        XCTAssertEqual(transitionSource.frame.size, CGSize(width: 32, height: 32))
        XCTAssertEqual(peer.style.accessibilityActions, [storyLabel, "Remove"])
        let storyOnlyPeer = try XCTUnwrap(views.first { $0.style.id == "local.1" })
        XCTAssertEqual(storyOnlyPeer.style.accessibilityAction, storyLabel)
        XCTAssertFalse(try XCTUnwrap(views.first { $0.style.id == "recent.2" }).style.accessibilityActions.contains(storyLabel))

        try invoke(runtime, avatar)
        let action = try XCTUnwrap(peer.style.onAccessibilityAction)
        runtime.perform(action: action, on: peer, arguments: [.int(0)])
        runtime.perform(action: action, on: peer, arguments: [.int(1)])
        let storyOnlyAction = try XCTUnwrap(storyOnlyPeer.style.onAccessibilityAction)
        runtime.perform(action: storyOnlyAction, on: storyOnlyPeer, arguments: [.int(0)])
        try invoke(runtime, peer)
        XCTAssertEqual(events.actions, ["story", "story", "control", "story", "open"])
        let recentArguments: [Value] = [.string("recent.1"), .int(18)]
        XCTAssertEqual(events.arguments, [recentArguments, recentArguments, recentArguments, [.string("local.1"), .int(20)], recentArguments])

        runtime.set("storyLoading", .int(18))
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-ring:1:1:0:loading" })
        XCTAssertFalse(elements(runtime).contains { $0.style.image == "chatlist-ring:2:1:0:loading" })
        runtime.set("storyLoading", .int(0))
        _ = runtime.flush()
        XCTAssertTrue(elements(runtime).contains { $0.style.image == "chatlist-ring:1:1:0" })
    }

    func testMessagePresentationIsLoadedWhenItsRowIsRealized() throws {
        let events = Events()
        var requests: [String] = []
        let runtime = try runtime("chatlist.search", events: events) { libraries in
            libraries.implement("chatList.searchMessage") { arguments in
                guard let key = arguments.first?.asString else { return .null }
                requests.append(key)
                return .record([
                    "id": .string(key), "token": arguments[1], "kind": .string("message"), "height": .int(70),
                    "title": .string("Message"), "label": .string("Message preview"),
                    "preview": .list([.record(["text": .string("Preview")])])
                ])
            }
        }
        runtime.set("results", .list((0..<40).map { index in
            row("message", key: "message.\(index)", token: index + 1, fields: ["deferred": .bool(true)])
        }))
        _ = runtime.flush()
        XCTAssertTrue(requests.isEmpty)
        let list = try XCTUnwrap(runtime.lazyForEaches.first)
        let realized = try XCTUnwrap(runtime.realize(list, row: 12))
        XCTAssertEqual(requests, ["message.12"])
        var label: String?
        realized.forEachDescendant { element in
            if element.style.id == "message.12" { label = element.style.accessibilityLabel }
        }
        XCTAssertEqual(label, "Message preview")
    }

    func testLoadingShimmerFillsTheRemainingViewportAndClipsBarsOnNarrowResize() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        runtime.set("viewportWidth", .int(292))
        runtime.set("viewportHeight", .int(240))
        runtime.set("results", .list([
            row("separator", key: "recent", token: 1, height: 20, fields: ["title": .string("RECENT")]),
            row("peer", key: "recent.1", token: 2, fields: ["title": .string("Leila")]),
            row("loading", key: "loading", token: 3, height: 350, fields: [:])
        ]))
        _ = runtime.flush()
        let placeholder = try XCTUnwrap(elements(runtime).first { $0.style.id == "loading" })
        LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: CGSize(width: 292, height: 240))
        XCTAssertEqual(placeholder.frame, CGRect(x: 1, y: 70, width: 290, height: 170))
        XCTAssertEqual(placeholder.style.accessibilityLabel, "VoiceOver.Common.Loading")
        let sweep = try XCTUnwrap(placeholder.children.first)
        guard case let .record(gradient) = sweep.style.gradient,
              case let .record(mask) = sweep.style.mask else { return XCTFail("Missing shimmer sweep and mask") }
        XCTAssertEqual(gradient["type"], .string("shimmer"))
        XCTAssertEqual(gradient["vertical"], .bool(true))
        let path = try XCTUnwrap(mask["path"]?.asString)
        for shape in ["M 74 12 h 52", "M 74 31 h 112", "M 204 31 h 52", "M 74 50 h 52", "M 255 9 h 22", "M 70 69 H 290 V 70 H 70 Z", "M 35 150"] {
            XCTAssertTrue(path.contains(shape), shape)
        }

        runtime.set("viewportWidth", .int(150))
        _ = runtime.flush()
        LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: CGSize(width: 150, height: 240))
        XCTAssertEqual(placeholder.frame, CGRect(x: 1, y: 70, width: 148, height: 170))
        guard case let .record(narrowMask) = sweep.style.mask else { return XCTFail("Missing narrow shimmer mask") }
        let narrowPath = try XCTUnwrap(narrowMask["path"]?.asString)
        XCTAssertTrue(narrowPath.contains("M 74 31 h 61"))
        XCTAssertFalse(narrowPath.contains("M 204 31"))
    }

    func testStoriesSectionsAndApprovalRouteToTheirOwnActions() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        runtime.set("results", .list([
            row("stories", key: "stories", token: 2, fields: ["title": .string("2 stories"), "status": .string("#demo"), "storyAvatars": .list([])]),
            row("separator", key: "separator.0", token: 3, fields: ["title": .string("RECENT"), "button": .string("Clear")]),
            row("approve", key: "empty.posts", token: 4, fields: ["title": .string("Limit reached"), "query": .string("demo"), "button": .string("Search for 10 Stars")])
        ]))
        _ = runtime.flush()
        let views = elements(runtime)
        try invoke(runtime, XCTUnwrap(views.first { $0.style.id == "stories" }, LegacyBehavior.stories))
        try invoke(runtime, XCTUnwrap(views.first { $0.style.accessibilityLabel == "Clear" }, LegacyBehavior.sections))
        let approve = try XCTUnwrap(views.first { $0.style.accessibilityLabel == "Search for 10 Stars" }, LegacyBehavior.approval)
        XCTAssertFalse(approve.style.disabled)
        try invoke(runtime, approve)
        XCTAssertEqual(events.actions, ["open", "separator", "approve"])
        XCTAssertEqual(events.arguments, [[.string("stories"), .int(2)], [.string("separator.0"), .int(3)], [.string("empty.posts"), .int(4)]])
    }

    func testAReplacementOfferKeepsTheRowAndReplacesThePressedControl() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        func offer(_ token: Int, _ label: String) -> Value {
            row("approve", key: "approval", token: token, fields: ["title": .string("Limit reached"), "query": .string("demo"), "button": .string(label)])
        }
        runtime.set("results", .list([offer(7, "Search for 10 Stars")]))
        _ = runtime.flush()
        let first = elements(runtime)
        let anchor = try XCTUnwrap(first.first { $0.style.id == "approval" })
        let pressed = try XCTUnwrap(first.first { $0.style.accessibilityLabel == "Search for 10 Stars" })
        runtime.set("results", .list([offer(8, "Search for 12 Stars")]))
        _ = runtime.flush()
        let second = elements(runtime)
        XCTAssertTrue(second.first { $0.style.id == "approval" } === anchor)
        XCTAssertFalse(second.contains { $0 === pressed })
        let replacement = try XCTUnwrap(second.first { $0.style.accessibilityLabel == "Search for 12 Stars" })
        try invoke(runtime, replacement)
        XCTAssertEqual(events.arguments, [[.string("approval"), .int(8)]])
    }

    func testGlobalPostSearchApprovalFillsThePanelAndActivatesTheOfferedQuery() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search", events: events)
        let size = CGSize(width: 220, height: 350)

        func layout(query: String, token: Int) -> [Element] {
            let label = query.isEmpty ? "Search" : "Search " + query
            runtime.set("results", .list([row("approve", key: "empty.globalPosts", token: token, height: 220, fields: [
                "title": .string("Global Search"), "status": .string("Search for public posts"), "query": .string(query),
                "button": .string(label), "searchPrefix": .string("Search"), "description": .string("1000 free searches remaining today")
            ])]))
            _ = runtime.flush()
            let views = elements(runtime)
            LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: size)
            return views
        }

        let empty = layout(query: "", token: 1)
        let emptyButton = try XCTUnwrap(empty.first { $0.style.id == "global-post-search-approve" })
        XCTAssertEqual(emptyButton.frame.size, CGSize(width: 180, height: 46))
        XCTAssertEqual(emptyButton.style.accessibilityLabel, "Search")
        XCTAssertTrue(emptyButton.style.disabled)
        XCTAssertFalse(empty.contains { $0.style.image == "icon.globalPostSearch" })
        try invoke(runtime, emptyButton)
        XCTAssertTrue(events.actions.isEmpty)

        let query = "a public search query longer than the available space"
        let typed = layout(query: query, token: 2)
        let button = try XCTUnwrap(typed.first { $0.style.id == "global-post-search-approve" })
        let search = try XCTUnwrap(typed.first { $0.style.image == "icon.globalPostSearch" })
        let chevron = try XCTUnwrap(typed.first { $0.style.image == "icon.globalPostSearchChevron" })
        XCTAssertEqual(button.frame, emptyButton.frame)
        XCTAssertTrue(search.frame.maxX < chevron.frame.minX)
        XCTAssertLessThanOrEqual(chevron.frame.maxX, button.frame.width)
        XCTAssertEqual(button.style.accessibilityLabel, "Search " + query)
        XCTAssertFalse(button.style.disabled)
        try invoke(runtime, button)
        XCTAssertEqual(events.actions, ["approve"])
        XCTAssertEqual(events.arguments, [[.string("empty.globalPosts"), .int(2)]])
    }

    func testSearchTabsAndForumIconChoicesAreIndividuallyAccessible() throws {
        let events = Events()
        let runtime = try runtime("chatlist.search-tabs", events: events)
        runtime.set("viewportHeight", .int(70))
        runtime.set("tabs", .list([.record(["id": .string("1"), "title": .string("Topics")])]))
        runtime.set("selected", .string("1"))
        runtime.set("selectedIcon", .string("101"))
        runtime.set("icons", .list([
            .record(["id": .string("101"), "label": .string("Topics 1"), "media": .string("icon.one")]),
            .record(["id": .string("102"), "label": .string("Topics 2"), "media": .string("icon.two")])
        ]))
        _ = runtime.flush()
        let views = elements(runtime)
        LayoutEngine(measurer: SearchMeasurer()).layout(runtime.root, in: CGSize(width: 200, height: 70))
        let tabs = try XCTUnwrap(views.first { $0.style.id == "search-tabs" })
        XCTAssertEqual(tabs.style.accessibilityRole, "tabGroup")
        let selectedIcon = try XCTUnwrap(views.first { $0.style.id == "search-icon.101" })
        XCTAssertEqual(selectedIcon.frame.size, CGSize(width: 30, height: 40))
        let badge = try XCTUnwrap(selectedIcon.children.first { $0.kind == .image })
        XCTAssertEqual(badge.style.image, "icon.chatListForumTopicTagSelected")
        XCTAssertEqual(badge.frame, CGRect(x: 0, y: 7, width: 30, height: 26))
        let emoji = try XCTUnwrap(selectedIcon.children.first { $0.kind == .media })
        XCTAssertEqual(emoji.frame, CGRect(x: 5, y: 12, width: 16, height: 16))
        for (key, name) in [("search-tab.1", "Topics"), ("search-icon.101", "Topics 1"), ("search-icon.102", "Topics 2")] {
            let view = try XCTUnwrap(views.first { $0.style.id == key }, LegacyBehavior.filters)
            XCTAssertEqual(view.style.accessibilityLabel, name)
            XCTAssertEqual(view.style.accessibilityRole, "radioButton")
            try invoke(runtime, view)
        }
        XCTAssertEqual(events.actions, ["selectTab", "selectIcon", "selectIcon"])
        XCTAssertEqual(events.arguments, [[.string("1")], [.string("101")], [.string("102")]])
        runtime.set("viewportHeight", .int(30))
        _ = runtime.flush()
        XCTAssertFalse(elements(runtime).contains { $0.style.id == "search-icon.101" })
    }
}
