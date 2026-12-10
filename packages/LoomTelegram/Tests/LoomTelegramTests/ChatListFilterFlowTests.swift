import XCTest
@testable import LoomCompiler
@testable import LoomCore
import LoomTelegram

// Legacy behaviour (S-079):
// - Title "New Folder" when isNew else "Edit Folder"; done button "Create" when isNew else "Done"; new-folder lottie header
// - Name field (12 chars, custom emoji) updates the filter title and entities; marks the name as changed
// - Enable/Disable Animations toggle flips the title's enableAnimations flag; the name field plays its custom emoji in a loop when on and shows one frame when off (InputTextDataRowItem playAnimation: .loop / .framesCount(1)) (testNameFieldPlaysEmojiOnlyWithAnimationsOn)
// - Folder icon button opens ChatListFilterFolderIconController popover; picking sets the emoticon
// - Unchanged name of a new folder takes a default title by folder type (unmuted, unread, channels, groups, bots, contacts, non-contacts)
// - Add Chats (include) opens selectPeers with category items, premium/default peer limit and hidden-chats visibility; hidden only when the limit is reached and all categories are set
// - Add Chats (exclude) opens selectPeers with muted/read/archived items; exclude section hidden for shared folders
// - Peer row tap opens peer info; avatar remove button and context menu "Remove" remove the peer (category peers clear their category / exclude flag)
// - Include/exclude lists show 11 peers with Show N More / Hide toggles
// - Color swatches set the folder tag color; non-premium picking a color shows the premium toast whose Learn More opens folder tags premium; Reset color clears it
// - Color title shows a tag preview of the folder title in the chosen color
// - Invite links: loaded from getExportedChatFolderLinks (new folder starts empty); loading spinner while loading or creating
// - Share Folder validation: empty title shakes name; category includes shake + IncludeExclude toast; no peers toast Empty + shake Add; exclusions shake + toast; ignored while a link is being created
// - Share Folder: saves the filter on the server first when changed (error alert), checks premium shared-folder/invite limits, checks shareable peers, exportChatFolder, marks the folder shared, saves locally and opens the shared link screen
// - exportChatFolder errors: limitExceeded / sharedFolderLimitExceeded / tooManyChannelsInAccount premium limits, tooManyChannels inactive channels, someUserTooManyChannels alert, generic alert
// - Link row tap saves the changed filter first (row spinner, error alert) and opens the shared link screen; link updates replace or remove the row
// - Link menu Copy copies the link with "Link copied" toast; Delete asks for confirmation, removes optimistically, calls deleteChatFolderLink and restores the row with an error alert on failure
// - Done: name length 0 or over 12 shakes name; like-all-chats toast; empty folder toast + shake Add; changed filter requestUpdateChatListFilter with modal progress (error alert) then local updateChatListFiltersInteractively and back; unchanged filter saves locally and goes back
// - Back with unsaved changes asks the "Discard Changes" confirmation (legacy backInvocation → sidebarConfirmDiscard, ChatListFilterController.swift:1438-1443): on back() + data.changed (E-195), testBackAsksToDiscardOnlyWhenTheFolderChanged
// - Analytics screen settings.folders.folder

final class ChatListFilterFlowTests: XCTestCase {
    private final class Localization: LoomEnvironment {
        func localized(_ key: String) -> String { key }
    }

    private func source() throws -> String {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { root.deleteLastPathComponent() }
        return try String(contentsOf: root.appendingPathComponent("SidebarUI/Sources/SidebarUI/Loom/settings.folders.folder.loom"), encoding: .utf8)
    }

    private func peer(_ id: String, title: String? = nil, categoryName: String? = nil) -> Value {
        if let categoryName {
            return .record(["id": .string(id), "categoryName": .string(categoryName)])
        }
        return .record(["id": .string(id), "title": .string(title ?? "Peer \(id)")])
    }

    private func link(_ slug: String, title: String = "", count: Int = 2, revoked: Bool = false) -> Value {
        .record(["url": .string("https://t.me/addlist/\(slug)"), "title": .string(title), "chatCount": .int(count), "revoked": .bool(revoked)])
    }

