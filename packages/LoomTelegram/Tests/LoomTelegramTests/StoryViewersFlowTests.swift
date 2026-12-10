import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

final class StoryViewersFlowTests: XCTestCase {
    private final class Screen {
        let runtime: LoomRuntime
        var calls: [String: [[Value]]] { events.calls }
        var subscriptions: [[Value]] { events.subscriptions }
        var cancelledPages: Int { events.cancelledPages }
        private let events: Events

        private final class Events {
            var calls: [String: [[Value]]] = [:]
            var subscriptions: [[Value]] = []
            var cancelledPages = 0
            var push: ((Value) -> Void)?
        }

        init(story: Value) throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent("StoriesUI/Sources/StoriesUI/Loom/stories.viewers.loom"), encoding: .utf8)
            let registry = LoomTelegramLibraries.registry()
            let events = Events()
            self.events = events
            registry.implementSource("storyViewers.story") { _, _, update in
                update(story)
                return {}
            }
            registry.implementSource("storyViewers.page") { args, _, update in
                events.subscriptions.append(args)
                events.push = update
                return { events.cancelledPages += 1 }
            }
            for name in ["loadMore", "openStory", "openRepost", "openPremium", "updateViewer"] {
                registry.implementAction("storyViewers." + name) { args, call in
                    events.calls[name, default: []].append(args)
                    if name == "updateViewer" {
                        call.send(args[2].text, [.string("StoryView.Tooltip.Block"), .string("Alice")])
                    }
                }
            }
            for name in ["menu", "done", "toast"] {
                registry.implementAction("ui." + name) { args, _ in events.calls[name, default: []].append(args) }
            }
            let document = try LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: registry, trust: .app)
            runtime = LoomRuntime(document: document, lazy: false, libraries: registry, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        func publish(_ page: Value) {
            events.push?(page)
            _ = runtime.flush()
        }

        func element(_ id: String) -> Element? {
            _ = runtime.flush()
            func search(_ element: Element) -> Element? {
                if element.style.id == id { return element }
                return element.children.lazy.compactMap(search).first
            }
            return search(runtime.root)
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onTap, id), on: element)
            _ = runtime.flush()
        }

        func menu(_ id: String) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.perform(action: try XCTUnwrap(element.style.onMenu, id), on: element)
        }

        func change(_ id: String, value: Value) throws {
            let element = try XCTUnwrap(element(id), id)
            runtime.writeBinding(element, value)
            _ = runtime.flush()
        }
    }

    private func story(seen: Int = 24, reacted: Int = 12, forwarded: Int = 0, channel: Bool = false, restricted: Bool = false, expired: Bool = false, premium: Bool = false) -> Value {
        .record([
            "views": .record(["seen": .int(seen), "reacted": .int(reacted), "forwarded": .int(forwarded)]),
            "channel": .bool(channel), "audience": restricted ? .int(1) : .null,
            "timestamp": .int(expired ? 86_401 : 86_400), "expiresAt": .int(0), "premium": .bool(premium),
        ])
    }

    private func row(_ kind: String, peer: String, ring: Bool = false, menu: Bool = true) -> Value {
        .record([
            "id": .string("\(kind)-\(peer)"), "kind": .string(kind), "peerId": .string(peer), "name": .string("Alice"),
            "shortName": .string("Alice"), "date": .string("Today at 09:00"), "avatar": .string("peer:\(peer)"),
            "ringImage": ring ? .string("storyViewers:ring:\(kind)-\(peer):1:0:false:false") : .null,
            "preview": kind == "repost" ? .string("preview") : .null,
            "reaction": .null, "builtinReaction": .bool(false), "premium": .bool(false), "mark": .null, "markWidth": .int(0),
            "menu": menu ? .record(["hidesStories": .bool(false), "blocked": .bool(false), "contact": .bool(false)]) : .null,
        ])
    }

    private func page(_ rows: [Value], total: Int? = nil) -> Value {
        .record(["rows": .list(rows), "loaded": .int(rows.count), "total": .int(total ?? rows.count)])
    }

    func testSortContactsSearchAndPagination() throws {
        let screen = try Screen(story: story())
        XCTAssertEqual(screen.runtime.document.meta["presentation"], .string("modal"))
        XCTAssertEqual(screen.runtime.document.meta["autoFocus"], .bool(false))
        XCTAssertEqual(screen.runtime.document.meta["typeFocus"], .string("search"))
        XCTAssertEqual(screen.runtime.document.meta["width"], .int(350))
        XCTAssertEqual(screen.runtime.document.meta["background"], .string("card"))
        XCTAssertEqual(screen.runtime.document.meta["modalBackground"], .string("card"))
        XCTAssertEqual(screen.subscriptions, [[.string("everyone"), .string(""), .string("")]])
        screen.publish(page([row("view", peer: "42")], total: 24))
        let viewerRow = try XCTUnwrap(screen.element("view-42"))
        func find(_ e: Element, _ match: (Element) -> Bool) -> Element? {
            if match(e) { return e }
            for child in e.children {
                if let hit = find(child, match) { return hit }
            }
            return nil
        }
        let divider = try XCTUnwrap(find(viewerRow) { $0.kind == .divider })
        XCTAssertEqual(divider.style.padding.leading, 62)
        try screen.tap("sort")
        let sortMenu = try XCTUnwrap(screen.calls["menu"]?.last)
        XCTAssertEqual(sortMenu[0], .string("sorted"))
        XCTAssertEqual(LoomMenuItem.parse(sortMenu[1]).map(\.reply), [.string("reactions"), .string("reposts"), .string("recent")])
        XCTAssertEqual(LoomMenuItem.parse(sortMenu[1]).first?.icon, "menu_check_selected")
        XCTAssertTrue(screen.runtime.handle("sorted", [.string("recent")]))
        _ = screen.runtime.flush()
        XCTAssertNil(try XCTUnwrap(screen.element("mode")).style.background)
        XCTAssertTrue(screen.runtime.handle("select", [.string("mode"), .int(1)]))
        _ = screen.runtime.flush()
        let search = try XCTUnwrap(screen.element("search"))
        XCTAssertEqual(search.kind, .searchField)
        XCTAssertEqual(search.style.height, 30)
        XCTAssertEqual(search.style.margin?.leading, 15)
        XCTAssertEqual(search.style.margin?.trailing, 15)
        try screen.change("search", value: .string("Ada"))
        XCTAssertEqual(screen.subscriptions.last, [.string("contacts"), .string("recent"), .string("Ada")])
        XCTAssertEqual(screen.cancelledPages, 3)
        screen.publish(page([]))
        XCTAssertNil(screen.element("view-42"))
        XCTAssertNotNil(screen.element("emptySearch"))
        try screen.change("search", value: .string(""))
        XCTAssertEqual(screen.subscriptions.last, [.string("contacts"), .string("recent"), .string("")])
        XCTAssertTrue(screen.runtime.handle("loadMore", [.string("list")]))
        XCTAssertEqual(screen.calls["loadMore"], [[]])
        XCTAssertEqual(screen.runtime.value(of: "sort"), .string("recent"))
        XCTAssertEqual(screen.runtime.value(of: "mode"), .int(1))
        XCTAssertEqual(screen.runtime.value(of: "query"), .string(""))
        screen.runtime.stopSources()
        XCTAssertEqual(screen.cancelledPages, 5)
    }

    func testOpeningStoriesRepostsAndProfileAndModeratingViewer() throws {
        let screen = try Screen(story: story(seen: 2, reacted: 1))
        screen.publish(page([row("view", peer: "42", ring: true), row("repost", peer: "51", menu: false)]))
        try screen.tap("avatar-view-42")
        XCTAssertEqual(screen.calls["openStory"], [[.string("view-42")]])
        XCTAssertEqual(screen.runtime.value(of: "opening"), .string("view-42"))
        XCTAssertTrue(screen.runtime.handle("storyOpened", [.string("view-42")]))
        XCTAssertEqual(screen.runtime.value(of: "opening"), .string(""))
        try screen.tap("repost-repost-51")
        XCTAssertEqual(screen.calls["openRepost"], [[.string("repost-51")]])

        try screen.menu("repost-51")
        XCTAssertNil(screen.calls["menu"])
        try screen.menu("view-42")
        let menu = try XCTUnwrap(screen.calls["menu"]?.last)
        XCTAssertEqual(menu[0], .string("viewerMenuPicked"))
        let items = LoomMenuItem.parse(menu[1])
        XCTAssertEqual(items.map(\.icon), ["menu_stories", nil, "menu_delete"])
        XCTAssertTrue(items[1].separator)
        XCTAssertTrue(items[2].destructive)
        XCTAssertTrue(screen.runtime.handle("viewerMenuPicked", [items[2].reply]))
        XCTAssertEqual(screen.calls["updateViewer"], [[.string("42"), .string("block"), .string("viewerUpdated")]])
        let replied = expectation(description: "localized moderation toast")
        DispatchQueue.main.async {
            XCTAssertEqual(screen.calls["toast"], [[.string("StoryView.Tooltip.Block")]])
            replied.fulfill()
        }
        wait(for: [replied], timeout: 1)

        try screen.tap("view-42")
        try screen.tap("close")
        XCTAssertEqual(screen.calls["done"], [[.string("42")], []])
    }

    func testPremiumGatingAndMissingViewerFooter() throws {
        let expired = try Screen(story: story(reacted: 0, expired: true))
        expired.publish(page([row("view", peer: "42")]))
        XCTAssertNil(expired.element("view-42"))
        XCTAssertNil(expired.element("search"))
        XCTAssertNil(expired.element("mode"))
        XCTAssertNil(expired.element("sort"))
        let empty = try XCTUnwrap(expired.element("empty"))
        func findMedia(_ e: Element) -> Element? {
            e.kind == .media ? e : e.children.lazy.compactMap(findMedia).first
        }
        XCTAssertEqual(findMedia(empty)?.style.image, "lottie:duck_empty")
        try expired.tap("premium")
        XCTAssertEqual(expired.calls["openPremium"], [[]])

        let premium = try Screen(story: story(seen: 15, reacted: 0, premium: true))
        premium.publish(page([row("view", peer: "42")]))
        XCTAssertNotNil(premium.element("view-42"))
        XCTAssertNotNil(premium.element("search"))
        XCTAssertNotNil(premium.element("notRecorded"))
        XCTAssertNil(premium.element("mode"))
    }

    func testChannelSortOmitsReactionsAndRestrictedAudienceHidesSegments() throws {
        let channel = try Screen(story: story(reacted: 12, forwarded: 12, channel: true))
        channel.publish(page([]))
        XCTAssertNil(channel.element("mode"))
        XCTAssertNotNil(channel.element("search"))
        try channel.tap("sort")
        let menu = try XCTUnwrap(channel.calls["menu"]?.last)
        let items = LoomMenuItem.parse(menu[1])
        XCTAssertEqual(items.map(\.reply), [.string("reposts"), .string("recent")])
        XCTAssertEqual(items.first?.icon, "menu_check_selected")

        let restricted = try Screen(story: story(restricted: true))
        restricted.publish(page([]))
        XCTAssertNil(restricted.element("mode"))
        XCTAssertNotNil(restricted.element("search"))
    }

    func testSearchBandVisibilityKeepsTypingAvailableAtFifteenViewers() throws {
        let belowThreshold = try Screen(story: story(seen: 14))
        belowThreshold.publish(page([]))
        XCTAssertNil(belowThreshold.element("search"))
        XCTAssertEqual(belowThreshold.element("empty")?.style.height, 450)

        let atThreshold = try Screen(story: story(seen: 15))
        atThreshold.publish(page([]))
        let search = try XCTUnwrap(atThreshold.element("search"))
        XCTAssertEqual(search.style.height, 0)
        XCTAssertEqual(atThreshold.element("empty")?.style.height, 450)
        try atThreshold.change("search", value: .string("Ada"))
        XCTAssertEqual(atThreshold.subscriptions.last, [.string("everyone"), .string(""), .string("Ada")])

        let aboveThreshold = try Screen(story: story(seen: 16))
        aboveThreshold.publish(page([]))
        XCTAssertEqual(aboveThreshold.element("search")?.style.height, 30)
        XCTAssertEqual(aboveThreshold.element("empty")?.style.height, 410)
    }
}
