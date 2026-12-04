import CoreGraphics
import XCTest
import LoomCompiler
import LoomCore
import LoomTelegram

// Legacy behaviour (S-186):
// - Chats: the link's chats plus the folder's included chats, hidden chats omitted, migrated basic groups dropped, eligible chats first (host source)
// - Without a link every eligible chat starts selected, there is no Done button and no link actions, and close dismisses without asking
// - With a link the chats already on it start selected; a chat list refresh keeps the user's selection
// - Tapping an eligible chat toggles it; Select All / Deselect All shows with more than one chat and at least one eligible chat and toggles every eligible chat
// - Ineligible rows show a reason (NoLonger, Bot, PrivateChats, Others; eligible rows Allowed) and tapping one alerts why (NoLonger, Bot, PrivateChats, Channel, Group) without selecting it
// - Heading uses the folder name and selected count (Title.Text_other, Header.Title_other, Header.Info) or the empty-folder texts
// - Invitation link: tapping it or Copy copies the URL and toasts Share.Link.Copied; Share opens the share picker; the menu offers Copy, Name Link and Delete
// - Name Link prompts with the current title; the new name becomes the modal title, an empty name falls back to ShareFolder.Title
// - Done turns into a red Delete when nothing is selected and asks to delete the link
// - Delete asks for confirmation, then deleteChatFolderLink with progress; success updates the presenter and closes, failure shows UnknownError
// - Done with a changed title or selection calls editChatFolderLink (title, selected chats plus hidden link chats, revoke false) with progress; success updates the presenter, closes and shows success, failure shows UnknownError and keeps the draft
// - Done without changes closes without a server call
// - Closing with an unsaved title or selection asks to discard
// - Close button and the settings.folders.sharing analytics screen

final class ShareCloudFolderFlowTests: XCTestCase {
    private final class Calls {
        var actionArgs: [String: [[Value]]] = [:]
        var actions: [String: LoomCall] = [:]
        var updatePeers: ((Value) -> Void)?

        func reply(_ action: String, event: String, _ values: [Value] = []) throws {
            try XCTUnwrap(actions[action], action).send(event, values)
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
    }

    private func peer(_ id: String, eligible: Bool = true, included: Bool = true, kind: String = "group") -> Value {
        .record([
            "id": .string(id), "title": .string("Chat " + id), "avatar": .string("peer:" + id),
            "eligible": .bool(eligible), "included": .bool(included), "kind": .string(kind),
        ])
    }

    private func peerData(_ peers: [Value]) -> Value {
        .record(["ready": .bool(true), "peers": .list(peers)])
    }

