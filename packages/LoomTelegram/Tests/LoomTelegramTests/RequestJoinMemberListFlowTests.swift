import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-078):
// - Subscribes to the chat peer and to the importers context state; nothing is shown until the peer is known (RequestJoinMemberListController.swift:303-323, 82)
// - Before the first page the screen shows a progress row (223-238)
// - With no requests it shows the thumbs-up empty notice, channel or group wording (200-222, 212)
// - The header describes join requests and its link opens the invite links screen (99-113, 107-108)
// - The list header shows the server total; rows skip approved, added and dismissed requesters (172, 182)
// - Approve/Add marks the row reviewed, shows the channel or group "added" toast with the requester name and calls manager.update(.approve) (268-290)
// - Dismiss marks the row reviewed and calls manager.update(.deny) (292-298)
// - Tapping a requester's avatar opens their profile; the rest of the row is not tappable (PeerRequestJoinRowItem avatar handler, 299-300)
// - The More bar menu offers Search, Approve All (updateAll .approve) and Dismiss All (updateAll .deny) (404-434)
// - Cmd+F (searchKeyInvocation) toggles search; closing it drops the query (454-470)
// - A search query starts a server search with .requests(query:), shows loading, then results or the "no results" notice (328-358, 128-158)
// - Scrolling to the bottom loads more requests (473-481)
// - The More bar hides when no pending requests remain (484-486)
// - Analytics screen peerInfoJoinRequests, title RequestJoin.List.Title (401, 446)

final class RequestJoinMemberListFlowTests: XCTestCase {
    private final class Harness {
        var updateData: ((Value) -> Void)?
        var updateSearch: ((Value) -> Void)?
        var queries: [String] = []
        var cancelledQueries: [String] = []
        var calls: [(String, [Value])] = []
        private(set) var runtime: LoomRuntime!

