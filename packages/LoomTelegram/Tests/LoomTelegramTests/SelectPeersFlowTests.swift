import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-319):
// - selectModalPeers(window:context:title:status:settings:excludePeerIds:limit:behavior:confirmation:linkInvation:selectedPeerIds:okTitle:morphSource:preventsConcurrentConfirmation:) keeps its signature and returns Signal<[PeerId], NoError>: next on accepted confirmation, completion on dismiss
// - modal title and optional status subtitle in the header; left close button closes without a result
// - behavior defaults to SelectContactsBehavior(settings:excludePeerIds:limit:) when none is passed; behavior.start feeds entries through hiddenChatsFiltered (hidden chats, strangers for search)
// - search text feeds SearchState into behavior.start (local + global results come from the behavior); a changed query scrolls the list to the top
// - selectedPeerIds are resolved in a Postbox transaction (filter categories become TelegramFilterCategory) and preselected as tokens
// - single-select (behavior.limit == 1): no confirm button; tapping an enabled peer persists it with updatePeersCustom and runs confirmation([peerId]); disabled peers do nothing
// - multi-select: confirm button titled behavior.okTitle ?? okTitle, disabled until the selection changes; tapping toggles selection, adds/removes tokens; removing a token deselects
// - multi-select: exceeding behavior.limit calls behavior.limitReached() (beep or behavior alert) and does not keep the peer
// - confirm: updatePeersCustom for the selected peers (filter categories excluded), then caller confirmation(peerIds); true closes the modal with the ordered ids, false keeps it open
// - preventsConcurrentConfirmation: empty selection disables confirm; while confirming the button shows SelectPeersController.Inviting and is disabled, concurrent confirms are ignored; false restores okTitle and enabled state
// - Return key confirms a non-empty selection
// - actionButton rows (invite via link, behavior additionTopItem) run their callback with the index; invite via link also closes the modal
// - peer right actions (group call video/audio invite) run rightActions.callback(peerId, index)
// - behavior.contextMenuItems(peer, close) shows a context menu; its close closes the modal
// - entry kinds: separator (uppercased), requirements text, searchEmpty icon, bot request requirements
// - custom behavior theme (group call dark) styles the modal and its button
// - closeModal(SelectPeersModalController.self) from the giveaway "choose randomly" item closes the picker (now closeSelectModalPeers(in:))
// - pushed SelectPeersController (createGroup): preselected peers as tokens; Next enabled when selection non-empty or isNewGroup; Next and Return deliver orderedSelected to the compose flow without popping
// - pushed, isNewGroup: LimitsConfiguration from Postbox preferences; header shows "selected/maxSupergroupMemberCount"; selecting past maxGroupMemberCount shows Compose.CreateGroup.LimitError
// - pushed: back cancels the flow
final class SelectPeersFlowTests: XCTestCase {
    private static let legacyBehaviourChecklist: [String] = [
        "Modal single-select (limit == 1): tapping enabled peer confirms immediately and finishes with [peerId]",
        "Modal single-select: tapping disabled peer does nothing",
        "Modal single-select: rejected confirmation (false) keeps modal open without ui.done",
        "Modal multi-select (limit > 1): confirm button starts disabled until selection loads or user interacts",
        "Modal multi-select: preselected peers populate tokens and enable confirm button",
        "Modal multi-select: toggling peer on adds token, clears search query, updates search, and enables button",
        "Modal multi-select: toggling selected peer off removes token",
        "Modal multi-select: removing token via TokenField.onRemove deselects peer",
        "Modal multi-select: selecting past limit calls selectPeers.limitReached and does not add peer",
        "Modal multi-select (preventsConcurrent == false): deselecting all keeps button enabled so empty selection can be confirmed",
        "Modal multi-select (preventsConcurrent == true): deselecting all disables button; primary enters Inviting state, ignores concurrent submit, restores on false, finishes on true",
        "Modal return key: submits when selection non-empty, ignores when empty; delete and search keys call ui.pass",
        "Modal actionButton rows: calls selectPeers.action(id); closes modal via ui.done() when closes == true, stays open when closes == false",
        "Modal peer right actions: calls selectPeers.peerAction(peerId, actionId)",
        "Modal peer context menu: calls selectPeers.menu(peerId)",
        "Modal search query updates: searchChanged updates query and calls selectPeers.search without centering the search field on list refresh",
        "Modal entry kinds: separator, requirements spans, searchEmpty icon, and empty bot request requirements render",
        "Pushed SelectPeersController (create.group.members): preselected peers load, isNewGroup enables Next with 0 selected, non-new-group requires >= 1 selected",
        "Pushed SelectPeersController: live headerTitle formats count/maxSupergroupMembers on selection and limits updates",
        "Pushed SelectPeersController: exceeding maxGroupMembers calls ui.info(Compose.CreateGroup.LimitError) and rejects peer",
        "Pushed SelectPeersController: Done button and Return key call selectPeers.proceed(ids) without popping (ui.done not called)",
        "Pushed SelectPeersController: delete and search keys call ui.pass; token removal and search clearing work",
    ]

