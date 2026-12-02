import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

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
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("TelegramShare/Loom/share.extension.loom"), encoding: .utf8)
    }

    private func realizeLists(_ runtime: LoomRuntime) {
        _ = runtime.flush()
        func visit(_ e: Element) {
            if e.lazyRows != nil {
                for i in 0..<e.rowCount where e.lazyRows?[i] == nil {
                    _ = runtime.realize(e, row: i)
                }
            }
            for child in e.children { visit(child) }
            if let rows = e.lazyRows {
                for case let row? in rows { visit(row) }
            }
        }
        visit(runtime.root)
        _ = runtime.flush()
    }

    private func elements(_ runtime: LoomRuntime, _ match: (Element) -> Bool) -> [Element] {
        realizeLists(runtime)
        var out: [Element] = []
        func visit(_ e: Element) {
            if match(e) { out.append(e) }
            for child in e.children { visit(child) }
            if let rows = e.lazyRows {
                for case let row? in rows { visit(row) }
            }
        }
        visit(runtime.root)
        return out
    }

    private func find(_ runtime: LoomRuntime, _ id: String) -> Element? {
        elements(runtime, { $0.style.id == id }).first
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        realizeLists(runtime)
    }

    private func selectedPeerIds(_ runtime: LoomRuntime) -> [String] {
        (runtime.value(of: "selectedPeerIds")?.asList ?? []).map(\.text)
    }

    private func threadId(_ runtime: LoomRuntime, for peerId: String) -> String {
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
        title: String = "",
        isCommunity: Bool = false,
        isForum: Bool = false,
        isMonoforum: Bool = false,
        separator: Bool = true
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string(kind),
            "peerId": .string(peerId),
            "threadId": .string(threadId),
            "avatar": .string(avatar.isEmpty && !peerId.isEmpty ? "peer:\(peerId)" : avatar),
            "topicMedia": .string(topicMedia),
            "title": .string(title),
            "isCommunity": .bool(isCommunity),
            "isForum": .bool(isForum),
            "isMonoforum": .bool(isMonoforum),
            "separator": .bool(separator),
        ])
    }

    private final class StubState {
        var calls: [String] = []
        var accounts: Value = .record([
            "primary": .string("1"),
            "avatar": .string("account:1"),
            "title": .string("Primary"),
            "accounts": .list([
                .record(["id": .string("1"), "title": .string("Primary"), "avatar": .string("account:1"), "selected": .bool(true)]),
            ]),
        ])
        var folders: Value = .record([
            "ready": .bool(true),
            "folders": .list([
                .record(["id": .int(-1), "title": .string("All Chats")]),
                .record(["id": .int(2), "title": .string("Work")]),
            ]),
            "defaultId": .int(-1),
        ])
        var pushFolders: ((Value) -> Void)?
        var itemsProvider: ((String, Bool, Int, String, String, Bool) -> Value)?
        var itemsQueries: [String] = []
    }

    private func makeScreen(_ stub: StubState) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("shareExtension.accounts") { _, _, update in
            update(stub.accounts)
            return {}
        }
        libraries.implementSource("shareExtension.folders") { _, _, update in
            stub.pushFolders = update
            update(stub.folders)
            return {}
        }
        libraries.implementSource("shareExtension.items") { args, _, update in
            let query = args[0].text
            let focused = args[1].isTruthy
            let folderId = args[2].asInt ?? 0
            let destKind = args[3].text
            let destPeerId = args[4].text
            let destMono = args[5].isTruthy
            stub.itemsQueries.append("\(query)|\(focused)|\(folderId)|\(destKind)|\(destPeerId)|\(destMono)")
            if let value = stub.itemsProvider?(query, focused, folderId, destKind, destPeerId, destMono) {
                update(value)
            } else {
                update(.record(["ready": .bool(true), "loading": .bool(false), "rows": .list([]), "communityChildren": .record([:])]))
            }
            return {}
        }
        libraries.implementAction("shareExtension.trackSearchSelection") { args, _ in
            stub.calls.append("trackSearch \(args[0].text)")
        }
        libraries.implementAction("shareExtension.selectionChanged") { args, _ in
            let ids = (args[0].asList ?? []).map(\.text).joined(separator: ",")
            stub.calls.append("selectionChanged \(ids)")
        }
        libraries.implementAction("shareExtension.send") { args, _ in
            let ids = (args[0].asList ?? []).map(\.text).joined(separator: ",")
            var threads: [String] = []
            if case let .record(fields) = args[1] {
                for key in fields.keys.sorted() {
                    let value = fields[key]?.text ?? ""
                    if !value.isEmpty { threads.append("\(key)=\(value)") }
                }
            }
            stub.calls.append("send \(ids) \(threads.joined(separator: ","))")
        }
        libraries.implementAction("shareExtension.cancel") { _, _ in
            stub.calls.append("cancel")
        }
        libraries.implementAction("shareExtension.switchAccount") { args, _ in
            stub.calls.append("switchAccount \(args[0].text)")
        }
        libraries.implementAction("shareExtension.scrollTop") { _, _ in
            stub.calls.append("scrollTop")
        }
        libraries.implementAction("shareExtension.clearSearchField") { args, _ in
            stub.calls.append("clearSearchField \(args[0].isTruthy)")
        }
        libraries.implementAction("shareExtension.ready") { _, _ in
            stub.calls.append("ready")
        }

        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let doc = try Document(data: compiled.encoded())
        let runtime = LoomRuntime(document: doc, libraries: libraries, trust: .app)
        runtime.activateSources()
        realizeLists(runtime)
        return runtime
    }

    func testInitialLoadFoldersSelectionAndSend() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, folderId, _, _, _ in
            if folderId == 2 {
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "peer:30", peerId: "30", title: "Work Group"),
                    ]),
                    "communityChildren": .record([:]),
                ])
            }
            return .record([
                "ready": .bool(true),
                "loading": .bool(false),
                "rows": .list([
                    self.row(id: "peer:1", peerId: "1", avatar: "peerLook:saved", title: "Saved Messages"),
                    self.row(id: "peer:10", peerId: "10", title: "Alice"),
                    self.row(id: "peer:20", peerId: "20", title: "Bob"),
                ]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub)
        XCTAssertEqual(runtime.value(of: "ready"), .bool(true))
        XCTAssertTrue(stub.calls.contains("ready"))
        XCTAssertEqual(runtime.value(of: "folderId"), .int(-1))
        XCTAssertNotNil(find(runtime, "tab.folders.0"))
        XCTAssertNotNil(find(runtime, "tab.folders.1"))
        XCTAssertNil(find(runtime, "accountButton"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "sendButton")).style.disabled, true)

        try tap(runtime, "sendButton")
        XCTAssertFalse(stub.calls.contains { $0.hasPrefix("send ") })
        runtime.handle("returnPressed")
        XCTAssertFalse(stub.calls.contains { $0.hasPrefix("send ") })

        try tap(runtime, "peer:10")
        XCTAssertEqual(selectedPeerIds(runtime), ["10"])
        XCTAssertTrue(stub.calls.contains("selectionChanged 10"))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "sendButton")).style.disabled, false)

        try tap(runtime, "tab.folders.1")
        XCTAssertEqual(runtime.value(of: "folderId"), .int(2))
        XCTAssertTrue(stub.calls.contains("scrollTop"))
        XCTAssertNotNil(find(runtime, "peer:30"))

        stub.pushFolders?(.record([
            "ready": .bool(true),
            "folders": .list([
                .record(["id": .int(-1), "title": .string("All Chats")]),
            ]),
            "defaultId": .int(-1),
        ]))
        realizeLists(runtime)
        XCTAssertEqual(runtime.value(of: "folderId"), .int(-1))
        XCTAssertNil(find(runtime, "tab.folders.0"))

        try tap(runtime, "peer:1")
        XCTAssertEqual(selectedPeerIds(runtime), ["10", "1"])

        try tap(runtime, "sendButton")
        XCTAssertTrue(stub.calls.contains("send 10,1 "))

        stub.calls.removeAll()
        runtime.handle("returnPressed")
        XCTAssertTrue(stub.calls.contains("send 10,1 "))

        try tap(runtime, "peer:10")
        XCTAssertEqual(selectedPeerIds(runtime), ["1"])
    }

    func testSearchFocusSectionsEmptyStateTrackSelectionAndEscape() throws {
        let stub = StubState()
        stub.itemsProvider = { query, focused, _, _, _, _ in
            if focused && query == "zzz" {
                return .record(["ready": .bool(true), "loading": .bool(false), "rows": .list([]), "communityChildren": .record([:])])
            }
            if focused && query.isEmpty {
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "peer:1", peerId: "1", avatar: "peerLook:saved", title: "Saved Messages"),
                        self.row(id: "section:recent", kind: "section", title: "RECENT", separator: false),
                        self.row(id: "peer:55", peerId: "55", title: "Recent Friend"),
                    ]),
                    "communityChildren": .record([:]),
                ])
            }
            if focused {
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "peer:77", peerId: "77", title: "Found Peer"),
                    ]),
                    "communityChildren": .record([:]),
                ])
            }
            return .record([
                "ready": .bool(true),
                "loading": .bool(false),
                "rows": .list([
                    self.row(id: "peer:10", peerId: "10", title: "Alice"),
                ]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub)
        XCTAssertNotNil(find(runtime, "tab.folders.0"))

        let search = try XCTUnwrap(find(runtime, "search"))
        runtime.perform(action: try XCTUnwrap(search.style.onFocus), on: search, arguments: [.bool(true), .bool(true), .bool(true)])
        realizeLists(runtime)
        XCTAssertEqual(runtime.value(of: "searchFocused"), .bool(true))
        XCTAssertNil(find(runtime, "tab.folders.0"))
        XCTAssertNotNil(find(runtime, "section:recent"))
        XCTAssertNotNil(find(runtime, "peer:55"))

        runtime.writeBinding(search, .string("zzz"))
        realizeLists(runtime)
        XCTAssertNotNil(find(runtime, "empty"))

        runtime.writeBinding(search, .string("found"))
        realizeLists(runtime)
        try tap(runtime, "peer:77")
        XCTAssertTrue(stub.calls.contains("trackSearch 77"))
        XCTAssertEqual(selectedPeerIds(runtime), ["77"])

        runtime.handle("escapePressed")
        realizeLists(runtime)
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(runtime.value(of: "searchFocused"), .bool(false))
        XCTAssertTrue(stub.calls.contains("clearSearchField true"))
        XCTAssertFalse(stub.calls.contains("cancel"))

        runtime.handle("escapePressed")
        XCTAssertTrue(stub.calls.contains("cancel"))
    }

    func testForumAndCommunityTwoLevelDrillDownAndCheckmarks() throws {
        let stub = StubState()
        var communityChildren: Value = .record([:])
        stub.itemsProvider = { query, _, _, destKind, destPeerId, destMono in
            if destKind == "community" && destPeerId == "500" {
                communityChildren = .record(["500": .list([.string("501"), .string("502")])])
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "section:community:500", kind: "section", title: "My Community", separator: false),
                        self.row(id: "peer:501", peerId: "501", title: "Child Chat"),
                        self.row(id: "peer:502", peerId: "502", title: "Child Forum", isForum: true, isMonoforum: true),
                    ]),
                    "communityChildren": communityChildren,
                ])
            }
            if destKind == "forum" && destPeerId == "502" {
                XCTAssertTrue(destMono)
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "section:forum:502", kind: "section", title: "Child Forum", separator: false),
                        self.row(id: "topic:1", kind: "topic", peerId: "502", threadId: "1", avatar: "topic:general", title: "General"),
                        self.row(id: "topic:42", kind: "topic", peerId: "502", threadId: "42", topicMedia: "shareExt:topic:502_42", title: "Releases"),
                    ]),
                    "communityChildren": communityChildren,
                ])
            }
            if destKind == "forum" && destPeerId == "300" {
                return .record([
                    "ready": .bool(true),
                    "loading": .bool(false),
                    "rows": .list([
                        self.row(id: "topic:9", kind: "topic", peerId: "300", threadId: "9", avatar: "topic:letter:300_9", title: "News"),
                    ]),
                    "communityChildren": communityChildren,
                ])
            }
            return .record([
                "ready": .bool(true),
                "loading": .bool(false),
                "rows": .list([
                    self.row(id: "peer:300", peerId: "300", title: "Direct Forum", isForum: true),
                    self.row(id: "peer:500", peerId: "500", title: "My Community", isCommunity: true),
                ]),
                "communityChildren": communityChildren,
            ])
        }

        let runtime = try makeScreen(stub)
        try tap(runtime, "peer:300")
        XCTAssertNotNil(find(runtime, "topic:9"))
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
        XCTAssertNotNil(find(runtime, "section:community:500"))
        XCTAssertNotNil(find(runtime, "peer:502"))

        try tap(runtime, "peer:502")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 2)
        XCTAssertNotNil(find(runtime, "topic:42"))

        try tap(runtime, "topic:42")
        XCTAssertEqual(selectedPeerIds(runtime), ["502"])
        XCTAssertEqual(threadId(runtime, for: "502"), "42")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 1)

        try tap(runtime, "dismiss")
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 0)

        let communityRow = try XCTUnwrap(find(runtime, "peer:500"))
        let checkbox = communityRow.children.first { $0.kind == .image && !$0.style.checkmark.isEmpty }
        XCTAssertEqual(checkbox?.style.value, 1)

        try tap(runtime, "sendButton")
        XCTAssertTrue(stub.calls.contains("send 502 502=42"))
    }

    func testMultiAccountSwitcherAndDismiss() throws {
        let stub = StubState()
        stub.accounts = .record([
            "primary": .string("1"),
            "avatar": .string("account:1"),
            "title": .string("Personal"),
            "accounts": .list([
                .record(["id": .string("1"), "title": .string("Personal"), "avatar": .string("account:1"), "selected": .bool(true)]),
                .record(["id": .string("2"), "title": .string("Work"), "avatar": .string("account:2"), "selected": .bool(false)]),
            ]),
        ])
        stub.itemsProvider = { _, _, _, _, _, _ in
            .record([
                "ready": .bool(true),
                "loading": .bool(false),
                "rows": .list([self.row(id: "peer:10", peerId: "10", title: "Alice")]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub)
        XCTAssertNotNil(find(runtime, "accountButton"))
        XCTAssertNil(find(runtime, "accountMenu"))

        try tap(runtime, "accountButton")
        XCTAssertNotNil(find(runtime, "accountMenu"))
        XCTAssertNotNil(find(runtime, "account:1"))
        XCTAssertNotNil(find(runtime, "account:2"))

        runtime.handle("escapePressed")
        realizeLists(runtime)
        XCTAssertNil(find(runtime, "accountMenu"))
        XCTAssertFalse(stub.calls.contains("cancel"))

        try tap(runtime, "accountButton")
        try tap(runtime, "account:2")
        XCTAssertNil(find(runtime, "accountMenu"))
        XCTAssertTrue(stub.calls.contains("switchAccount 2"))

        try tap(runtime, "dismiss")
        XCTAssertTrue(stub.calls.contains("cancel"))
    }
}
