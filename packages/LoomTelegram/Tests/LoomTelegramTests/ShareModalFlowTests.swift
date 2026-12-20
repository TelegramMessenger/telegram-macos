import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

final class ShareModalFlowTests: XCTestCase {
    static let legacyBehaviour = [
        "close button closes the picker; inside a community or forum it goes back one level instead, as does Escape",
        "the share button (when the object has a link) opens a menu whose Copy Link copies it and shows a toast",
        "multiple selection: rows toggle peers as tokens in the tokenized search field; the limit calls limitReached; category rows don't count toward it",
        "a token's clear glyph or Backspace removes it; typing in the tokenized field searches, picking a found peer clears the query",
        "premium-required peers show the premium notice instead of being selected",
        "communities and forums open their child chats or topics; picking a topic selects the forum with that thread; back navigation is recorded",
        "single selection: a row, Return on the first found row or Return in forward mode sends to one recipient (done closes, incomplete closes unsuccessfully)",
        "the row menu's Select switches to multiple selection with that peer",
        "the comment field with emoji picker, @mention suggestions for selected groups, Send, Send Without Sound and Schedule",
        "a blocked send marks the failed tokens red with a tooltip, or shakes the comment with a tooltip under it; any edit cancels a pending send",
        "folder tabs, the AI Agents folder sending to an AI target, and the primary interaction button when there is no caption view",
    ]

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("ShareUI/Sources/ShareUI/Loom/share.modal.loom"), encoding: .utf8)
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

    private func recordText(_ value: Value, _ key: String) -> String? {
        if case let .record(fields) = value { return fields[key]?.text }
        return nil
    }

    private func tokenIds(_ runtime: LoomRuntime) -> [String] {
        (runtime.value(of: "tokens")?.asList ?? []).compactMap { recordText($0, "id") }
    }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onTap, id), on: el)
        realizeLists(runtime)
    }

    private func menu(_ runtime: LoomRuntime, _ id: String) throws {
        let el = try XCTUnwrap(find(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(el.style.onMenu, id), on: el)
        realizeLists(runtime)
    }

    private func row(
        id: String,
        kind: String = "peer",
        peerId: String = "",
        threadId: String = "",
        aiId: Int = 0,
        title: String = "",
        tokenTitle: String = "",
        status: String = "",
        selectable: Bool = true,
        separator: Bool = true,
        isCommunity: Bool = false,
        isForum: Bool = false,
        isMonoforum: Bool = false,
        premiumRequired: Bool = false,
        countsTowardLimit: Bool = true
    ) -> Value {
        .record([
            "id": .string(id),
            "kind": .string(kind),
            "peerId": .string(peerId),
            "threadId": .string(threadId),
            "aiId": .int(aiId),
            "avatar": .string(peerId.isEmpty ? "" : "peer:\(peerId)"),
            "topicMedia": .string(""),
            "title": .string(title),
            "tokenTitle": .string(tokenTitle.isEmpty ? title : tokenTitle),
            "status": .string(status),
            "statusColor": .string("secondary"),
            "badge": .string(""),
            "mark": .string(""),
            "markWidth": .int(16),
            "leftMark": .string(""),
            "isSelf": .bool(false),
            "isVerified": .bool(false),
            "section": .string(""),
            "photoBadge": .string(""),
            "paidBadge": .string(""),
            "paidWidth": .int(0),
            "monoforum": .bool(isMonoforum),
            "selectable": .bool(selectable),
            "separator": .bool(separator),
            "isCommunity": .bool(isCommunity),
            "isForum": .bool(isForum),
            "isMonoforum": .bool(isMonoforum),
            "premiumRequired": .bool(premiumRequired),
            "countsTowardLimit": .bool(countsTowardLimit),
        ])
    }

    private final class StubState {
        var calls: [String] = []
        var folders: Value = .record([
            "ready": .bool(true),
            "folders": .list([
                .record(["id": .int(0)]),
                .record(["id": .int(1), "title": .string("Work")]),
                .record(["id": .int(1_000_000_002), "title": .string("AI Agents")]),
            ]),
            "defaultId": .int(0),
        ])
        var defaults: Value = .record(["ready": .bool(true), "selected": .list([])])
        var itemsProvider: ((String, Bool, Int, String, String, Bool, Bool) -> Value)?
        var lastItemsArgs: [String] = []
    }

    private func makeScreen(
        _ stub: StubState,
        initialState: [String: Value] = [:]
    ) throws -> LoomRuntime {
        let libraries = LoomTelegramLibraries.registry()
        libraries.implementSource("share.folders") { _, _, update in
            update(stub.folders)
            return {}
        }
        libraries.implementSource("share.defaults") { _, _, update in
            update(stub.defaults)
            return {}
        }
        libraries.implementSource("share.items") { args, _, update in
            let query = args[0].text
            let focused = args[1].isTruthy
            let folderId = args[2].asInt ?? 0
            let destKind = args[3].text
            let destPeerId = args[4].text
            let destMono = args[5].isTruthy
            let multiple = args[6].isTruthy
            stub.lastItemsArgs.append("\(query)|\(focused)|\(folderId)|\(destKind)|\(destPeerId)|\(destMono)|\(multiple)")
            if let value = stub.itemsProvider?(query, focused, folderId, destKind, destPeerId, destMono, multiple) {
                update(value)
            } else {
                update(.record(["ready": .bool(true), "rows": .list([]), "communityChildren": .record([:])]))
            }
            return {}
        }
        libraries.implementAction("share.copyLink") { _, _ in stub.calls.append("copyLink") }
        libraries.implementAction("share.premiumRequired") { args, _ in stub.calls.append("premiumRequired \(args[0].text)") }
        libraries.implementAction("share.limitReached") { _, _ in stub.calls.append("limitReached") }
        libraries.implementAction("share.sendToAI") { args, _ in
            stub.calls.append("sendToAI \(args[1].text) \(args[2].text)")
        }
        libraries.implementAction("share.selectRecipient") { args, _ in
            stub.calls.append("selectRecipient \(args[1].text) \(args[2].text) \(args[3].text) \(args[5].text)")
        }
        libraries.implementAction("share.submit") { args, _ in
            let ids = (args[1].asList ?? []).map(\.text).joined(separator: ",")
            stub.calls.append("submit \(ids) \(args[3].text) \(args[5].text) \(args[6].text) \(args[7].text)")
        }
        libraries.implementAction("share.pickScheduleDate") { args, _ in
            stub.calls.append("pickScheduleDate \(args[0].text)")
        }
        libraries.implementAction("share.showEmoji") { args, _ in
            stub.calls.append("showEmoji \(args[0].text) \(args[1].text)")
        }
        libraries.implementAction("share.tooltip") { args, _ in
            let token = args.dropFirst(2).first?.asString.map { " \($0)" } ?? ""
            stub.calls.append("tooltip \(args[0].text) \(args[1].text)\(token)")
        }
        libraries.implementAction("share.updateMentions") { args, _ in
            stub.calls.append("updateMentions \(args[1].text) \((args[3].asList ?? []).map(\.text).joined(separator: ","))")
        }
        libraries.implementAction("share.navigated") { args, _ in
            stub.calls.append("navigated \(args[0].text)")
        }
        libraries.implementAction("share.resetPending") { _, _ in
            stub.calls.append("resetPending")
        }
        libraries.implementAction("ui.done") { args, _ in
            stub.calls.append("done \(args.first?.text ?? "")")
        }
        libraries.implementAction("ui.toast") { args, _ in
            stub.calls.append("toast \(args[0].text)")
        }
        libraries.implementAction("ui.menu") { args, _ in
            stub.calls.append("menu \(args[0].text)")
        }
        libraries.implementAction("ui.shake") { args, _ in
            stub.calls.append("shake \(args[0].text)")
        }
        libraries.implementAction("ui.focus") { args, _ in
            stub.calls.append("focus \(args[0].text)")
        }

        let compiled = try LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app)
        let doc = try Document(data: compiled.encoded())
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["header"], .bool(false))
        XCTAssertEqual(doc.meta["width"], .int(360))
        XCTAssertEqual(doc.meta["buttonEnabled"], .string("canConfirm"))
        XCTAssertEqual(doc.meta["returnKey"], .string("returnPressed"))
        XCTAssertEqual(doc.meta["autoFocus"], .bool(false))
        let environment = DefaultEnvironment(strings: ["Channel.SlowMode.ToolTip": "Wait %@:%@"])
        let runtime = LoomRuntime(document: doc, environment: environment, libraries: libraries, trust: .app)
        for (k, v) in initialState {
            runtime.set(k, v)
        }
        runtime.activateSources()
        realizeLists(runtime)
        return runtime
    }

    func testMultiSelectTokensCopyLinkEmojiAndSubmit() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, _, _, _, _, _ in
            .record([
                "ready": .bool(true),
                "rows": .list([
                    self.row(id: "peer:10", peerId: "10", title: "Alice"),
                    self.row(id: "peer:20", peerId: "20", title: "Bob"),
                    self.row(id: "peer:30", peerId: "30", title: "Locked", premiumRequired: true),
                ]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub, initialState: ["hasLink": .bool(true), "limit": .int(2)])
        XCTAssertEqual(runtime.value(of: "ready"), .bool(true))
        XCTAssertEqual(runtime.value(of: "canConfirm"), .bool(false))
        XCTAssertNotNil(find(runtime, "shareButton"))
        XCTAssertNotNil(find(runtime, "commentBar"))

        try tap(runtime, "peer:10")
        XCTAssertEqual(runtime.value(of: "canConfirm"), .bool(true))
        XCTAssertTrue(tokenIds(runtime).contains("10"))

        try tap(runtime, "peer:30")
        XCTAssertTrue(stub.calls.contains("premiumRequired 30"))
        XCTAssertFalse(tokenIds(runtime).contains("30"))

        try tap(runtime, "peer:20")
        XCTAssertTrue(tokenIds(runtime).contains("20"))

        let field = try XCTUnwrap(find(runtime, "tokenField"))
        XCTAssertEqual(field.kind, .tokenField)
        XCTAssertEqual(field.style.steps.asList?.compactMap { recordText($0, "id") }, ["10", "20"])
        XCTAssertEqual(field.style.steps.asList?.compactMap { recordText($0, "title") }, ["Alice", "Bob"])

        stub.calls.removeAll()
        runtime.perform(action: try XCTUnwrap(field.style.onRemove), on: field, arguments: [.int(20)])
        realizeLists(runtime)
        XCTAssertEqual(tokenIds(runtime), ["10"])
        XCTAssertTrue(stub.calls.contains("resetPending"))
        XCTAssertTrue(stub.calls.contains("updateMentions  10"))

        runtime.perform(action: try XCTUnwrap(field.style.onChange), on: field, arguments: [.string("  al ")])
        XCTAssertEqual(runtime.value(of: "query"), .string("al"))
        runtime.handle("clearSearch")
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertEqual(runtime.value(of: "tokenText"), .string(""))

        try tap(runtime, "shareButton")
        XCTAssertTrue(stub.calls.contains("menu shareMenu"))
        runtime.handle("shareMenu", [.string("copy")])
        XCTAssertTrue(stub.calls.contains("copyLink"))
        XCTAssertTrue(stub.calls.contains("toast Share.Link.Copied"))

        try tap(runtime, "emojiButton")
        XCTAssertTrue(stub.calls.contains("showEmoji emojiPicked emojiButton"))
        runtime.handle("emojiPicked", [.string("Hi"), .string("")])
        runtime.handle("emojiPicked", [.string("😀"), .string("777")])
        XCTAssertEqual(runtime.value(of: "comment"), .string("Hi😀"))
        let entityList = runtime.value(of: "commentEntities") ?? .list([])
        let entities = entityList.asList ?? []
        XCTAssertEqual(entities.count, 1)
        if case let .record(entityFields) = entities[0] {
            XCTAssertEqual(entityFields["fileId"], .string("777"))
        } else {
            XCTFail("expected entity record")
        }
        XCTAssertTrue(stub.calls.contains("focus comment"))

        try tap(runtime, "sendButton")
        XCTAssertTrue(stub.calls.contains("submit 10 Hi😀 normal 0 sendButton"))

        runtime.handle("submitDone", [.record([
            "status": .string("blocked"),
            "failedIds": .list([.string("10")]),
            "target": .string("token"),
            "targetId": .string("10"),
            "waitSeconds": .int(65),
        ])])
        XCTAssertEqual(runtime.value(of: "failedTokenIds"), .list([.string("10")]))
        XCTAssertEqual(runtime.value(of: "submitting"), .bool(false))
        XCTAssertEqual(try XCTUnwrap(find(runtime, "tokenField")).style.markers, .list([.string("10")]))
        XCTAssertTrue(stub.calls.contains("tooltip tokenField Wait 01:05 10"))

        try tap(runtime, "sendButton")
        XCTAssertEqual(runtime.value(of: "submitting"), .bool(true))
        runtime.handle("commentChanged", [.string("Hi😀!"), .list([])])
        XCTAssertEqual(runtime.value(of: "submitting"), .bool(false))
        runtime.handle("commentChanged", [.string("Hi😀"), entityList])

        try menu(runtime, "sendButton")
        XCTAssertTrue(stub.calls.contains("menu sendMenu"))
        runtime.handle("sendMenu", [.string("schedule")])
        XCTAssertTrue(stub.calls.contains("pickScheduleDate schedulePicked"))
        runtime.handle("schedulePicked", [.int(1_700_000_500)])
        XCTAssertTrue(stub.calls.contains("submit 10 Hi😀 schedule 1700000500 sendMenu"))

        runtime.handle("submitDone", [.record(["status": .string("done")])])
        XCTAssertTrue(stub.calls.contains("done true"))
    }

    func testSilentSendCommentBlockIncompleteAndMentions() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, _, _, _, _, _ in
            .record([
                "ready": .bool(true),
                "rows": .list([self.row(id: "peer:10", peerId: "10", title: "Group")]),
                "communityChildren": .record([:]),
            ])
        }
        let runtime = try makeScreen(stub)
        try tap(runtime, "peer:10")
        XCTAssertTrue(stub.calls.contains("updateMentions  10"))

        runtime.handle("mentionPicked", [.string("@alice "), .list([])])
        XCTAssertEqual(runtime.value(of: "comment"), .string("@alice "))

        runtime.handle("sendMenu", [.string("silent")])
        XCTAssertTrue(stub.calls.contains("submit 10 @alice  silent 0 sendMenu"))
        runtime.handle("submitDone", [.record([
            "status": .string("blocked"),
            "failedIds": .list([]),
            "target": .string("comment"),
            "targetId": .string("10"),
        ])])
        XCTAssertTrue(stub.calls.contains("shake comment"))
        XCTAssertTrue(stub.calls.contains("tooltip commentSeparator SlowMode.ForwardComment.Error"))
        XCTAssertFalse(stub.calls.contains { $0.hasPrefix("done") })

        let failedRecipient = "4611686018427387911"
        runtime.handle("submitDone", [.record([
            "status": .string("blocked"),
            "failedIds": .list([.string("10"), .string(failedRecipient)]),
            "target": .string("token"),
            "targetId": .string(failedRecipient),
        ])])
        XCTAssertEqual(runtime.value(of: "failedTokenIds"), .list([.string("10"), .string(failedRecipient)]))
        XCTAssertTrue(stub.calls.contains("tooltip tokenField SlowMode.Multiple.Error \(failedRecipient)"))

        runtime.handle("returnPressed")
        XCTAssertTrue(stub.calls.contains("submit 10 @alice  normal 0 returnKey"))
        runtime.handle("submitDone", [.record(["status": .string("error")])])
        XCTAssertEqual(runtime.value(of: "submitting"), .bool(false))
        XCTAssertFalse(stub.calls.contains { $0.hasPrefix("done") })

        try tap(runtime, "sendButton")
        runtime.handle("submitDone", [.record(["status": .string("incomplete")])])
        XCTAssertTrue(stub.calls.contains("done false"))
    }

    func testSelectionLimitAndCategoryBypass() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, _, _, _, _, _ in
            .record([
                "ready": .bool(true),
                "rows": .list([
                    self.row(id: "peer:1", peerId: "1", title: "One"),
                    self.row(id: "peer:2", peerId: "2", title: "Two"),
                    self.row(id: "peer:cat", peerId: "99", title: "Contacts", countsTowardLimit: false),
                ]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub, initialState: ["limit": .int(1)])
        try tap(runtime, "peer:1")
        try tap(runtime, "peer:2")
        XCTAssertTrue(stub.calls.contains("limitReached"))
        XCTAssertFalse(tokenIds(runtime).contains("2"))

        try tap(runtime, "peer:cat")
        XCTAssertTrue(tokenIds(runtime).contains("99"))
    }

    func testSingleSelectForwardMenuSwitchToMultiSelectAndReturnKey() throws {
        let stub = StubState()
        stub.itemsProvider = { query, focused, _, _, _, _, _ in
            if query == "ali" {
                return .record([
                    "ready": .bool(true),
                    "rows": .list([self.row(id: "peer:42", peerId: "42", title: "Alice")]),
                    "communityChildren": .record([:]),
                ])
            }
            if focused {
                return .record([
                    "ready": .bool(true),
                    "rows": .list([
                        self.row(id: "sep:1", kind: "separator", title: "POPULAR", selectable: false),
                        self.row(id: "peer:5", peerId: "5", title: "Saved"),
                    ]),
                    "communityChildren": .record([:]),
                ])
            }
            return .record([
                "ready": .bool(true),
                "rows": .list([
                    self.row(id: "peer:5", peerId: "5", title: "Saved"),
                    self.row(id: "peer:42", peerId: "42", title: "Alice"),
                ]),
                "communityChildren": .record([:]),
            ])
        }

        let runtime = try makeScreen(stub, initialState: [
            "multipleSelection": .bool(false),
            "hasCaptionView": .bool(false),
            "isForward": .bool(true),
        ])
        XCTAssertNil(find(runtime, "commentBar"))
        XCTAssertNotNil(find(runtime, "search"))

        runtime.handle("searchChanged", [.record(["query": .string(""), "focused": .bool(true)])])
        realizeLists(runtime)
        XCTAssertNotNil(find(runtime, "sep:1"))

        runtime.handle("returnPressed")
        XCTAssertTrue(stub.calls.contains("selectRecipient 5   returnKey"))
        runtime.handle("recipientDone", [.string("failed")])

        runtime.handle("searchChanged", [.record(["query": .string("ali"), "focused": .bool(true)])])
        realizeLists(runtime)
        try menu(runtime, "peer:42")
        XCTAssertTrue(stub.calls.contains("menu rowMenu"))
        runtime.handle("rowMenu", [.string("peer:42")])
        realizeLists(runtime)
        XCTAssertEqual(runtime.value(of: "multipleSelection"), .bool(true))
        XCTAssertNotNil(find(runtime, "commentBar"))
        XCTAssertTrue(tokenIds(runtime).contains("42"))
    }

    func testArrowKeysMoveTheHighlightAndReturnOpensTheHighlightedChat() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, _, _, _, _, _ in
            .record([
                "ready": .bool(true),
                "rows": .list([
                    self.row(id: "sep:1", kind: "separator", title: "POPULAR", selectable: false),
                    self.row(id: "peer:5", peerId: "5", title: "Saved"),
                    self.row(id: "peer:42", peerId: "42", title: "Alice"),
                    self.row(id: "peer:7", peerId: "7", title: "Bob"),
                ]),
                "communityChildren": .record([:]),
            ])
        }
        let runtime = try makeScreen(stub, initialState: [
            "multipleSelection": .bool(false),
            "hasCaptionView": .bool(false),
            "isForward": .bool(true),
        ])
        realizeLists(runtime)
        runtime.handle("key", [.string("down")])
        XCTAssertEqual(runtime.value(of: "highlighted"), .string("peer:5"))
        runtime.handle("key", [.string("down")])
        runtime.handle("key", [.string("down")])
        runtime.handle("key", [.string("down")])
        XCTAssertEqual(runtime.value(of: "highlighted"), .string("peer:7"))
        runtime.handle("key", [.string("up")])
        XCTAssertEqual(runtime.value(of: "highlighted"), .string("peer:42"))
        runtime.handle("returnPressed")
        XCTAssertTrue(stub.calls.contains("selectRecipient 42   returnKey"), "\(stub.calls)")
        runtime.handle("searchChanged", [.record(["query": .string("b"), "focused": .bool(true)])])
        XCTAssertEqual(runtime.value(of: "highlighted"), .string(""))
    }

    func testDestinationStackCommunityForumAndCloseBackNavigation() throws {
        let stub = StubState()
        stub.itemsProvider = { _, _, _, destKind, destPeerId, _, _ in
            if destKind == "community" && destPeerId == "100" {
                return .record([
                    "ready": .bool(true),
                    "rows": .list([self.row(id: "peer:200", peerId: "200", title: "Forum", isForum: true)]),
                    "communityChildren": .record(["100": .list([.string("200")])]),
                ])
            }
            if destKind == "forum" && destPeerId == "200" {
                return .record([
                    "ready": .bool(true),
                    "rows": .list([self.row(id: "topic:7", kind: "topic", peerId: "200", threadId: "7", title: "General", selectable: false)]),
                    "communityChildren": .record(["100": .list([.string("200")])]),
                ])
            }
            return .record([
                "ready": .bool(true),
                "rows": .list([self.row(id: "peer:100", peerId: "100", title: "Community", isCommunity: true)]),
                "communityChildren": .record(["100": .list([.string("200")])]),
            ])
        }

        let runtime = try makeScreen(stub)
        try tap(runtime, "peer:100")
        XCTAssertTrue(stub.calls.contains("navigated community"))
        XCTAssertNotNil(find(runtime, "peer:200"))

        try tap(runtime, "peer:200")
        XCTAssertTrue(stub.calls.contains("navigated forum"))
        XCTAssertNotNil(find(runtime, "topic:7"))

        try tap(runtime, "topic:7")
        XCTAssertTrue(tokenIds(runtime).contains("200"))
        if case let .record(threadMap)? = runtime.value(of: "threadIds") {
            XCTAssertEqual(threadMap["200"], .string("7"))
        } else {
            XCTFail("expected threadIds record")
        }
        XCTAssertTrue(stub.calls.contains("navigated back"))
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 1)

        runtime.handle("close")
        realizeLists(runtime)
        XCTAssertEqual((runtime.value(of: "destinations")?.asList ?? []).count, 0)
        XCTAssertFalse(stub.calls.contains("done false"))

        runtime.handle("close")
        XCTAssertTrue(stub.calls.contains("done false"))
    }

    func testFoldersAIFolderAndPrimaryInteractionButton() throws {
        let stub = StubState()
        stub.defaults = .record([
            "ready": .bool(true),
            "selected": .list([.record(["id": .string("55"), "title": .string("Initial"), "countsTowardLimit": .bool(true)])]),
        ])
        stub.itemsProvider = { _, _, folderId, _, _, _, _ in
            if folderId == 1_000_000_002 {
                return .record([
                    "ready": .bool(true),
                    "rows": .list([self.row(id: "ai:9", kind: "ai", aiId: 9, title: "Assistant", selectable: false)]),
                    "communityChildren": .record([:]),
                ])
            }
            return .record(["ready": .bool(true), "rows": .list([]), "communityChildren": .record([:])])
        }

        let runtime = try makeScreen(stub, initialState: [
            "hasCaptionView": .bool(false),
            "blockCaptionView": .bool(true),
            "alwaysEnableDone": .bool(true),
        ])
        XCTAssertNotNil(find(runtime, "empty"))
        XCTAssertEqual(runtime.value(of: "canConfirm"), .bool(true))

        runtime.handle("primary")
        XCTAssertTrue(stub.calls.contains("submit 55  normal 0 sendButton"))
        runtime.handle("submitDone", [.record(["status": .string("cancelled")])])

        try tap(runtime, "tab.folders.2")
        XCTAssertEqual(runtime.value(of: "folderId"), .int(1_000_000_002))
        XCTAssertNotNil(find(runtime, "ai:9"))
        try tap(runtime, "ai:9")
        XCTAssertTrue(stub.calls.contains("sendToAI 9 "))
        runtime.handle("aiSent")
        XCTAssertTrue(stub.calls.contains("done true"))
    }

    func testFolderTabsPreserveCustomEmojiInTitles() throws {
        let stub = StubState()
        let spans: Value = .list([
            .record(["text": .string("💼"), "emoji": .string("123456:still")]),
            .record(["text": .string(" Work")]),
        ])
        stub.folders = .record([
            "ready": .bool(true), "defaultId": .int(0),
            "folders": .list([
                .record(["id": .int(0)]),
                .record(["id": .int(42), "title": .string("💼 Work"), "spans": spans]),
                .record(["id": .int(7), "title": .string("Family")]),
            ]),
        ])
        let runtime = try makeScreen(stub)
        let work = try XCTUnwrap(find(runtime, "tab.folders.1"))
        XCTAssertEqual(work.style.accessibilityLabel, "💼 Work")
        XCTAssertEqual(work.descendant(where: { $0.kind == .text })?.style.spans, spans)
        try tap(runtime, "tab.folders.1")
        XCTAssertEqual(runtime.value(of: "folderId"), .int(42))
        let family = try XCTUnwrap(find(runtime, "tab.folders.2"))
        XCTAssertEqual(family.descendant(where: { $0.kind == .text })?.style.text, "Family")
        try tap(runtime, "tab.folders.2")
        XCTAssertEqual(runtime.value(of: "folderId"), .int(7))
    }

    func testSingleRecipientPickerShowsFoldersUntilSearchBegins() throws {
        let runtime = try makeScreen(StubState(), initialState: ["multipleSelection": .bool(false)])
        XCTAssertNotNil(find(runtime, "tab.folders.1"))

        try tap(runtime, "tab.folders.1")
        XCTAssertEqual(runtime.value(of: "folderId"), .int(1))

        runtime.handle("searchChanged", [.record(["query": .string("a"), "focused": .bool(true)])])
        XCTAssertNil(find(runtime, "tab.folders.1"))

        runtime.handle("searchChanged", [.record(["query": .string(""), "focused": .bool(false)])])
        XCTAssertNotNil(find(runtime, "tab.folders.1"))
        XCTAssertEqual(runtime.value(of: "folderId"), .int(1))
    }
}