    private func document(_ fileName: String, libraries: LoomLibraries) throws -> Document {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("SelectPeersUI/Sources/SelectPeersUI/Loom/\(fileName)")
        let prelude = try LoomCompiler.PreparedPrelude(LoomPrelude.telegram)
        return try Document(data: XCTUnwrap(LoomScreenBuild.compile(file: file, prelude: prelude, libraries: libraries).binary))
    }

    private func peerItem(
        id: String,
        title: String,
        shortTitle: String? = nil,
        isSavedMessages: Bool = false,
        status: String = "last seen recently",
        enabled: Bool = true,
        selectLeft: Bool = false,
        passLeft: Bool = false,
        actions: [Value] = []
    ) -> Value {
        .record([
            "id": .string("peer:\(id)"),
            "kind": .string("peer"),
            "peerId": .string(id),
            "shortTitle": .string(shortTitle ?? title),
            "isSavedMessages": .bool(isSavedMessages),
            "avatar": .string("peer:\(id)"),
            "title": .string(title),
            "presence": .string(status),
            "enabled": .bool(enabled),
            "selectLeft": .bool(selectLeft),
            "passLeft": .bool(passLeft),
            "actions": .list(actions),
        ])
    }

    private func collectIds(_ root: Element) -> [String: Element] {
        var out: [String: Element] = [:]
        func visit(_ e: Element) {
            if !e.style.id.isEmpty { out[e.style.id] = e }
            e.children.forEach(visit)
        }
        visit(root)
        return out
    }

    private func buttonRecord(_ runtime: LoomRuntime, slot: String = "button") -> LoomRecord {
        guard case let .record(record)? = runtime.value(of: slot) else { return [:] }
        return record
    }

    private func drain(_ runtime: LoomRuntime) {
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        _ = runtime.flush()
    }

    func testLocalizedRowAndTokenTitlesInBothPickers() throws {
        let environment = DefaultEnvironment(strings: ["Peer.SavedMessages": "Saved Messages", "Peer.DeletedUser": "Deleted Account"])
        let call: Value = ["id": "call", "icon": "phone", "width": 20, "height": 20, "label": "Call"]
        let account = peerItem(id: "1", title: "My Account", shortTitle: "My", isSavedMessages: true, status: "", actions: [call])
        let contact = peerItem(id: "2", title: "Contact", shortTitle: "", status: "")
        for screen in ["app.peer_picker.loom", "create.group.members.loom"] {
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("selectPeers.initial") { _, _, update in
                let preselected: Value = ["peerId": "3", "title": ""]
                update(.record(["ready": true, "limit": 5, "selected": .list([preselected])]))
                return {}
            }
            libraries.implementSource("selectPeers.entries") { _, _, update in
                update(.record(["ready": true, "items": .list([account, contact])]))
                return {}
            }
            let doc = try document(screen, libraries: libraries)
            let runtime = LoomRuntime(document: doc, environment: environment, lazy: false, libraries: libraries, trust: .app)
            runtime.activateSources()
            _ = runtime.flush()

            let rows = collectIds(runtime.root)
            for (id, title) in [("1", "Saved Messages"), ("2", "Contact")] {
                var texts: [String] = []
                try XCTUnwrap(rows[id]).forEachDescendant { element in
                    if element.kind == .text { texts.append(element.style.text) }
                }
                XCTAssertEqual(texts, [title], screen)
            }
            let initialToken: Value = ["id": 3, "title": "Deleted Account"]
            XCTAssertEqual(collectIds(runtime.root)["search"]?.style.steps, .list([initialToken]), screen)
            for id in ["1", "2"] {
                XCTAssertTrue(runtime.handle("togglePeer", [.string(id)]))
                _ = runtime.flush()
            }
            XCTAssertEqual(collectIds(runtime.root)["search"]?.style.steps, .list([
                initialToken, ["id": 1, "title": "My"], ["id": 2, "title": "Deleted Account"]
            ]), screen)
        }
    }