    private func swatches() -> Value {
        .list((0..<7).map { idx in
            .record(["index": .int(idx), "hex": "#ff5500", "fill": .string("folderEditor:fill:0:\(idx)"), "ring": .string("folderEditor:ring:0:\(idx)")])
        })
    }

    private func record(
        isNew: Bool = false,
        isAllChats: Bool = false,
        isPremium: Bool = true,
        isShared: Bool = false,
        categoryMask: Int = 0,
        categoryPeers: [String: Value] = [:],
        limit: Int = 100,
        title: String = "Work",
        titleEntities: [Value] = [],
        titleRevision: Int = 0,
        nameAnimation: Bool = true,
        includePeers: [Value]? = nil,
        excludePeers: [Value] = [],
        color: Int? = nil,
        inviteLinks: [Value]? = [],
        creatingLink: Bool = false,
        linkSaving: String? = nil
    ) -> Value {
        let included = includePeers ?? [peer("101")]
        let excludedIds = excludePeers.compactMap { peer -> Value? in
            guard case let .record(fields) = peer else { return nil }
            return fields["id"]
        }
        return .record([
            "ready": .bool(true),
            "isNew": .bool(isNew),
            "isAllChats": .bool(isAllChats),
            "isPremium": .bool(isPremium),
            "isShared": .bool(isShared),
            "categoryMask": .int(categoryMask),
            "allCategoryMask": .int(31),
            "categoryPeers": .record(categoryPeers),
            "includePeerCount": .int(included.count),
            "excludePeerIds": .list(excludedIds),
            "defaultLimit": .int(limit),
            "premiumLimit": .int(limit),
            "title": isAllChats ? .null : .string(title),
            "titleEntities": .list(titleEntities),
            "titleSpans": .list([.record(["text": .string(title)])]),
            "titleRevision": .int(titleRevision),
            "nameAnimation": .bool(nameAnimation),
            "icon": .string("folderEditor:icon:0:Icon_Sidebar_Folder"),
            "includePeers": .list(included),
            "excludePeers": .list(excludePeers),
            "color": color.map { .int($0) } ?? .null,
            "colors": swatches(),
            "inviteLinks": inviteLinks.map(Value.list) ?? .null,
            "creatingLink": .bool(creatingLink),
            "linkSaving": linkSaving.map(Value.string) ?? .null,
        ])
    }

    private func make(_ value: Value, calls: @escaping (String, [Value]) -> Void, replies: @escaping (String, [Value], LoomCall) -> Void = { _, _, _ in }) throws -> (LoomRuntime, (Value) -> Void) {
        let libraries = LoomTelegramLibraries.registry()
        var push: ((Value) -> Void)?
        libraries.implementSource("folderEditor.state") { _, _, update in
            push = update
            update(value)
            return {}
        }
        for name in ["setTitle", "toggleNameAnimation", "pickIcon", "addInclude", "addExclude", "removeInclude", "removeExclude", "openPeer", "setColor", "showFolderTagsPremium", "createInviteLink", "openInviteLink", "copyLink", "deleteLink", "save"] {
            libraries.implementAction("folderEditor.\(name)") { args, call in
                calls("folderEditor.\(name)", args)
                replies("folderEditor.\(name)", args, call)
            }
        }
        for name in ["shake", "toast", "info", "alert", "confirm", "menu", "done"] {
            libraries.implementAction("ui.\(name)") { args, call in
                calls("ui.\(name)", args)
                replies("ui.\(name)", args, call)
            }
        }
        libraries.implementAction("navigate.back") { args, _ in calls("navigate.back", args) }
        let doc = try Document(data: LoomCompiler.compile(try source(), prelude: LoomPrelude.telegram, libraries: libraries, trust: .app).encoded())
        XCTAssertEqual(doc.meta["analytics"], .string("settings.folders.folder"))
        XCTAssertEqual(doc.meta["backKeyPassThrough"], .bool(true))
        XCTAssertEqual(doc.meta["swipeBackUsesDistanceThreshold"], .bool(true))
        XCTAssertEqual(doc.meta["committedSwipeBackBypassesBackHandler"], .bool(true))
        XCTAssertEqual(doc.meta["done"], .string("Navigation.Done"))
        XCTAssertEqual(doc.meta["doneState"], .string("doneBar"))
        let runtime = LoomRuntime(document: doc, environment: Localization(), lazy: false, libraries: libraries, trust: .app)
        runtime.activateSources()
        _ = runtime.flush()
        _ = runtime.handle("appear")
        _ = runtime.flush()
        return (runtime, { next in
            push?(next)
            _ = runtime.flush()
        })
    }