    private func screen(_ calls: Calls, peers: [Value], linkIds: [Value]? = [.string("1")], title: String = "") throws -> LoomRuntime {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("FolderSharingUI/Sources/FolderSharingUI/Loom/folder.sharelink.loom")
        let source = try String(contentsOf: file, encoding: .utf8)
        let libraries = LoomTelegramLibraries.registry()
        let data = peerData(peers)
        libraries.implementSource("shareCloudFolder.peers") { _, _, update in
            calls.updatePeers = update
            update(data)
            return { calls.updatePeers = nil }
        }
        for name in [
            "shareCloudFolder.copy", "shareCloudFolder.share", "shareCloudFolder.rename",
            "shareCloudFolder.save", "shareCloudFolder.delete",
            "ui.shake", "ui.toast", "ui.menu", "ui.confirm", "ui.done", "ui.info", "ui.success",
        ] {
            libraries.implementAction(name) { args, call in
                calls.actionArgs[name, default: []].append(args)
                calls.actions[name] = call
            }
        }
        let document = try Document(data: LoomCompiler.compile(source, prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(document.meta["presentation"], .string("modal"))
        XCTAssertEqual(document.meta["titleState"], .string("modalTitle"))
        XCTAssertEqual(document.meta["buttonState"], .string("button"))
        XCTAssertEqual(document.meta["returnKey"], .string("primary"))
        XCTAssertEqual(document.meta["closeButton"], .bool(true))
        XCTAssertEqual(document.meta["analytics"], .string("settings.folders.sharing"))
        let link: Value = linkIds.map { ids in
            .record(["url": .string("https://t.me/addlist/example"), "title": .string(title), "peers": .list(ids)])
        } ?? .null
        let runtime = LoomRuntime(document: document, environment: DefaultEnvironment(), initialState: ["link": link, "folderName": .string("Planning")], lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        XCTAssertTrue(runtime.handle("appear"))
        _ = runtime.flush()
        return runtime
    }

    private func element(_ runtime: LoomRuntime, _ id: String) -> Element? {
        _ = runtime.flush()
        func find(_ element: Element) -> Element? {
            if element.style.id == id { return element }
            return element.children.lazy.compactMap(find).first
        }
        return find(runtime.root)
    }

    private func texts(_ runtime: LoomRuntime) -> [String] {
        _ = runtime.flush()
        func collect(_ element: Element) -> [String] {
            (element.kind == .text ? [element.style.text] : []) + element.children.flatMap(collect)
        }
        return collect(runtime.root)
    }

    private func tap(_ runtime: LoomRuntime, _ id: String, menu: Bool = false) throws {
        let row = try XCTUnwrap(element(runtime, id), id)
        runtime.perform(action: try XCTUnwrap(menu ? row.style.onMenu : row.style.onTap), on: row)
        _ = runtime.flush()
    }

    private func button(_ runtime: LoomRuntime, destructive: Bool, enabled: Bool = true, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(runtime.value(of: "button"), .record([
            "title": .string(destructive ? "ShareFolder.Done.Delete" : "ShareFolder.Done.Done"),
            "destructive": .bool(destructive), "enabled": .bool(enabled),
        ]), file: file, line: line)
    }

    func testPeerIndicatorsAndInvitationControlsMatchLegacyGeometry() throws {
        let runtime = try screen(Calls(), peers: [peer("1"), peer("2")])
        let row = try XCTUnwrap(element(runtime, "1"))
        let nextRow = try XCTUnwrap(element(runtime, "2"))
        let link = try XCTUnwrap(element(runtime, "link"))
        let more = try XCTUnwrap(element(runtime, "more"))
        let copy = try XCTUnwrap(element(runtime, "copy"))
        let share = try XCTUnwrap(element(runtime, "share"))
        var indicators: [String: Element] = [:]
        row.forEachDescendant { element in
            if element.kind == .image { indicators[element.style.image] = element }
        }
        let checkbox = try XCTUnwrap(indicators["icon.chatToggleUnselected"])
        let avatar = try XCTUnwrap(indicators["peer:1"])
        func y(_ element: Element) -> CGFloat {
            element.frame.minY + (element.parent.map(y) ?? 0)
        }

        LayoutEngine(measurer: FixedMeasurer()).layout(runtime.root, in: CGSize(width: 340, height: CGFloat.infinity))
        XCTAssertEqual(y(checkbox) - y(row), 15)
        XCTAssertEqual(y(avatar) - y(row), 7)
        XCTAssertEqual(y(nextRow) - y(row), 50)
        XCTAssertEqual(y(more) - y(link), 10)
        XCTAssertEqual(copy.frame.size, CGSize(width: 131, height: 40))
        XCTAssertEqual(share.frame.size, copy.frame.size)
    }

    func testNoLinkSelectsAllEligibleChatsAndHasNoLinkActions() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("2"), peer("3", eligible: false, kind: "bot")], linkIds: nil)
        XCTAssertNil(element(runtime, "link"))
        button(runtime, destructive: false, enabled: false)
        for text in ["ShareFolder.Title.Text_other", "ShareFolder.Header.Title_other", "ShareFolder.Header.Info", "ShareFolder.DeselectAll"] {
            XCTAssertTrue(texts(runtime).contains(text), text)
        }
        try tap(runtime, "selectAll")
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([.string("1"), .string("2")]))
        XCTAssertTrue(texts(runtime).contains("ShareFolder.SelectAll"))
        button(runtime, destructive: true, enabled: false)
        try tap(runtime, "3")
        XCTAssertEqual(calls.actionArgs["ui.shake"], [[.string("3"), .bool(true)]])
        XCTAssertEqual(calls.actionArgs["ui.toast"], [[.string("ShareFolder.Status.Disallowed.Alert.Bot")]])
        try tap(runtime, "selectAll")
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([]))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertNil(calls.actionArgs["shareCloudFolder.delete"])
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.actionArgs["ui.done"]?.count, 1)
    }

    func testPeerRefreshKeepsSelectionAndDiscardRequiresConfirmation() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("2")])
        try tap(runtime, "2")
        calls.updatePeers?(peerData([peer("1"), peer("2"), peer("3")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertNotNil(element(runtime, "3"))
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([.string("2")]))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.actionArgs["ui.confirm"], [[.string("discarded"), .null, .string("ShareFolder.Discard.Text"), .string("ShareFolder.Discard.Ok")]])
        XCTAssertNil(calls.actionArgs["ui.done"])
        try calls.reply("ui.confirm", event: "discarded")
        XCTAssertEqual(calls.actionArgs["ui.done"]?.count, 1)
    }

    func testUnchangedLinkFinishesWithoutSavingOrConfirming() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1")], title: "Team invite")
        XCTAssertEqual(runtime.value(of: "modalTitle"), .string("Team invite"))
        XCTAssertNil(element(runtime, "selectAll"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["ui.done"]?.count, 1)
        XCTAssertNil(calls.actionArgs["shareCloudFolder.save"])
        XCTAssertNil(calls.actionArgs["ui.confirm"])
    }

    func testLinkControlsCopyShareAndExposeRenameAndDelete() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1")])
        try tap(runtime, "link")
        try tap(runtime, "copy")
        try tap(runtime, "share")
        try tap(runtime, "more")
        let menu = try XCTUnwrap(calls.actionArgs["ui.menu"]?.last?.last?.asList)
        XCTAssertEqual(menu, [
            .record(["id": .string("copy"), "title": .string("Context.Copy"), "icon": .string("menu_copy")]),
            .record(["id": .string("rename"), "title": .string("ShareFolder.Context.NameLink"), "icon": .string("menu_edit")]),
            .record(["separator": .bool(true)]),
            .record(["id": .string("delete"), "title": .string("ShareFolder.Context.Delete"), "icon": .string("menu_delete"), "destructive": .bool(true)]),
        ])
        try calls.reply("ui.menu", event: "linkAction", [.string("copy")])
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.copy"]?.count, 3)
        XCTAssertEqual(calls.actionArgs["ui.toast"], Array(repeating: [.string("Share.Link.Copied")], count: 3))
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.share"]?.count, 1)
        try tap(runtime, "linkMenu", menu: true)
        try calls.reply("ui.menu", event: "linkAction", [.string("delete")])
        XCTAssertEqual(calls.actionArgs["ui.confirm"]?.last?.first, .string("deleteConfirmed"))
    }

    func testRenameAndSavePreserveDraftOnFailureAndCloseOnSuccess() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("2")], title: "Original")
        try tap(runtime, "more")
        try calls.reply("ui.menu", event: "linkAction", [.string("rename")])
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.rename"], [[.string("renamed"), .string("Original")]])
        try calls.reply("shareCloudFolder.rename", event: "renamed", [.string("")])
        XCTAssertEqual(runtime.value(of: "modalTitle"), .string("ShareFolder.Title"))
        try tap(runtime, "more")
        try calls.reply("ui.menu", event: "linkAction", [.string("rename")])
        try calls.reply("shareCloudFolder.rename", event: "renamed", [.string("New name")])
        try tap(runtime, "2")
        XCTAssertEqual(runtime.value(of: "modalTitle"), .string("New name"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertTrue(runtime.handle("close"))
        let expected = [Value.string("requestFinished"), .string("New name"), .list([.string("1"), .string("2")])]
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"], [expected])
        XCTAssertNil(calls.actionArgs["ui.done"])
        button(runtime, destructive: false, enabled: false)

        try calls.reply("shareCloudFolder.save", event: "requestFinished", [.string("failed")])
        XCTAssertEqual(calls.actionArgs["ui.info"], [[.string("UnknownError")]])
        XCTAssertEqual(runtime.value(of: "draftTitle"), .string("New name"))
        button(runtime, destructive: false)
        XCTAssertTrue(runtime.handle("primary"))
        try calls.reply("shareCloudFolder.save", event: "requestFinished", [.string("cancelled")])
        XCTAssertEqual(calls.actionArgs["ui.info"]?.count, 1)
        button(runtime, destructive: false)
        XCTAssertTrue(runtime.handle("primary"))
        try calls.reply("shareCloudFolder.save", event: "requestFinished", [.string("saved")])
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"], [expected, expected, expected])
        XCTAssertEqual(calls.actionArgs["ui.done"], [[.string("saved")]])
        XCTAssertEqual(calls.actionArgs["ui.success"], [[.int(2)]])
        XCTAssertEqual(runtime.value(of: "pending"), .bool(false))
    }

    func testDeselectThenDeleteWaitsForConfirmationAndServer() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("3", eligible: false, included: false)])
        try tap(runtime, "3")
        XCTAssertEqual(calls.actionArgs["ui.toast"]?.last, [.string("ShareFolder.Status.Disallowed.Alert.NoLonger")])
        try tap(runtime, "selectAll")
        button(runtime, destructive: true)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["ui.confirm"], [[
            .string("deleteConfirmed"), .null,
            .string("ChatList.Filter.InviteLink.Delete.Confirm"), .string("ChatList.Filter.InviteLink.Delete"),
        ]])
        XCTAssertNil(calls.actionArgs["shareCloudFolder.delete"])
        try calls.reply("ui.confirm", event: "deleteConfirmed")
        button(runtime, destructive: true, enabled: false)
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.delete"], [[.string("requestFinished")]])
        XCTAssertNil(calls.actionArgs["ui.done"])
        try calls.reply("shareCloudFolder.delete", event: "requestFinished", [.string("failed")])
        XCTAssertEqual(calls.actionArgs["ui.info"], [[.string("UnknownError")]])
        XCTAssertNil(calls.actionArgs["ui.done"])
        button(runtime, destructive: true)
        XCTAssertTrue(runtime.handle("primary"))
        try calls.reply("ui.confirm", event: "deleteConfirmed")
        try calls.reply("shareCloudFolder.delete", event: "requestFinished", [.string("deleted")])
        XCTAssertEqual(calls.actionArgs["ui.done"], [[.string("deleted")]])
    }

    func testEmptyLinkStillAllowsDeletingIt() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [], linkIds: [])
        XCTAssertNotNil(element(runtime, "link"))
        for text in ["ShareFolder.Title.Text.Empty", "ShareFolder.Header.Empty.Title", "ShareFolder.Header.Empty.Info"] {
            XCTAssertTrue(texts(runtime).contains(text), text)
        }
        XCTAssertNil(element(runtime, "selectAll"))
        button(runtime, destructive: true)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["ui.confirm"]?.last?.first, .string("deleteConfirmed"))
    }

    func testIneligibleRowsShowLegacyReasonsAndAlertWithoutSelecting() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [
            peer("1"), peer("2", eligible: false, kind: "user"), peer("3", eligible: false, kind: "bot"),
            peer("4", eligible: false, kind: "channel"), peer("5", eligible: false, kind: "group"),
            peer("6", eligible: false, included: false, kind: "channel"),
        ])
        let shown = texts(runtime)
        for status in [
            "ShareFolder.Status.Allowed", "ShareFolder.Status.Disallowed.PrivateChats", "ShareFolder.Status.Disallowed.Bot",
            "ShareFolder.Status.Disallowed.Others", "ShareFolder.Status.Disallowed.NoLonger",
        ] {
            XCTAssertTrue(shown.contains(status), status)
        }
        for id in ["2", "3", "4", "5", "6"] {
            try tap(runtime, id)
        }
        XCTAssertEqual(calls.actionArgs["ui.toast"], [
            [.string("ShareFolder.Status.Disallowed.Alert.PrivateChats")], [.string("ShareFolder.Status.Disallowed.Alert.Bot")],
            [.string("ShareFolder.Status.Disallowed.Alert.Channel")], [.string("ShareFolder.Status.Disallowed.Alert.Group")],
            [.string("ShareFolder.Status.Disallowed.Alert.NoLonger")],
        ])
        XCTAssertEqual(calls.actionArgs["ui.shake"]?.count, 5)
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([]))
        button(runtime, destructive: false)
    }

    func testUnresolvedOriginalPeersDoNotTurnDoneIntoDelete() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [])
        button(runtime, destructive: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["ui.done"]?.count, 1)
        XCTAssertNil(calls.actionArgs["shareCloudFolder.delete"])
        XCTAssertNil(calls.actionArgs["ui.confirm"])
    }

    func testOriginalIneligiblePeerCanBeDeselectedButNotReselected() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1", eligible: false), peer("2")])
        button(runtime, destructive: false)
        try tap(runtime, "1")
        button(runtime, destructive: true)
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([.string("1")]))
        try tap(runtime, "1")
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([.string("1")]))
        XCTAssertEqual(calls.actionArgs["ui.shake"]?.count, 1)
    }

    func testMissingOriginalPeerIsPreservedInEditedRequest() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("2")])
        try tap(runtime, "2")
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"], [[.string("requestFinished"), .string(""), .list([.string("1"), .string("2")])]])
        try calls.reply("shareCloudFolder.save", event: "requestFinished", [.string("unresolved")])
        try calls.reply("shareCloudFolder.save", event: "unresolvedPeers", [.string("Unavailable chat")])
        XCTAssertNil(calls.actionArgs["ui.done"])
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([.string("2")]))
        XCTAssertEqual(calls.actionArgs["ui.info"], [[.string("Unavailable chat")]])
        button(runtime, destructive: false)
    }

    func testSelectedNewPeerSurvivesTemporaryDisappearanceAndPermissionLoss() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1"), peer("2")])
        try tap(runtime, "2")
        calls.updatePeers?(peerData([peer("1")]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.actionArgs["ui.confirm"]?.last?.first, .string("discarded"))
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"]?.last?.last, .list([.string("1"), .string("2")]))
        try calls.reply("shareCloudFolder.save", event: "requestFinished", [.string("failed")])
        calls.updatePeers?(peerData([peer("1"), peer("2", eligible: false)]))
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        try tap(runtime, "2")
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([]))
        try tap(runtime, "2")
        XCTAssertEqual(runtime.value(of: "selectionOverrides"), .list([]))
    }

    func testDeselectAllPreservesUnresolvedOriginalSelection() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("2"), peer("3")], linkIds: [.string("1"), .string("2"), .string("3")])
        try tap(runtime, "selectAll")
        button(runtime, destructive: false)
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"]?.last?.last, .list([.string("1")]))
        XCTAssertNil(calls.actionArgs["shareCloudFolder.delete"])
    }

    func testRenameAloneAsksToDiscardAndSavesTheNewTitle() throws {
        let calls = Calls()
        let runtime = try screen(calls, peers: [peer("1")], title: "Original")
        try tap(runtime, "more")
        try calls.reply("ui.menu", event: "linkAction", [.string("rename")])
        try calls.reply("shareCloudFolder.rename", event: "renamed", [.string("Renamed")])
        XCTAssertEqual(runtime.value(of: "modalTitle"), .string("Renamed"))
        XCTAssertTrue(runtime.handle("close"))
        XCTAssertEqual(calls.actionArgs["ui.confirm"], [[.string("discarded"), .null, .string("ShareFolder.Discard.Text"), .string("ShareFolder.Discard.Ok")]])
        XCTAssertNil(calls.actionArgs["ui.done"])
        XCTAssertTrue(runtime.handle("primary"))
        XCTAssertEqual(calls.actionArgs["shareCloudFolder.save"], [[.string("requestFinished"), .string("Renamed"), .list([.string("1")])]])
    }
}