    func testModalSingleSelectConfirmRejectAndDisabledPeer() throws {
        XCTAssertFalse(Self.legacyBehaviourChecklist.isEmpty)
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var confirmResult = false
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(1),
                "okTitle": .string("OK"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    self.peerItem(id: "101", title: "Alice", enabled: true),
                    self.peerItem(id: "102", title: "Blocked", enabled: false),
                ]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.confirm") { args, call in
            let event = args[0].text
            let ids = (args[1].asList ?? []).map(\.text).joined(separator: ",")
            calls.append("confirm:\(ids)")
            call.send(event, [.bool(confirmResult), args[1]])
        }
        libraries.implementAction("ui.done") { args, _ in
            let ids = (args.first?.asList ?? []).map(\.text).joined(separator: ",")
            calls.append("done:\(ids)")
        }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        XCTAssertEqual(doc.meta["presentation"], .string("modal"))
        XCTAssertEqual(doc.meta["analytics"], .string("app.peer_picker"))
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        let disabledRow = try XCTUnwrap(collectIds(runtime.root)["102"])
        runtime.perform(action: try XCTUnwrap(disabledRow.style.onTap), on: disabledRow)
        _ = runtime.flush()
        XCTAssertEqual(calls, [])

        let aliceRow = try XCTUnwrap(collectIds(runtime.root)["101"])
        runtime.perform(action: try XCTUnwrap(aliceRow.style.onTap), on: aliceRow)
        drain(runtime)
        XCTAssertEqual(calls, ["confirm:101"])