    private func elements(_ e: Element) -> [Element] { [e] + e.children.flatMap(elements) }

    private func tap(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id && $0.style.onTap != nil }, "no tappable \(id)")
        runtime.perform(action: try XCTUnwrap(e.style.onTap), on: e)
        _ = runtime.flush()
    }

    private func menu(_ runtime: LoomRuntime, _ id: String) throws {
        let e = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id && $0.style.onMenu != nil }, "no menu \(id)")
        runtime.perform(action: try XCTUnwrap(e.style.onMenu), on: e)
        _ = runtime.flush()
    }

    func testNewFolderHeaderDoneTitleAndNameActions() throws {
        var log: [[String]] = []
        let (runtime, push) = try make(record(isNew: true, title: ""), calls: { name, args in
            log.append([name] + args.map(\.text))
        })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "newHeader" })
        if case let .record(bar)? = runtime.value(of: "doneBar") {
            XCTAssertEqual(bar["title"], .string("ChatList.Filter.Done"))
        } else {
            return XCTFail("expected doneBar record")
        }
        try tap(runtime, "toggleNameAnimation")
        try tap(runtime, "folderIcon")
        XCTAssertEqual(log, [["folderEditor.toggleNameAnimation"], ["folderEditor.pickIcon", "folderIcon"]])

        log = []
        XCTAssertTrue(runtime.handle("input", [.string("name"), .string("Team"), .list([])]))
        _ = runtime.flush()
        XCTAssertEqual(log, [["folderEditor.setTitle", "Team", "[]"]])

        push(record(isNew: false, title: "Channels", titleRevision: 1))
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "newHeader" })
        XCTAssertEqual(runtime.value(of: "title"), .string("Channels"))
        if case let .record(bar)? = runtime.value(of: "doneBar") {
            XCTAssertEqual(bar["title"], .string("Navigation.Done"))
        } else {
            return XCTFail("expected doneBar record")
        }
    }

    func testAutomaticTitlesReplaceFieldTextAndEntitiesWithoutReportingUserEdits() throws {
        var log: [[String]] = []
        let emoji: Value = .record(["type": "customEmoji", "offset": .int(0), "length": .int(2), "fileId": "123"])
        let (runtime, push) = try make(record(isNew: true, title: "", titleEntities: [emoji]), calls: { name, args in
            log.append([name] + args.map(\.text))
        })
        for (index, title) in ["Unmuted", "Unread", "Channels", "Groups", "Bots", "Contacts", "Non-Contacts"].enumerated() {
            push(record(isNew: true, title: title, titleRevision: index + 1, nameAnimation: false))
            XCTAssertEqual(runtime.value(of: "title"), .string(title))
            XCTAssertEqual(runtime.value(of: "titleEntities"), .list([]))
            let field = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "name" && $0.kind == .textField })
            XCTAssertEqual(field.style.text, title)
            guard case let .record(options) = field.style.rich else { return XCTFail("expected rich input") }
            XCTAssertEqual(options["play"], .string("still"))
        }
        XCTAssertTrue(log.isEmpty)
    }

    func testUnrelatedUpdatesKeepCustomTitleAndEmojiEntities() throws {
        var log: [[String]] = []
        let emoji: Value = .record(["type": "customEmoji", "offset": .int(0), "length": .int(2), "fileId": "123"])
        let (runtime, push) = try make(record(title: "Channels", titleRevision: 1), calls: { name, args in
            log.append([name] + args.map(\.text))
        })
        runtime.set("title", .string("Team"))
        XCTAssertTrue(runtime.handle("input", [.string("name"), .string("Team"), .list([emoji])]))
        _ = runtime.flush()
        XCTAssertEqual(log.count, 1)
        XCTAssertEqual(log.first?.prefix(2), ["folderEditor.setTitle", "Team"])
        push(record(title: "Channels", titleRevision: 1, nameAnimation: false, includePeers: [peer("201"), peer("202")]))
        XCTAssertEqual(runtime.value(of: "title"), .string("Team"))
        XCTAssertEqual(runtime.value(of: "titleEntities"), .list([emoji]))
        let field = try XCTUnwrap(elements(runtime.root).first { $0.style.id == "name" && $0.kind == .textField })
        XCTAssertEqual(field.style.text, "Team")
        XCTAssertEqual(log.count, 1)
    }

    func testNameFieldPlaysEmojiOnlyWithAnimationsOn() throws {
        func play(_ runtime: LoomRuntime) -> Value? {
            guard let field = elements(runtime.root).first(where: { $0.style.id == "name" && $0.kind == .textField }), case let .record(options) = field.style.rich else { return nil }
            XCTAssertEqual(options["emoji"], .bool(true))
            XCTAssertEqual(options["transforms"], .bool(false))
            return options["play"]
        }
        let (runtime, push) = try make(record(nameAnimation: true), calls: { _, _ in })
        XCTAssertEqual(play(runtime), .string("loop"))
        push(record(nameAnimation: false))
        XCTAssertEqual(play(runtime), .string("still"))
    }

    func testBackAsksToDiscardOnlyWhenTheFolderChanged() throws {
        var log: [[String]] = []
        let (runtime, push) = try make(record(title: "Work"), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("back"))
        _ = runtime.flush()
        XCTAssertEqual(log, [["navigate.back"]])

        log = []
        guard case var .record(changed) = record(title: "Work 2") else { return XCTFail("expected a record") }
        changed["changed"] = .bool(true)
        push(.record(changed))
        XCTAssertTrue(runtime.handle("back"))
        _ = runtime.flush()
        XCTAssertEqual(log, [["ui.confirm", "discard", "ChatList.Filter.Discard.Header", "ChatList.Filter.Discard.Text", "ChatList.Filter.Discard.OK"]])
        XCTAssertTrue(runtime.handle("discard"))
        _ = runtime.flush()
        XCTAssertEqual(log.last, ["navigate.back"])
    }

    func testDoneValidationAndSaveFlow() throws {
        var log: [[String]] = []
        var (runtime, _) = try make(record(title: ""), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(log, [["ui.shake", "name"]])

        log = []
        (runtime, _) = try make(record(title: "1234567890123"), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(log, [["ui.shake", "name"]])

        log = []
        (runtime, _) = try make(record(categoryMask: 31, categoryPeers: ["excludeArchived": peer("3", categoryName: "excludeArchived")], title: "All", includePeers: []), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(log, [["ui.toast", "ChatList.Filter.Error.LikeChats"]])

        log = []
        (runtime, _) = try make(record(title: "Empty", includePeers: []), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertEqual(log, [["ui.toast", "ChatList.Filter.Error.Empty"], ["ui.shake", "addInclude"]])

        log = []
        (runtime, _) = try make(record(title: "Work"), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(runtime.handle("done"))
        XCTAssertTrue(runtime.handle("saved", [.string("error")]))
        XCTAssertTrue(runtime.handle("saved", [.string("ok")]))
        XCTAssertEqual(log, [["folderEditor.save", "saved"], ["ui.info", "UnknownError"], ["ui.done"]])
    }

    func testBuiltInTitlesAndStoredNames() throws {
        let (allChats, _) = try make(record(isAllChats: true, includePeers: []), calls: { _, _ in })
        XCTAssertEqual(allChats.value(of: "title"), .string("ChatList.Filter.AllChats"))

        let value = record(categoryMask: 2, categoryPeers: ["nonContacts": peer("1", categoryName: "nonContacts"), "excludeArchived": peer("3", categoryName: "excludeArchived")], title: "All Chats", includePeers: [peer("2", title: "Contacts")])
        let (runtime, _) = try make(value, calls: { _, _ in })
        XCTAssertEqual(runtime.value(of: "title"), .string("All Chats"))
        for (id, text) in [("inc.1", "ChatList.Filter.NonContacts"), ("inc.2", "Contacts"), ("exc.3", "ChatList.Filter.Archive")] {
            let row = try XCTUnwrap(elements(runtime.root).first { $0.style.id == id })
            XCTAssertEqual(row.style.accessibilityLabel, text)
            XCTAssertTrue(elements(row).contains { $0.kind == .text && $0.style.text == text })
        }
    }

    func testIncludeExcludePeersPaginationAndSharedFolder() throws {
        var log: [[String]] = []
        var menus: [Value] = []
        let manyInclude = (1 ... 13).map { peer("\($0)") }
        let manyExclude = (1 ... 12).map { peer("\(100 + $0)") }
        let (runtime, push) = try make(record(includePeers: manyInclude, excludePeers: manyExclude), calls: { name, args in
            log.append([name] + args.map(\.text))
            if name == "ui.menu" { menus.append(args[1]) }
        })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "inc.11" })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "inc.12" })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "showAllInclude" })
        try tap(runtime, "showAllInclude")
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "inc.13" })
        try tap(runtime, "showAllInclude")
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "inc.12" })

        try tap(runtime, "showAllExclude")
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "exc.112" })

        try tap(runtime, "addInclude")
        try tap(runtime, "addExclude")
        try tap(runtime, "inc.1")
        try tap(runtime, "inc.1.remove")
        try tap(runtime, "exc.101.remove")
        try menu(runtime, "inc.2")
        XCTAssertTrue(runtime.handle("peerMenuPicked", [.list([.string("include"), .string("2")])]))
        try menu(runtime, "exc.102")
        XCTAssertTrue(runtime.handle("peerMenuPicked", [.list([.string("exclude"), .string("102")])]))
        XCTAssertEqual(menus, [
            .list([.record(["title": "ChatList.Filter.Include.RemoveChat", "id": .list(["include", "2"]), "icon": "menu_delete", "destructive": .bool(true)])]),
            .list([.record(["title": "ChatList.Filter.Exclude.RemoveChat", "id": .list(["exclude", "102"])])]),
        ])

        XCTAssertEqual(log.map { $0[0] }, [
            "folderEditor.addInclude",
            "folderEditor.addExclude",
            "folderEditor.openPeer",
            "folderEditor.removeInclude",
            "folderEditor.removeExclude",
            "ui.menu",
            "folderEditor.removeInclude",
            "ui.menu",
            "folderEditor.removeExclude",
        ])

        push(record(isShared: true, includePeers: [peer("1")], excludePeers: [peer("101")]))
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "addExclude" })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "exc.101" })
    }

    func testColorPickerPremiumGateAndReset() throws {
        var log: [[String]] = []
        var (runtime, _) = try make(record(isPremium: false, color: nil), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "resetColor" })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "colorTagPreview" })
        try tap(runtime, "color.2")
        XCTAssertTrue(runtime.handle("openFolderTagsPremium"))
        XCTAssertEqual(log, [["ui.alert", "ChatList.Folder.PremiumAlert", "Alert.LearnMore", "openFolderTagsPremium"], ["folderEditor.showFolderTagsPremium"]])

        log = []
        (runtime, _) = try make(record(isPremium: true, color: 2), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "resetColor" })
        XCTAssertTrue(elements(runtime.root).contains { $0.style.id == "colorTagPreview" })
        try tap(runtime, "color.4")
        try tap(runtime, "resetColor")
        XCTAssertEqual(log, [["folderEditor.setColor", "4"], ["folderEditor.setColor", ""]])
    }

    func testInviteLinkValidationOpeningCopyingAndDeleting() throws {
        var log: [[String]] = []
        var (runtime, _) = try make(record(title: ""), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        XCTAssertEqual(log, [["ui.shake", "name"]])

        log = []
        (runtime, _) = try make(record(categoryMask: 3, categoryPeers: ["contacts": peer("1", categoryName: "contacts"), "nonContacts": peer("2", categoryName: "nonContacts")], title: "Work"), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        XCTAssertEqual(log, [["ui.shake", "inc.1"], ["ui.shake", "inc.2"], ["ui.toast", "ChatList.Filter.InviteLink.IncludeExcludeError"]])

        log = []
        (runtime, _) = try make(record(title: "Work", includePeers: []), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        XCTAssertEqual(log, [["ui.toast", "ChatList.Filter.Error.Empty"], ["ui.shake", "addInclude"]])

        log = []
        (runtime, _) = try make(record(title: "Work", excludePeers: [peer("50")]), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        XCTAssertEqual(log, [["ui.shake", "exc.50"], ["ui.toast", "ChatList.Filter.InviteLink.IncludeExcludeError"]])

        log = []
        (runtime, _) = try make(record(title: "Work", inviteLinks: [link("abc", title: "Main")]), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        try tap(runtime, "link.abc")
        XCTAssertTrue(runtime.handle("inviteError", [.string("someUserTooMany")]))
        XCTAssertTrue(runtime.handle("inviteError", [.string("generic")]))
        try menu(runtime, "link.abc")
        XCTAssertTrue(runtime.handle("linkMenu", [.list([.string("copy"), .string("https://t.me/addlist/abc")])]))
        XCTAssertTrue(runtime.handle("linkMenu", [.list([.string("delete"), .string("https://t.me/addlist/abc")])]))
        XCTAssertTrue(runtime.handle("deleteLinkConfirmed"))
        XCTAssertTrue(runtime.handle("deleteLinkResult", [.bool(false)]))

        XCTAssertEqual(log.map { $0[0] }, [
            "folderEditor.createInviteLink",
            "folderEditor.openInviteLink",
            "ui.info",
            "ui.info",
            "ui.menu",
            "ui.toast",
            "folderEditor.copyLink",
            "ui.confirm",
            "folderEditor.deleteLink",
            "ui.info",
        ])
    }

    func testLegacyGuardsArgumentsAndHiddenRows() throws {
        var log: [[String]] = []
        var (runtime, _) = try make(record(title: "Work", inviteLinks: [link("abc")], creatingLink: true), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "shareInvite")
        try tap(runtime, "link.abc")
        XCTAssertEqual(log, [])

        (runtime, _) = try make(record(categoryMask: 31, categoryPeers: ["excludeMuted": peer("3"), "excludeRead": peer("4"), "excludeArchived": peer("5")], limit: 1, excludePeers: [peer("6")]), calls: { name, args in log.append([name] + args.map(\.text)) })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "addInclude" })
        XCTAssertFalse(elements(runtime.root).contains { $0.style.id == "addExclude" })

        (runtime, _) = try make(record(isPremium: false, color: 2), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "resetColor")
        XCTAssertEqual(log, [["folderEditor.setColor", ""]])

        log = []
        let push: (Value) -> Void
        (runtime, push) = try make(record(title: "Work", includePeers: [peer("7")], excludePeers: [peer("8")], inviteLinks: [link("abc")]), calls: { name, args in log.append([name] + args.map(\.text)) })
        try tap(runtime, "inc.7")
        try tap(runtime, "inc.7.remove")
        try tap(runtime, "exc.8.remove")
        push(record(title: "Work", includePeers: [peer("7")], inviteLinks: [link("abc")]))
        try tap(runtime, "shareInvite")
        try tap(runtime, "link.abc")
        XCTAssertTrue(runtime.handle("linkMenu", [.list([.string("copy"), .string("https://t.me/addlist/abc")])]))
        XCTAssertEqual(log, [
            ["folderEditor.openPeer", "7"],
            ["folderEditor.removeInclude", "7"],
            ["folderEditor.removeExclude", "8"],
            ["folderEditor.createInviteLink", "inviteError"],
            ["folderEditor.openInviteLink", "inviteError", "https://t.me/addlist/abc"],
            ["ui.toast", "Share.Link.Copied"],
            ["folderEditor.copyLink", "https://t.me/addlist/abc"],
        ])

        log = []
        XCTAssertTrue(runtime.handle("deleteLinkConfirmed"))
        XCTAssertTrue(runtime.handle("deleteLinkResult", [.bool(true)]))
        XCTAssertEqual(log, [])
        XCTAssertTrue(runtime.handle("linkMenu", [.list([.string("delete"), .string("https://t.me/addlist/abc")])]))
        XCTAssertEqual(log.first?.first, "ui.confirm")
        XCTAssertTrue(runtime.handle("deleteLinkConfirmed"))
        XCTAssertEqual(log.last, ["folderEditor.deleteLink", "deleteLinkResult", "https://t.me/addlist/abc"])
    }
}