        init() throws {
            var root = URL(fileURLWithPath: #filePath)
            for _ in 0..<4 { root.deleteLastPathComponent() }
            let source = try String(contentsOf: root.appendingPathComponent(
                "InviteLinksUI/Sources/InviteLinksUI/Loom/invitelinks.joinrequests.loom"
            ), encoding: .utf8)
            let libraries = LoomTelegramLibraries.registry()
            let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
            libraries.implementSource("RequestJoinMemberList.state") { [weak self] _, _, update in
                self?.updateData = update
                return {}
            }
            libraries.implementSource("RequestJoinMemberList.search") { [weak self] args, _, update in
                let query = args[0].text
                self?.queries.append(query)
                if query.isEmpty {
                    update(.null)
                } else {
                    self?.updateSearch = update
                    update(Self.search(query, ready: false, rows: []))
                }
                return { [weak self] in self?.cancelledQueries.append(query) }
            }
            libraries.implement("RequestJoinMemberList.noticeText") { args in .string("plain: " + args[0].text) }
            for name in ["RequestJoinMemberList.review", "RequestJoinMemberList.reviewAll", "RequestJoinMemberList.loadMore",
                         "RequestJoinMemberList.openInviteLinks", "inviteDetails.openProfile", "ui.menu", "ui.toast", "ui.pass"] {
                libraries.implementAction(name) { [weak self] args, _ in self?.calls.append((name, args)) }
            }
            let environment = DefaultEnvironment(strings: [
                "RequestJoin.List.Tooltip.Approved.Channel": "**%@** has been added to the channel.",
                "RequestJoin.List.Tooltip.Approved.Group": "**%@** has been added to the group.",
            ])
            runtime = LoomRuntime(document: document, environment: environment, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()
        }

        static func row(_ id: String, title: String, about: Value = .null) -> Value {
            .record(["id": .string(id), "avatar": .string("peer:" + id), "title": .string(title), "about": about, "date": "Yesterday"])
        }

        static func search(_ query: String, ready: Bool = true, rows: [Value]) -> Value {
            .record(["query": .string(query), "ready": .bool(ready), "count": .int(rows.count), "requests": .list(rows)])
        }

        func setData(_ rows: [Value], channel: Bool = false, loaded: Bool = true) {
            updateData?(.record(["ready": .bool(true), "hasChat": .bool(true), "channel": .bool(channel),
                                 "loaded": .bool(loaded), "count": .int(rows.count), "requests": .list(rows)]))
            _ = runtime.flush()
        }

        func setSearch(_ query: String, rows: [Value]) {
            updateSearch?(Self.search(query, rows: rows))
            _ = runtime.flush()
        }

        func elements() -> [String: Element] {
            var ids: [String: Element] = [:]
            func visit(_ element: Element) {
                if !element.style.id.isEmpty { ids[element.style.id] = element }
                element.children.forEach(visit)
            }
            visit(runtime.root)
            return ids
        }

        func tap(_ id: String) throws {
            let element = try XCTUnwrap(elements()[id])
            runtime.perform(action: try XCTUnwrap(element.style.onTap), on: element)
            _ = runtime.flush()
        }

        func event(_ name: String, _ args: [Value] = []) {
            XCTAssertTrue(runtime.handle(name, args))
            _ = runtime.flush()
        }
    }

    func testProfileLinkAndReviewActions() throws {
        let screen = try Harness()
        let alice = Harness.row("10", title: "Alice", about: "Hello")
        let bob = Harness.row("20", title: "Bob")
        screen.setData([alice, bob], channel: true)
        XCTAssertNil(screen.elements()["10"]?.style.onTap)
        XCTAssertNotNil(screen.elements()["10"])
        try screen.tap("avatar-10")
        let link = try XCTUnwrap(screen.elements()["invite-links"])
        screen.runtime.perform(action: try XCTUnwrap(link.style.onLink), on: link, arguments: [""])
        try screen.tap("approve-10")
        XCTAssertNil(screen.elements()["10"])
        try screen.tap("dismiss-20")
        XCTAssertNil(screen.elements()["20"])
        screen.event("review", ["20", .bool(false)])
        XCTAssertEqual(screen.calls.map(\.0), ["inviteDetails.openProfile", "RequestJoinMemberList.openInviteLinks",
                                                "ui.toast", "RequestJoinMemberList.review", "RequestJoinMemberList.review"])
        XCTAssertEqual(screen.calls.first?.1, ["10"])
        XCTAssertEqual(screen.calls.first { $0.0 == "ui.toast" }?.1, ["plain: **Alice** has been added to the channel."])
        XCTAssertEqual(screen.calls.suffix(2).map(\.1), [["10", .bool(true)], ["20", .bool(false)]])
        XCTAssertEqual(screen.runtime.value(of: "reviewed"), .list(["10", "20"]))
        screen.setData([], channel: true)
        XCTAssertNotNil(screen.elements()["empty"])
    }

    func testSearchLoadingResultsPaginationAndCancellation() throws {
        let screen = try Harness()
        screen.setData([Harness.row("10", title: "Alice")])
        screen.event("key", ["search"])
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(true))
        screen.event("search", ["Bo"])
        XCTAssertNotNil(screen.elements()["search-loading"])
        XCTAssertNil(screen.elements()["10"])
        screen.setSearch("Bo", rows: [Harness.row("20", title: "Bob")])
        XCTAssertNotNil(screen.elements()["20"])
        screen.event("scrollEnd")
        try screen.tap("approve-20")
        XCTAssertNil(screen.elements()["20"])
        XCTAssertEqual(screen.calls.first { $0.0 == "ui.toast" }?.1, ["plain: **Bob** has been added to the group."])
        screen.event("search", ["Nobody"])
        XCTAssertNotNil(screen.elements()["search-loading"])
        screen.setSearch("Nobody", rows: [])
        XCTAssertNotNil(screen.elements()["search-empty"])
        screen.event("key", ["search"])
        XCTAssertEqual(screen.runtime.value(of: "query"), "")
        XCTAssertNotNil(screen.elements()["10"])
        screen.event("scrollEnd")
        screen.event("key", ["return"])
        XCTAssertEqual(screen.queries, ["", "Bo", "Nobody", ""])
        XCTAssertEqual(screen.cancelledQueries, ["", "Bo", "Nobody"])
        XCTAssertEqual(screen.calls.filter { $0.0 == "RequestJoinMemberList.loadMore" }.map(\.1), [["Bo"], [""]])
        XCTAssertEqual(screen.calls.filter { $0.0 == "RequestJoinMemberList.review" }.map(\.1), [["20", .bool(true)]])
        XCTAssertEqual(screen.calls.last?.0, "ui.pass")
    }