        confirmResult = true
        runtime.perform(action: try XCTUnwrap(aliceRow.style.onTap), on: aliceRow)
        drain(runtime)
        XCTAssertEqual(calls, ["confirm:101", "confirm:101", "done:101"])
    }

    func testTapBeforeInitialDataIsIgnored() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var pushInitial: ((Value) -> Void)?
        libraries.implementSource("selectPeers.initial") { _, _, update in
            pushInitial = update
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    self.peerItem(id: "102", title: "Bob Mercer", shortTitle: "Bob"),
                    self.peerItem(id: "103", title: "Carol Lin", shortTitle: "Carol"),
                ]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.confirm") { args, _ in calls.append("confirm:\((args[1].asList ?? []).map(\.text).joined(separator: ","))") }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertTrue(runtime.handle("togglePeer", [.string("102")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, [])
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 0)

        pushInitial?(.record([
            "ready": .bool(true),
            "selected": .list([]),
            "limit": .int(5),
            "okTitle": .string("Add"),
            "preventsConcurrent": .bool(false),
            "isNewGroup": .bool(false),
            "maxGroupMembers": .int(0),
            "maxSupergroupMembers": .int(0),
        ]))
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("togglePeer", [.string("102")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, [])
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 1)
    }

    func testModalMultiSelectTokensLimitSearchAndEmptyConfirm() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var pushEntries: ((Value) -> Void)?
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([
                    .record(["peerId": .string("101"), "title": .string("Alice")]),
                ]),
                "limit": .int(2),
                "okTitle": .string("Add"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            pushEntries = update
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    self.peerItem(id: "101", title: "Alice Vance", shortTitle: "Alice"),
                    self.peerItem(id: "102", title: "Bob Mercer", shortTitle: "Bob"),
                    self.peerItem(id: "103", title: "Carol Lin", shortTitle: "Carol"),
                ]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.search") { args, _ in calls.append("search:\(args[0].text)") }
        libraries.implementAction("selectPeers.limitReached") { _, _ in calls.append("limitReached") }
        libraries.implementAction("selectPeers.confirm") { args, call in
            let ids = (args[1].asList ?? []).map(\.text).joined(separator: ",")
            calls.append("confirm:\(ids)")
            call.send(args[0].text, [.bool(true), args[1]])
        }
        libraries.implementAction("ui.done") { args, _ in
            let ids = (args.first?.asList ?? []).map(\.text).joined(separator: ",")
            calls.append("done:\(ids)")
        }
        libraries.implementAction("ui.reveal") { args, _ in
            calls.append("reveal:\(args[0].text):\(args[1].isTruthy)")
        }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(buttonRecord(runtime)["title"], .string("Add"))
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(true))
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 1)

        XCTAssertTrue(runtime.handle("searchChanged", [.string("bo")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "query"), .string("bo"))
        XCTAssertEqual(calls, ["search:bo"])

        pushEntries?(.record([
            "ready": .bool(true),
            "revision": .int(1),

            "items": .list([
                peerItem(id: "101", title: "Alice Vance", shortTitle: "Alice"),
                peerItem(id: "102", title: "Bob Mercer", shortTitle: "Bob"),
                peerItem(id: "103", title: "Carol Lin", shortTitle: "Carol"),
            ]),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["search:bo"])

        pushEntries?(.record([
            "ready": .bool(true),
            "revision": .int(1),

            "items": .list([
                peerItem(id: "101", title: "Alice Vance", shortTitle: "Alice"),
                peerItem(id: "102", title: "Bob Mercer", shortTitle: "Bob", status: "online"),
                peerItem(id: "103", title: "Carol Lin", shortTitle: "Carol"),
            ]),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["search:bo"])

        let bobRow = try XCTUnwrap(collectIds(runtime.root)["102"])
        runtime.perform(action: try XCTUnwrap(bobRow.style.onTap), on: bobRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 2)
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertTrue(calls.contains("search:"))

        let carolRow = try XCTUnwrap(collectIds(runtime.root)["103"])
        runtime.perform(action: try XCTUnwrap(carolRow.style.onTap), on: carolRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 2)
        XCTAssertTrue(calls.contains("limitReached"))

        let searchField = try XCTUnwrap(collectIds(runtime.root)["search"])
        runtime.perform(action: try XCTUnwrap(searchField.style.onRemove), on: searchField, arguments: [.int(101)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 1)

        runtime.perform(action: try XCTUnwrap(bobRow.style.onTap), on: bobRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 0)
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(true))

        calls.removeAll()
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertTrue(runtime.handle("key", [.string("search")]))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertEqual(calls, ["pass", "pass"])

        XCTAssertTrue(runtime.handle("primary"))
        drain(runtime)
        XCTAssertEqual(calls, ["pass", "pass", "confirm:", "done:"])
    }

    func testModalPreventsConcurrentConfirmationStateTransitions() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var pendingReply: ((Bool) -> Void)?
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(5),
                "okTitle": .string("Invite"),
                "preventsConcurrent": .bool(true),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    self.peerItem(id: "201", title: "Dan"),
                ]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.confirm") { args, call in
            calls.append("confirm")
            let event = args[0].text
            let ids = args[1]
            pendingReply = { accepted in
                call.send(event, [.bool(accepted), ids])
            }
        }
        libraries.implementAction("ui.done") { args, _ in
            let ids = (args.first?.asList ?? []).map(\.text).joined(separator: ",")
            calls.append("done:\(ids)")
        }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(false))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, [])

        let danRow = try XCTUnwrap(collectIds(runtime.root)["201"])
        runtime.perform(action: try XCTUnwrap(danRow.style.onTap), on: danRow)
        _ = runtime.flush()
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(true))
        XCTAssertEqual(buttonRecord(runtime)["title"], .string("Invite"))

        runtime.perform(action: try XCTUnwrap(danRow.style.onTap), on: danRow)
        _ = runtime.flush()
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(false))

        runtime.perform(action: try XCTUnwrap(danRow.style.onTap), on: danRow)
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm"])
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(false))
        XCTAssertEqual(buttonRecord(runtime)["title"], .string("SelectPeersController.Inviting"))

        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls, ["confirm"])

        pendingReply?(false)
        drain(runtime)
        XCTAssertEqual(buttonRecord(runtime)["enabled"], .bool(true))
        XCTAssertEqual(buttonRecord(runtime)["title"], .string("Invite"))

        XCTAssertTrue(runtime.handle("primary"))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["confirm", "confirm"])
        pendingReply?(true)
        drain(runtime)
        XCTAssertEqual(calls, ["confirm", "confirm", "done:201"])
    }

    func testModalActionButtonsRightActionsMenusAndSpecialRows() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(10),
                "okTitle": .string("OK"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    .record([
                        "id": .string("req:0"),
                        "kind": .string("requirements"),
                        "spans": .list([.record(["text": .string("Must be Premium"), "color": .string("secondary")])]),
                    ]),
                    .record([
                        "id": .string("action:1:0"),
                        "kind": .string("actionButton"),
                        "title": .string("Invite via Link"),
                        "color": .string("accent"),
                        "icon": .string("selectPeersAction:action:1:0"),
                        "iconWidth": .double(24),
                        "iconHeight": .double(24),
                        "closes": .bool(true),
                    ]),
                    .record([
                        "id": .string("action:2:1"),
                        "kind": .string("actionButton"),
                        "title": .string("Choose Randomly"),
                        "color": .string("accent"),
                        "icon": .string("selectPeersAction:action:2:1"),
                        "iconWidth": .double(24),
                        "iconHeight": .double(24),
                        "closes": .bool(false),
                    ]),
                    .record([
                        "id": .string("sep:3:0"),
                        "kind": .string("separator"),
                        "title": .string("Contacts"),
                    ]),
                    self.peerItem(
                        id: "301",
                        title: "Eve",
                        selectLeft: true,
                        passLeft: true,
                        actions: [
                            .record(["id": .string("0"), "icon": .string("selectPeersRight:301:0"), "width": .double(20), "height": .double(20), "label": .string("Video Call")]),
                        ]
                    ),
                    .record([
                        "id": .string("searchEmpty:5"),
                        "kind": .string("searchEmpty"),
                        "icon": .string("selectPeersEmptyIcon:searchEmpty:5"),
                        "iconWidth": .double(60),
                        "iconHeight": .double(60),
                    ]),
                    .record([
                        "id": .string("botRequestEmpty"),
                        "kind": .string("botRequestEmpty"),
                        "spans": .list([.record(["text": .string("The group must be private.")])]),
                        "requirements": .string("The group must be private."),
                        "button": .string("Create"),
                    ]),
                ]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.action") { args, _ in calls.append("action:\(args[0].text)") }
        libraries.implementAction("selectPeers.peerAction") { args, _ in calls.append("peerAction:\(args[0].text):\(args[1].text)") }
        libraries.implementAction("selectPeers.menu") { args, _ in calls.append("menu:\(args[0].text)") }
        libraries.implementAction("ui.done") { args, _ in calls.append("done:\(args.isEmpty ? "nil" : args[0].text)") }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        let byId = collectIds(runtime.root)
        XCTAssertNotNil(byId["req:0"])
        XCTAssertNotNil(byId["sep:3:0"])
        XCTAssertNotNil(byId["searchEmpty:5"])
        XCTAssertNotNil(byId["botRequestEmpty"])
        XCTAssertEqual(byId["botRequestEmptyAnimation"]?.kind, .media)
        XCTAssertNotNil(byId["botRequestEmptyTitle"])
        XCTAssertEqual(byId["botRequestEmptyRequirements"]?.style.text, "The group must be private.")
        XCTAssertEqual(byId["botRequestEmptySummary"]?.style.accessibilityRole, "group")
        XCTAssertEqual(byId["botRequestEmptySummary"]?.style.accessibilityValue, "The group must be private.")

        let stayButton = try XCTUnwrap(byId["action:2:1"])
        runtime.perform(action: try XCTUnwrap(stayButton.style.onTap), on: stayButton)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["action:action:2:1"])

        let closeButton = try XCTUnwrap(byId["action:1:0"])
        runtime.perform(action: try XCTUnwrap(closeButton.style.onTap), on: closeButton)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["action:action:2:1", "action:action:1:0", "done:nil"])

        let eveRow = try XCTUnwrap(byId["301"])
        runtime.perform(action: try XCTUnwrap(eveRow.style.onMenu), on: eveRow)
        XCTAssertTrue(runtime.handle("action", [.string("301"), .string("0")]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["action:action:2:1", "action:action:1:0", "done:nil", "menu:301", "peerAction:301:0"])

        let create = try XCTUnwrap(byId["botRequestCreate"])
        calls.removeAll()
        runtime.perform(action: try XCTUnwrap(create.style.onTap), on: create)
        _ = runtime.flush()
        XCTAssertEqual(calls, ["action:botRequestEmpty"])
    }

    func testPushedCreateGroupMembersFlowLimitsHeaderAndProceed() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([
                    .record(["peerId": .string("401"), "title": .string("Grace")]),
                ]),
                "limit": .int(100),
                "okTitle": .string("Next"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(true),
                "maxGroupMembers": .int(2),
                "maxSupergroupMembers": .int(200000),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([
                    self.peerItem(id: "401", title: "Grace"),
                    self.peerItem(id: "402", title: "Heidi"),
                    self.peerItem(id: "403", title: "Ivan"),
                ]),
            ]))
            return {}
        }
        libraries.implement("selectPeers.groupedCount") { args in
            args[0]
        }
        libraries.implementAction("selectPeers.proceed") { args, _ in
            let ids = (args[0].asList ?? []).map(\.text).joined(separator: ",")
            calls.append("proceed:\(ids)")
        }
        libraries.implementAction("selectPeers.search") { args, _ in calls.append("search:\(args[0].text)") }
        libraries.implementAction("ui.info") { args, _ in calls.append("info:\(args[0].text)") }
        libraries.implementAction("ui.done") { _, _ in calls.append("done") }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }

        let doc = try document("create.group.members.loom", libraries: libraries)
        XCTAssertEqual(doc.meta["analytics"], .string("create.group.members"))
        XCTAssertEqual(doc.meta["done"], .string("Compose.Next"))
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["enabled"], .bool(true))
        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["title"], .string("Next"))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Telegram.SelectPeersController   1/200000"))

        let heidiRow = try XCTUnwrap(collectIds(runtime.root)["402"])
        runtime.perform(action: try XCTUnwrap(heidiRow.style.onTap), on: heidiRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Telegram.SelectPeersController   2/200000"))

        let ivanRow = try XCTUnwrap(collectIds(runtime.root)["403"])
        runtime.perform(action: try XCTUnwrap(ivanRow.style.onTap), on: ivanRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 2)
        XCTAssertEqual(calls, ["info:Compose.CreateGroup.LimitError"])

        let searchField = try XCTUnwrap(collectIds(runtime.root)["search"])
        runtime.perform(action: try XCTUnwrap(searchField.style.onRemove), on: searchField, arguments: [.int(401)])
        runtime.perform(action: try XCTUnwrap(searchField.style.onRemove), on: searchField, arguments: [.int(402)])
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 0)
        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["enabled"], .bool(true))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Telegram.SelectPeersController   0/200000"))

        runtime.perform(action: try XCTUnwrap(heidiRow.style.onTap), on: heidiRow)
        _ = runtime.flush()
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("key", [.string("return")]))
        XCTAssertTrue(runtime.handle("key", [.string("delete")]))
        XCTAssertEqual(calls, ["info:Compose.CreateGroup.LimitError", "proceed:402", "proceed:402", "pass"])
    }

    func testPushedNonNewGroupRequiresSelectionForDone() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(5),
                "okTitle": .string("Done"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([self.peerItem(id: "501", title: "Judy")]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.proceed") { args, _ in
            calls.append("proceed:\((args[0].asList ?? []).map(\.text).joined(separator: ","))")
        }

        let doc = try document("create.group.members.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["enabled"], .bool(false))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Telegram.SelectPeersController"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls, [])

        let judyRow = try XCTUnwrap(collectIds(runtime.root)["501"])
        runtime.perform(action: try XCTUnwrap(judyRow.style.onTap), on: judyRow)
        _ = runtime.flush()
        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["enabled"], .bool(true))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls, ["proceed:501"])
    }

    func testModalHeaderMetaInitialButtonAndSingleSelectIgnoresReturn() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var limit = 5
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(limit),
                "okTitle": .string("Pick"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(false),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([self.peerItem(id: "601", title: "Kim")]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.confirm") { args, call in
            calls.append("confirm:\((args[1].asList ?? []).map(\.text).joined(separator: ","))")
            call.send(args[0].text, [.bool(true), args[1]])
        }
        libraries.implementAction("ui.done") { args, _ in
            calls.append("done:\((args.first?.asList ?? []).map(\.text).joined(separator: ","))")
        }
        libraries.implementAction("ui.pass") { _, _ in calls.append("pass") }

        let doc = try document("app.peer_picker.loom", libraries: libraries)
        XCTAssertEqual(doc.meta["button"], .string("Modal.OK"))
        XCTAssertEqual(doc.meta["buttonState"], .string("button"))
        XCTAssertEqual(doc.meta["buttonHeight"], .int(50))
        XCTAssertEqual(doc.meta["subtitleState"], .string("subtitle"))
        XCTAssertNotNil(doc.meta["closeButton"])

        let multi = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        multi.activateSources()
        _ = multi.flush()
        XCTAssertEqual(buttonRecord(multi)["title"], .string("Pick"))
        XCTAssertEqual(buttonRecord(multi)["enabled"], .bool(false))
        let kimRow = try XCTUnwrap(collectIds(multi.root)["601"])
        multi.perform(action: try XCTUnwrap(kimRow.style.onTap), on: kimRow)
        _ = multi.flush()
        XCTAssertEqual(multi.value(of: "selected")?.asList?.count, 1)
        XCTAssertEqual(buttonRecord(multi)["enabled"], .bool(true))
        XCTAssertEqual(calls, [])
        XCTAssertTrue(multi.handle("key", [.string("return")]))
        drain(multi)
        XCTAssertEqual(calls, ["confirm:601", "done:601"])

        calls.removeAll()
        limit = 1
        let single = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        single.activateSources()
        _ = single.flush()
        XCTAssertTrue(single.handle("key", [.string("return")]))
        drain(single)
        XCTAssertEqual(calls, [])
        let singleRow = try XCTUnwrap(collectIds(single.root)["601"])
        single.perform(action: try XCTUnwrap(singleRow.style.onTap), on: singleRow)
        drain(single)
        XCTAssertEqual(single.value(of: "selected")?.asList?.count, 0)
        XCTAssertEqual(calls, ["confirm:601", "done:601"])
    }

    func testPushedSearchClearsOnSelectAndMenu() throws {
        let libraries = LoomTelegramLibraries.registry()
        var calls: [String] = []
        var pushEntries: ((Value) -> Void)?
        libraries.implementSource("selectPeers.initial") { _, _, update in
            update(.record([
                "ready": .bool(true),
                "selected": .list([]),
                "limit": .int(0),
                "okTitle": .string("Next"),
                "preventsConcurrent": .bool(false),
                "isNewGroup": .bool(true),
                "maxGroupMembers": .int(0),
                "maxSupergroupMembers": .int(0),
            ]))
            return {}
        }
        libraries.implementSource("selectPeers.entries") { _, _, update in
            pushEntries = update
            update(.record([
                "ready": .bool(true),
                "revision": .int(0),

                "items": .list([self.peerItem(id: "701", title: "Lena")]),
            ]))
            return {}
        }
        libraries.implementAction("selectPeers.search") { args, _ in calls.append("search:\(args[0].text)") }
        libraries.implementAction("selectPeers.menu") { args, _ in calls.append("menu:\(args[0].text)") }
        libraries.implementAction("selectPeers.proceed") { args, _ in
            calls.append("proceed:\((args[0].asList ?? []).map(\.text).joined(separator: ","))")
        }

        let doc = try document("create.group.members.loom", libraries: libraries)
        let runtime = LoomRuntime(document: doc, lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()

        XCTAssertEqual(buttonRecord(runtime, slot: "bar")["enabled"], .bool(true))
        XCTAssertEqual(runtime.value(of: "headerTitle"), .string("Telegram.SelectPeersController"))
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(calls, ["proceed:"])

        calls.removeAll()
        XCTAssertTrue(runtime.handle("searchChanged", [.string("le")]))
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "query"), .string("le"))
        XCTAssertEqual(calls, ["search:le"])
        pushEntries?(.record([
            "ready": .bool(true),
            "revision": .int(1),

            "items": .list([peerItem(id: "701", title: "Lena")]),
        ]))
        _ = runtime.flush()
        XCTAssertEqual(calls, ["search:le"])

        let lenaRow = try XCTUnwrap(collectIds(runtime.root)["701"])
        runtime.perform(action: try XCTUnwrap(lenaRow.style.onTap), on: lenaRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 1)
        XCTAssertEqual(runtime.value(of: "query"), .string(""))
        XCTAssertTrue(calls.contains("search:"))

        let menuRow = try XCTUnwrap(collectIds(runtime.root)["701"])
        runtime.perform(action: try XCTUnwrap(menuRow.style.onMenu), on: menuRow)
        _ = runtime.flush()
        XCTAssertEqual(calls.last, "menu:701")

        let deselectRow = try XCTUnwrap(collectIds(runtime.root)["701"])
        runtime.perform(action: try XCTUnwrap(deselectRow.style.onTap), on: deselectRow)
        _ = runtime.flush()
        XCTAssertEqual(runtime.value(of: "selected")?.asList?.count, 0)
    }
}
