import XCTest
@testable import LoomCompiler
import LoomApp; @testable import LoomCore
import LoomTelegram
#if !LOOM_PORTABLE
@_spi(LoomTools) @testable import LoomUI
#endif

final class ShareExtensionFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "initial load populates root peer list with Saved Messages and invokes readyOnce once folders and items are ready",
        "chat folder tabs appear when more than one folder exists at root while not searching, switch filters, scroll the list to top, and fall back to default folder if the selected folder is removed",
        "search focus hides folder tabs, displays recent/search sections and empty search state, and tracks peers selected during search for root promotion",
        "multi-selection toggles peer checkmarks, keeps selection synchronized, enables Send button and Return key, and sends selected peers with threadIds",
        "forum and monoforum peers drill down into topics when unselected; tapping a topic selects the forum peer with its threadId and pops back; tapping an already-selected forum peer deselects it and clears its threadId",
        "community peers drill down into linked child chats, reflect child selection on the parent community checkmark, and support 2-level community to forum to topic drill-down",
        "close/back button and Escape cascade through account menu, destination stack pop with search clear, non-empty search clear, and cancel",
        "multi-account avatar button appears only with multiple accounts, opens the account switcher overlay, and switches accounts on selection",
    ]

    private func source() throws -> String {
        try String(contentsOf: featureLoomFile("../TelegramShare/Loom/share.extension.loom"), encoding: .utf8)
    }

    private func realizeLists(_ runtime: LoomRustSession) {
        _ = runtime.flush()
        runtime.realizeFixtureRows()
        _ = runtime.flush()
    }

    private func find(_ runtime: LoomRustSession, _ id: String) -> Element? {
        realizeLists(runtime)
        return runtime.fixtureElement(id)
    }

    private func tap(_ runtime: LoomRustSession, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        realizeLists(runtime)
    }

    private func topicContent(_ runtime: LoomRustSession, _ id: String) throws -> [String] {
        var out: [String] = []
        func visit(_ e: Element) {
            if e.kind == .image || e.kind == .media { out.append(e.style.image) }
            if e.kind == .text { out.append(e.style.text) }
            e.children.forEach(visit)
        }
        visit(try XCTUnwrap(find(runtime, id), id))
        return out
    }

    private func badgeColors(_ runtime: LoomRustSession, _ id: String) throws -> [[String]] {
        var out: [[String]] = []
        try XCTUnwrap(find(runtime, id), id).forEachDescendant {
            if case let .record(gradient) = $0.style.gradient { out.append((gradient["colors"]?.asList ?? []).map { $0.text }) }
        }
        return out
    }

    private func divided(_ e: Element) -> Bool { e.kind == .divider || e.children.contains(where: divided) }

    private func layout(_ runtime: LoomRustSession, describe: ((Element) -> String)? = nil) -> [String] {
        realizeLists(runtime)
        var list: Element?
        runtime.root.forEachDescendant { if list == nil && $0.lazyRows != nil { list = $0 } }
        return (list?.lazyRows ?? []).compactMap { row in
            guard var row else { return nil }
            while row.style.id.isEmpty, row.children.count == 1 { row = row.children[0] }
            let content = row.style.id.isEmpty ? row.children[0] : row
            if let describe { return describe(content) }
            let title = content.children.first { $0.kind == .text }?.style.text ?? ""
            return "\(content.style.id) \(title)" + (divided(row) ? " -" : "")
        }
    }

    private func selectedPeerIds(_ runtime: LoomRustSession) -> [String] {
        (runtime.value(of: "selectedPeerIds")?.asList ?? []).map(\.text)
    }

    private func threadId(_ runtime: LoomRustSession, for peerId: String) -> String {
        guard case let .record(fields) = runtime.value(of: "threadIds") else { return "" }
        return fields[peerId]?.text ?? ""
    }

    private func row(
        id: String,
        kind: String = "peer",
        peerId: String = "",
        threadId: String = "",
        avatar: String = "",
        topicMedia: String = "",
        topicTitle: String? = nil,
        title: String = "",
        isCommunity: Bool = false,
        isForum: Bool = false,
        isMonoforum: Bool = false,
        iconColor: Int? = 0xFB6F5F
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string(kind),
            "peerId": .string(peerId),
            "threadId": .string(threadId),
            "avatar": .string(avatar.isEmpty && kind == "peer" ? "peer:\(peerId)" : avatar),
            "topicTitle": topicTitle.map(Value.string) ?? .null,
            "topicMedia": topicMedia.isEmpty ? .null : .string(topicMedia),
            "isSaved": .bool(avatar == "peerLook:saved"),
            "iconColor": iconColor.map(Value.int) ?? .null,
            "title": .string(title),
            "isCommunity": .bool(isCommunity),
            "isForum": .bool(isForum),
            "isMonoforum": .bool(isMonoforum),
        ])
    }

    private func items(_ rows: [Value], saved: Value = .null, mode: String = "chats", id: String = "", query: String = "", title: String = "", children: Value = .record([:]), loading: Bool = false) -> Value {
        .record(["ready": .bool(true), "loading": .bool(loading), "mode": .string(mode), "id": .string(id), "query": .string(query),
                 "title": .string(title), "saved": saved, "rows": .list(rows), "communityChildren": children])
    }

    private static func folders(_ ids: Int?...) -> Value {
        .list(ids.map { id in id.map { .record(["id": .int($0), "title": .string("Folder \($0)")]) } ?? .record([:]) })
    }

    private func strip(_ runtime: LoomRustSession) -> [String] {
        (0..<4).compactMap { find(runtime, "tab.folders.\($0)")?.style }.map { $0.accessibilityLabel + ($0.accessibilityValue.text == "1" ? " *" : "") }
    }

    private final class StubState {
        var calls: [String] = []
        var accounts: Value = .record([
            "primary": .string("1"),
            "accounts": .list([
                .record(["id": .string("1"), "title": .string("Primary"), "avatar": .string("account:1")]),
            ]),
        ])
        var folders = ShareExtensionFlowTests.folders(nil, 2)
        var pushFolders: ((Value) -> Void)?
        var itemsProvider: (String, Int64, String) -> Value = { _, _, _ in .null }
        var requests: [String] = []
    }

    private func makeScreen(_ stub: StubState, itemsSource: ((String, Int64, String, LoomEmit) -> () -> Void)? = nil) throws -> LoomRustSession {
        let libraries = LoomLibraries([LoomTelegramLibraries.shareExtension, LoomTelegramLibraries.ui]).merged(with: .standard)
        #if LOOM_PORTABLE
        libraries.implement("text.ink") { args in
            guard let letter = args.first?.asString, !letter.isEmpty else { return .null }
            return .list([0, -8, 7, 8])
        }
        libraries.implement("text.lines") { _ in .list([.record(["baseline": 10])]) }
        #endif
        libraries.implementSource("shareExtension.accounts") { _, _, update in
            update(stub.accounts)
            return {}
        }
        libraries.implementSource("shareExtension.folders") { _, _, update in
            stub.pushFolders = update
            update(stub.folders)
            return {}
        }
        libraries.bindSource("shareExtension.items") { (mode: String, id: Int64, query: String, emit: LoomEmit) in
            stub.requests.append("\(mode) \(id) \(query)")
            if let itemsSource { return itemsSource(mode, id, query, emit) }
            emit(stub.itemsProvider(mode, id, query))
            return {}
        }
        libraries.bindAction("shareExtension.trackSearchSelection") { (peerId: Int64, _: LoomCall) in stub.calls.append("trackSearch \(peerId)") }
        func picked(_ peerIds: [Int64], _ threadIds: LoomRecord) -> String {
            let threads = threadIds.filter { !$0.value.text.isEmpty }.map { "\($0.key)=\($0.value.text)" }
            return "\(peerIds.map(String.init).joined(separator: ",")) \(threads.joined(separator: ","))"
        }
        libraries.bindAction("shareExtension.selectionChanged") { (peerIds: [Int64], threadIds: LoomRecord, _: LoomCall) in
            stub.calls.append("selectionChanged " + picked(peerIds, threadIds))
        }
        libraries.bindAction("shareExtension.send") { (peerIds: [Int64], threadIds: LoomRecord, comment: String, _: LoomCall) in
            stub.calls.append("send " + picked(peerIds, threadIds) + "|" + comment)
        }
        for name in ["cancel", "scrollTop", "ready", "insertNewline"] {
            libraries.bindAction("shareExtension." + name) { (_: LoomCall) in stub.calls.append(name) }
        }
        libraries.bindAction("shareExtension.switchAccount") { (id: String, _: LoomCall) in stub.calls.append("switchAccount \(id)") }
        libraries.bindAction("shareExtension.clearSearchField") { (animated: Bool, _: LoomCall) in stub.calls.append("clearSearchField \(animated)") }

        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let doc = try Document(data: compiled.encoded())
        let runtime = LoomRustSession(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        realizeLists(runtime)
        return runtime
    }

    func testInitialLoadFoldersSelectionAndSend() throws {
        let stub = StubState()
        let saved = row(id: "peer:1", peerId: "1", avatar: "peerLook:saved", title: "Me")
        stub.itemsProvider = { _, id, _ in
            if id == 2 {
                return self.items([self.row(id: "peer:30", peerId: "30", title: "Work Group")])
            }
            return self.items([
                self.row(id: "peer:10", peerId: "10", title: "Alice"),
                self.row(id: "peer:20", peerId: "20", title: "Bob"),
            ], saved: saved)
        }

        let runtime = try makeScreen(stub)
        XCTAssertEqual(runtime.value(of: "ready"), .bool(true))
        XCTAssertTrue(stub.calls.contains("ready"))
        XCTAssertEqual(layout(runtime), ["peer:1 Peer.SavedMessages -", "peer:10 Alice -", "peer:20 Bob"])
        XCTAssertEqual(strip(runtime), ["ChatList.Filter.AllChats *", "Folder 2"])
        XCTAssertNil(find(runtime, "accountButton"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "sendButton")).style.disabled, true)

        try tap(runtime, "sendButton")
        try tap(runtime, "comment")
        XCTAssertEqual(stub.calls, ["ready", "insertNewline"])

        try tap(runtime, "peer:10")
        XCTAssertEqual(selectedPeerIds(runtime), ["10"])
        XCTAssertTrue(stub.calls.contains("selectionChanged 10 "))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "sendButton")).style.disabled, false)

        try tap(runtime, "tab.folders.1")
        XCTAssertTrue(stub.calls.contains("scrollTop"))
        XCTAssertNotNil(find(runtime, "peer:30"))
        XCTAssertEqual(stub.requests.last, "chats 2 ")

        stub.pushFolders?(Self.folders(nil))
        XCTAssertEqual(strip(runtime), [])
        XCTAssertEqual(stub.requests, ["chats 0 ", "chats 2 ", "chats 0 "])

        try tap(runtime, "peer:1")
        XCTAssertEqual(selectedPeerIds(runtime), ["10", "1"])

        try tap(runtime, "sendButton")
        XCTAssertEqual(stub.calls.filter { $0.hasPrefix("send ") }, ["send 10,1 |"])

        stub.calls.removeAll()
        try tap(runtime, "comment")
        XCTAssertEqual(stub.calls, [])

        try tap(runtime, "peer:10")
        XCTAssertEqual(selectedPeerIds(runtime), ["1"])
    }

    func testFolderStripKeepsSelectionAndFallsBackToAllChats() throws {
        let stub = StubState()
        stub.folders = Self.folders()
        stub.itemsProvider = { _, _, _ in self.items([]) }
        let runtime = try makeScreen(stub)
        XCTAssertEqual(stub.calls, ["ready"])
        XCTAssertEqual(strip(runtime), [])

        let all = "ChatList.Filter.AllChats"
        stub.pushFolders?(Self.folders(2, nil, 3))
        XCTAssertEqual(strip(runtime), ["Folder 2", all + " *", "Folder 3"])
        try tap(runtime, "tab.folders.2")
        for (folders, expected) in [
            (Self.folders(3, 2, nil), ["Folder 3 *", "Folder 2", all]),
            (Self.folders(2, nil), ["Folder 2", all + " *"]),
            (Self.folders(3, nil), ["Folder 3", all + " *"]),
            (Self.folders(), []),
        ] {
            stub.pushFolders?(folders)
            XCTAssertEqual(strip(runtime), expected)
        }
        XCTAssertEqual(stub.requests, ["chats 0 ", "chats 3 ", "chats 0 "])
        XCTAssertEqual(stub.calls, ["ready", "scrollTop"])
    }

    func testSearchFocusSectionsEmptyStateTrackSelectionAndEscape() throws {
        let stub = StubState()
        let saved = row(id: "peer:1", peerId: "1", avatar: "peerLook:saved", title: "Me")
        let peers = [row(id: "peer:55", peerId: "55", title: "Friend"), saved, row(id: "peer:77", peerId: "77", title: "Found Peer")]
        stub.itemsProvider = { mode, _, query in
            self.items(["peer", "zzz"].contains(query) ? [] : peers, saved: query == "zzz" ? .null : saved, mode: mode, query: query)
        }

        let runtime = try makeScreen(stub)
        try tap(runtime, "tab.folders.1")

        let search = try XCTUnwrap(find(runtime, "search"))
        runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(true), .bool(true), .bool(true)])
        realizeLists(runtime)
        XCTAssertEqual(runtime.value(of: "searchFocused"), .bool(true))
        XCTAssertNil(find(runtime, "tab.folders.0"))
        XCTAssertEqual(layout(runtime), ["peer:1 Peer.SavedMessages -", "section:recent SEARCH.SEPARATOR.RECENT", "peer:55 Friend -", "peer:77 Found Peer"])

        runtime.writeBinding(search, .string("PEER.s"))
        XCTAssertEqual(layout(runtime), ["peer:1 Peer.SavedMessages -", "peer:55 Friend -", "peer:77 Found Peer"])

        runtime.writeBinding(search, .string("peer"))
        XCTAssertEqual(layout(runtime), ["peer:1 Peer.SavedMessages -"])

        runtime.writeBinding(search, .string("zzz"))
        realizeLists(runtime)
        XCTAssertNotNil(find(runtime, "empty"))
        XCTAssertEqual(stub.requests.last, "search 2 zzz")

        runtime.writeBinding(search, .string("found"))
        XCTAssertEqual(layout(runtime), ["peer:55 Friend -", "peer:1 Peer.SavedMessages -", "peer:77 Found Peer"])
        try tap(runtime, "peer:77")
        XCTAssertTrue(stub.calls.contains("trackSearch 77"))
        XCTAssertEqual(selectedPeerIds(runtime), ["77"])

        runtime.handle("escapePressed")
        realizeLists(runtime)
        XCTAssertEqual(stub.requests.last, "chats 2 ")
        XCTAssertTrue(stub.calls.contains("clearSearchField true"))
        XCTAssertFalse(stub.calls.contains("cancel"))

        runtime.handle("escapePressed")
        XCTAssertTrue(stub.calls.contains("cancel"))
    }

    func testCommunitySearchFiltersLateUpdatesAndCurrentRowsOnReturn() throws {
        let stub = StubState()
        let alpine = ("501", "Alpine Club"), forum = ("510", "Orchard Forum")
        func community(_ members: [(id: String, title: String)]) -> Value {
            let rows = members.map { row(id: "peer:\($0.id)", peerId: $0.id, title: $0.title, isForum: $0.id == forum.0) }
            return items(rows, mode: "community", id: "500", title: "Garden", children: .record(["500": .list(members.map { .string($0.id) })]))
        }
        var publish: ((Value) -> Void)?
        var resultOnReturn: Value?
        let runtime = try makeScreen(stub) { mode, id, _, emit in
            switch mode {
            case "community":
                emit(self.items([], loading: true))
                publish = emit.update
                if let resultOnReturn { emit(resultOnReturn) }
                return { publish = nil }
            case "forum":
                emit(self.items([], mode: mode, id: String(id)))
            default:
                emit(self.items([self.row(id: "peer:500", peerId: "500", title: "Garden", isCommunity: true)]))
            }
            return {}
        }
        func search(_ text: String) throws {
            let field = try XCTUnwrap(find(runtime, "search"))
            if runtime.value(of: "searchFocused") != .bool(true) {
                runtime.perform(action: try XCTUnwrap(field.style.onFocus), on: field, arguments: [.bool(true), .bool(true), .bool(true)])
                realizeLists(runtime)
                XCTAssertEqual(runtime.value(of: "searchFocused"), .bool(true))
            }
            runtime.writeBinding(field, .string(text))
        }
        func expectPeers(_ ids: [String], _ requests: [String], line: UInt = #line) {
            let peers = layout(runtime) { $0.style.id }.filter { $0.hasPrefix("peer:") }
            XCTAssertEqual(peers, ids.map { "peer:\($0)" }, line: line)
            XCTAssertEqual(stub.requests, requests, line: line)
        }
        func checkQueries(_ all: [String], matching: String, requests: [String]) throws {
            for (query, expected) in [("", all), ("iVeR", [matching]), ("missing", []), ("", all)] {
                try search(query)
                expectPeers(expected, requests)
                XCTAssertEqual(selectedPeerIds(runtime), ["501"], "query: \(query)")
            }
            let child = try XCTUnwrap(find(runtime, "peer:501"))
            XCTAssertEqual(child.children.first { !$0.style.checkmark.isEmpty }?.style.value, 1)
        }

        try tap(runtime, "peer:500")
        let first = ["chats 0 ", "community 500 "]
        XCTAssertNotNil(find(runtime, "loading"))
        try search("iVeR")
        expectPeers([], first)
        let update = try XCTUnwrap(publish)
        update(community([("502", "River Walk"), alpine, forum]))
        expectPeers(["502"], first)
        try search("")
        expectPeers(["502", "501", "510"], first)
        try tap(runtime, "peer:501")
        try search("iVeR")
        expectPeers(["502"], first)
        update(community([forum, ("503", "River Park"), alpine]))
        expectPeers(["503"], first)
        try checkQueries(["510", "503", "501"], matching: "503", requests: first)

        try tap(runtime, "peer:510")
        let visited = first + ["forum 510 "]
        XCTAssertEqual(stub.requests, visited)
        resultOnReturn = community([alpine, ("504", "River Path")])
        try tap(runtime, "dismiss")
        let returned = visited + ["community 500 "]
        expectPeers(["501", "504"], returned)
        try checkQueries(["501", "504"], matching: "504", requests: returned)
    }

    func testForumAndCommunityTwoLevelDrillDownAndCheckmarks() throws {
        let stub = StubState()
        var communityChildren: Value = .record([:])
        stub.itemsProvider = { mode, id, _ in
            if mode == "community" && id == 500 {
                communityChildren = .record(["500": .list([.string("501"), .string("502")])])
                return self.items([
                    self.row(id: "peer:501", peerId: "501", title: "Child Chat"),
                    self.row(id: "peer:502", peerId: "502", title: "Child Forum", isForum: true, isMonoforum: true),
                ], mode: mode, id: "500", title: "My Community", children: communityChildren)
            }
            if mode == "monoforum" && id == 502 {
                return self.items([
                    self.row(id: "topic:1", kind: "topic", peerId: "502", threadId: "1", avatar: "topic:general", title: "General"),
                    self.row(id: "topic:42", kind: "topic", peerId: "502", threadId: "42", topicMedia: "shareExt:topic:42", title: "Releases"),
                ], mode: mode, id: "502", title: "Child Forum", children: communityChildren)
            }
            if mode == "forum" && id == 300 {
                return self.items([self.row(id: "topic:9", kind: "topic", peerId: "300", threadId: "9", title: "e\u{301}clair")], children: communityChildren)
            }
            return self.items([
                self.row(id: "peer:300", peerId: "300", title: "Direct Forum", isForum: true),
                self.row(id: "peer:500", peerId: "500", title: "My Community", isCommunity: true),
            ], children: communityChildren)
        }

        let runtime = try makeScreen(stub)
        try tap(runtime, "peer:300")
        XCTAssertEqual(try topicContent(runtime, "topic:9"), ["É", "e\u{301}clair"])
        XCTAssertEqual(stub.requests.last, "forum 300 ")
        XCTAssertEqual(try XCTUnwrap(find(runtime, "dismiss")).style.accessibilityLabel, "VoiceOver.Common.Back")

        try tap(runtime, "topic:9")
        XCTAssertEqual(selectedPeerIds(runtime), ["300"])
        XCTAssertEqual(threadId(runtime, for: "300"), "9")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 0)
        XCTAssertEqual(try XCTUnwrap(find(runtime, "dismiss")).style.accessibilityLabel, "VoiceOver.Common.Close")

        try tap(runtime, "peer:300")
        XCTAssertEqual(selectedPeerIds(runtime), [])
        XCTAssertEqual(threadId(runtime, for: "300"), "")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 0)

        try tap(runtime, "peer:500")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 1)
        XCTAssertEqual(layout(runtime), ["section:community:500 My Community", "peer:501 Child Chat -", "peer:502 Child Forum"])
        XCTAssertEqual(stub.requests.last, "community 500 ")
        XCTAssertNotNil(find(runtime, "peer:502"))

        try tap(runtime, "peer:502")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 2)
        XCTAssertEqual(try topicContent(runtime, "topic:42"), ["shareExt:topic:42", "Releases"])
        XCTAssertEqual(try topicContent(runtime, "topic:1"), ["topic:general", "General"])
        XCTAssertEqual(stub.requests.last, "monoforum 502 ")

        try tap(runtime, "topic:42")
        XCTAssertEqual(selectedPeerIds(runtime), ["502"])
        XCTAssertEqual(threadId(runtime, for: "502"), "42")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 1)

        try tap(runtime, "dismiss")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 0)

        let communityRow = try XCTUnwrap(find(runtime, "peer:500"))
        let checkbox = communityRow.children.first { $0.kind == .image && !$0.style.checkmark.isEmpty }
        XCTAssertEqual(checkbox?.style.value, 1)

        for control in ["sendButton", "comment"] {
            runtime.set("submitting", .bool(false))
            runtime.writeBinding(try XCTUnwrap(find(runtime, "comment")), .string(" \(control)\n日本 "))
            stub.calls.removeAll()
            try tap(runtime, control)
            XCTAssertEqual(stub.calls, ["send 502 502=42| \(control)\n日本 "])
        }
    }

    func testMultiAccountSwitcherAndDismiss() throws {
        let stub = StubState()
        stub.accounts = .record([
            "primary": .string("1"),
            "accounts": .list([
                .record(["id": .string("1"), "title": .string("Personal"), "avatar": .string("account:1")]),
                .record(["id": .string("2"), "title": .string("Work"), "avatar": .string("account:2")]),
            ]),
        ])
        stub.itemsProvider = { _, _, _ in
            self.items([self.row(id: "peer:10", peerId: "10", title: "Alice")])
        }

        let runtime = try makeScreen(stub)
        XCTAssertNotNil(find(runtime, "accountButton"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "accountButton")).style.accessibilityLabel, "Personal")
        XCTAssertNil(find(runtime, "accountMenu"))

        try tap(runtime, "accountButton")
        XCTAssertNotNil(find(runtime, "accountMenu"))
        XCTAssertNotNil(find(runtime, "account:1"))
        XCTAssertNotNil(find(runtime, "account:2"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "account:1")).style.accessibilityValue, .string("VoiceOver.Common.Selected"))

        runtime.handle("escapePressed")
        realizeLists(runtime)
        XCTAssertNil(find(runtime, "accountMenu"))
        XCTAssertFalse(stub.calls.contains("cancel"))

        try tap(runtime, "accountButton")
        try tap(runtime, "account:2")
        XCTAssertNil(find(runtime, "accountMenu"))
        XCTAssertTrue(stub.calls.contains("switchAccount 2"))
        runtime.handle("switchAccount", [.string("9")])
        XCTAssertEqual(stub.calls.filter { $0.hasPrefix("switchAccount ") }.count, 1)

        try tap(runtime, "peer:10")
        runtime.writeBinding(try XCTUnwrap(find(runtime, "comment")), .string("draft"))
        stub.calls.removeAll()
        try tap(runtime, "dismiss")
        XCTAssertEqual(stub.calls, ["cancel"])
        XCTAssertEqual(try XCTUnwrap(find(makeScreen(stub), "comment")).style.text, "")
    }

    private let topicInitials = [
        ("empty", "", "A"), ("accent", "e\u{301}clair", "É"),
        ("family", "👨‍👩‍👧‍👦Family", "👨‍👩‍👧‍👦"), ("flag", "🇯🇵Japan", "🇯🇵"),
    ]

    private func badgeItems() -> (chats: Value, forum: Value) {
        func topic(_ id: String, _ title: String, color: Int = 0xFB6F5F, avatar: String = "", media: String = "") -> Value {
            row(id: id, kind: "topic", peerId: "300", avatar: avatar, topicMedia: media, topicTitle: title, title: "Forum", iconColor: color)
        }
        let pairs = topicInitials.flatMap { id, title, initial in [topic(id, title), topic(id + ".initial", initial)] }
        let saved = row(id: "peer:1", peerId: "1", avatar: "peerLook:saved")
        let forum = items(pairs + [
            topic("blank", " "), topic("blue", "A", color: 0x6FB9F0),
            topic("general", "🇯🇵Japan", avatar: "topic:general"), topic("custom", "👨‍👩‍👧‍👦Family", media: "shareExt:topic:42"),
            row(id: "topic:2", kind: "topic", peerId: "300", threadId: "2", title: "News"),
            row(id: "topic:3", kind: "topic", peerId: "300", threadId: "3", iconColor: 123456),
            row(id: "topic:4", kind: "topic", peerId: "300", threadId: "4", iconColor: nil),
        ], mode: "forum", id: "300", title: "Forum")
        return (items([row(id: "peer:300", peerId: "300", title: "Forum", isForum: true)], saved: saved), forum)
    }

    func testTopicBadges() throws {
        let (chats, forum) = badgeItems()
        let stub = StubState()
        stub.itemsProvider = { mode, _, _ in mode == "forum" ? forum : chats }
        let runtime = try makeScreen(stub)
        func assertAvatar(_ id: String, _ kind: NodeKind, _ name: String) throws {
            let slot = try XCTUnwrap(find(runtime, id)?.layoutChildren.first, id)
            XCTAssertEqual(slot.kind, kind, id)
            XCTAssertEqual(slot.style.image, name, id)
            XCTAssertEqual(try badgeColors(runtime, id), [], id)
        }
        XCTAssertEqual(find(runtime, "peer:1")?.layoutChildren.first?.layoutChildren.first?.style.image, "theme:Icon_SearchSaved:white")
        XCTAssertEqual(try badgeColors(runtime, "peer:1"), [["peerAvatarBlueTop", "peerAvatarBlueBottom"]])
        try tap(runtime, "peer:300")
        XCTAssertEqual(try topicContent(runtime, "topic:2"), ["N", "News"])
        XCTAssertEqual(try badgeColors(runtime, "topic:2"), [["#fb6f5f", "#d72615"], ["#dc1908", "#b61506"]])
        XCTAssertEqual(try topicContent(runtime, "topic:3"), ["A", ""])
        XCTAssertEqual(try badgeColors(runtime, "topic:3"), [["#6fb9f0", "#0261e4"], ["#026cb5", "#064bb7"]])
        XCTAssertEqual(try topicContent(runtime, "topic:4"), [""])
        XCTAssertEqual(try badgeColors(runtime, "topic:4"), [])
        for (id, title, initial) in topicInitials {
            XCTAssertEqual(try topicContent(runtime, id), [initial, title], id)
        }
        try assertAvatar("general", .image, "topic:general")
        try assertAvatar("custom", .media, "shareExt:topic:42")
    }

    #if !LOOM_PORTABLE
    func testRenderedTopicBadges() throws {
        final class Avatars: LoomImageSource {
            var requests: [String: CGSize] = [:]
            func handles(_ name: String) -> Bool { name == "topic:general" || name == "theme:Icon_SearchSaved:white" }
            func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
                requests[name] = size
                return nil
            }
        }
        let (chats, forum) = badgeItems()
        let document = try makeScreen(StubState()).document
        for theme in [LoomTheme.light, .dark] {
            for scale: CGFloat in [1, 2] {
                let label = "\(theme.isDark ? "dark" : "light") \(scale)×"
                let avatars = Avatars()
                var media: [String: CGSize] = [:]
                let view = LoomPlatformView.openPage(document: document, context: .init(theme: theme, localize: { $0 }), initialState: ["items": chats],
                                    frame: CGRect(x: 0, y: 0, width: 380, height: 780), images: avatars,
                                    media: { element, _ in media[element.style.image] = element.frame.size; return nil },
                                    trust: .app, startsSources: false, rendersInitially: false)
                view.setDeveloperRasterScale(scale)
                view.updateNow()
                XCTAssertEqual(avatars.requests["theme:Icon_SearchSaved:white"], CGSize(width: 15, height: 15), label)
                view.runtime.set("items", forum)
                view.updateNow()
                XCTAssertEqual(avatars.requests["topic:general"], CGSize(width: 24, height: 24), label)
                XCTAssertEqual(media, ["shareExt:topic:42": CGSize(width: 24, height: 24)], label)

                func pixels(_ id: String) throws -> Data {
                    var slot: CGRect?
                    if view.rustDeferredLayout, let page = view.rustPage, page.isLive {
                        var row: Int?
                        page.inspect(false) { element, depth, _ in
                            if row == nil { if element.style.id == id { row = depth }; return true }
                            guard let row, depth == row + 1 else { return false }
                            if element.kind.isTransparent { return true }
                            slot = element.frame
                            return false
                        }
                    } else { slot = view.element(withId: id)?.layoutChildren.first.map(view.rect(of:)) }
                    let image = try XCTUnwrap(view.renderedImage(of: XCTUnwrap(slot, id), scale: scale))
                    XCTAssertEqual(image.pixelSize, CGSize(width: 24 * scale, height: 24 * scale), label)
                    var data = Data()
                    _ = LoomImageTransform.mappingPixels(image) { bytes, width, height, stride in
                        for y in 0..<height { data.append(contentsOf: bytes[(y * stride)..<(y * stride + width * 4)]) }
                    }
                    return data
                }
                let blank = try pixels("blank")
                for (id, _, _) in topicInitials {
                    let badge = try pixels(id)
                    XCTAssertEqual(badge, try pixels(id + ".initial"), "\(id) \(label)")
                    XCTAssertNotEqual(badge, blank, "\(id) \(label)")
                }
                XCTAssertNotEqual(try pixels("family"), try pixels("flag"), label)
                XCTAssertEqual(try pixels("topic:3"), try pixels("blue"), label)
                XCTAssertNotEqual(try pixels("blue"), try pixels("empty"), label)
            }
        }
    }
    #endif
}