    func testLoadingAndBulkMenu() throws {
        let screen = try Harness()
        screen.setData([], loaded: false)
        XCTAssertNotNil(screen.elements()["loading"])
        screen.event("rightButton")
        XCTAssertTrue(screen.calls.isEmpty)
        screen.setData([Harness.row("10", title: "Alice")])
        screen.event("rightButton")
        XCTAssertEqual(screen.calls.first?.0, "ui.menu")
        XCTAssertEqual(screen.calls.first?.1.first, "pickAction")
        screen.event("pickAction", ["search"])
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(true))
        screen.event("pickAction", ["approveAll"])
        screen.event("pickAction", ["dismissAll"])
        XCTAssertEqual(screen.calls.suffix(2).map(\.0), Array(repeating: "RequestJoinMemberList.reviewAll", count: 2))
        XCTAssertEqual(screen.calls.suffix(2).map(\.1), [[.bool(true)], [.bool(false)]])
        screen.setData([])
        XCTAssertNotNil(screen.elements()["empty"])
        XCTAssertEqual(screen.runtime.value(of: "bar"), .record(["image": "icon.chatActions", "label": "VoiceOver.Common.More", "hidden": .bool(true)]))
    }
    func testMetaBarVisibilityAndChannelGroupWording() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent(
            "InviteLinksUI/Sources/InviteLinksUI/Loom/invitelinks.joinrequests.loom"
        ), encoding: .utf8)
        let doc = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: LoomTelegramLibraries.registry(), trust: .app).encoded())
        XCTAssertEqual(doc.title, "RequestJoin.List.Title")
        XCTAssertEqual(doc.meta["analytics"], .string("peer_info.join_requests"))
        XCTAssertEqual(doc.meta["search"], .string("searching"))
        XCTAssertEqual(doc.meta["rightButton"], .string("bar"))

        let screen = try Harness()
        XCTAssertNil(screen.elements()["loading"])
        screen.setData([Harness.row("10", title: "Alice")])
        XCTAssertEqual(screen.runtime.value(of: "bar"), .record(["image": "icon.chatActions", "label": "VoiceOver.Common.More", "hidden": .bool(false)]))
        XCTAssertTrue(texts(screen.runtime).contains("RequestJoin.List.Approve.Group"))
        screen.setData([Harness.row("10", title: "Alice")], channel: true)
        XCTAssertTrue(texts(screen.runtime).contains("RequestJoin.List.Approve.Channel"))
        screen.event("scrollEnd")
        XCTAssertEqual(screen.calls.filter { $0.0 == "RequestJoinMemberList.loadMore" }.map(\.1), [[""]])
        screen.event("pickAction", ["search"])
        screen.event("search", ["Al"])
        screen.event("pickAction", ["search"])
        XCTAssertEqual(screen.runtime.value(of: "searching"), .bool(false))
        XCTAssertEqual(screen.runtime.value(of: "query"), "")
        XCTAssertNotNil(screen.elements()["10"])
        screen.event("open", ["99"])
        XCTAssertFalse(screen.calls.contains { $0.0 == "inviteDetails.openProfile" })
        screen.setData([], channel: true)
        XCTAssertNotNil(screen.elements()["empty"])
        XCTAssertEqual(screen.runtime.value(of: "bar"), .record(["image": "icon.chatActions", "label": "VoiceOver.Common.More", "hidden": .bool(true)]))
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        var out: [String] = []
        func visit(_ e: Element) { if !e.style.text.isEmpty { out.append(e.style.text) }; e.children.forEach(visit) }
        visit(runtime.root)
        return out
    }
}
