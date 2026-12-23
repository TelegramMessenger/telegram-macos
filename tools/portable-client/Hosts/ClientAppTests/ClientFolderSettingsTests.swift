@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientFolderSettingsTests: XCTestCase {
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), group = SamplePeers.id(7, Namespaces.Peer.CloudGroup), forum = ClientSample.forum.id
    private let list = "Chat Folders"

    private func start() throws -> SampleApp {
        let sample = try SampleApp(self)
        try sample.open("filters", list)
        try sample.settle("the folders") { sample.shows("add") && sample.page?.count("data") != nil && !self.rows(sample).isEmpty }
        return sample
    }

    private func rows(_ sample: SampleApp) -> [String] { sample.page?.value("data").fields?["filters"]?.asList?.compactMap { $0.fields?["title"]?.asString } ?? [] }

    private func tabs(_ sample: SampleApp) -> [String] { sample.app.screens["folders"]?.value("tabs").asList?.compactMap { $0.fields?["id"]?.asString } ?? [] }

    private func filters(_ sample: SampleApp) -> [ChatListFilter] { first(sample.app.main!.engine.peers.updatedChatListFilters()) ?? [] }

    private func folder(_ sample: SampleApp, _ title: String) -> (id: Int32, emoticon: String?, data: ChatListFilterData)? {
        filters(sample).compactMap { filter in
            guard case let .filter(id, named, emoticon, data) = filter, named.text == title else { return nil }
            return (id, emoticon, data)
        }.first
    }

    private func rename(_ sample: SampleApp, _ title: String) throws {
        try sample.settle("the name") { sample.page?.focus(on: "name", selectAll: true) == true }
        sample.type(title)
        sample.draw(2)
    }

    private func find(_ sample: SampleApp, _ title: String, _ id: PeerId) throws {
        try sample.settle("the search field") { sample.app.screens["modal"]?.focus(on: "search") == true }
        sample.type(title)
        try sample.settle("only \(title)") {
            sample.app.screens["modal"]?.value("list").fields?["items"]?.asList?.compactMap { $0.fields?["id"]?.asString }.filter { $0.hasPrefix("peer:") } == ["peer:\(id.toInt64())"]
        }
        try sample.tap(title)
    }

    private func edit(_ sample: SampleApp, _ id: Int32) throws {
        try sample.open("\(id)", "Folder")
        try sample.settle("the editor") { sample.page?.value("data").fields?["ready"] == true }
    }

    func testAFolderIsCreatedChangedAndDeleted() throws {
        let sample = try start()
        XCTAssertEqual(rows(sample).count, 3)
        try sample.open("add", "Create Folder")
        try rename(sample, "Design")
        try sample.sheet("addInclude", "Add Chats", close: "modal-primary") {
            try sample.tap("Contacts")
            try find(sample, "Tomas Berg", tomas)
        }
        try sample.settle("the included person") { sample.shows("inc.\(self.tomas.toInt64())") }
        try sample.sheet("addInclude", "Add Chats", close: "modal-primary") {
            try find(sample, "Design Review", group)
        }
        try sample.settle("the included chats") { sample.shows("inc.\(self.group.toInt64())") }
        try sample.sheet("addExclude", "Add Chats", close: "modal-primary") {
            try sample.tap("Muted")
            try find(sample, "Mira Lindqvist", mira)
        }
        try sample.settle("the excluded chats") { sample.shows("exc.\(self.mira.toInt64())") }
        try sample.act("Create")
        try sample.settle("the list") { sample.title == self.list && self.rows(sample).last == "Design" }
        var made = try XCTUnwrap(folder(sample, "Design"))
        XCTAssertEqual(made.data.categories, [.contacts])
        XCTAssertEqual(Set(made.data.includePeers.peers), [group, tomas])
        XCTAssertEqual(made.data.excludePeers, [mira])
        XCTAssertEqual([made.data.excludeMuted, made.data.excludeRead, made.data.excludeArchived], [true, false, false])
        try sample.settle("a tab") { self.tabs(sample).contains("\(made.id)") }

        try edit(sample, made.id)
        try rename(sample, "Drafts")
        try sample.tap("inc.\(group.toInt64()).remove")
        try sample.settle("one chat less") { !sample.shows("inc.\(self.group.toInt64())") }
        try sample.act("Done")
        try sample.settle("the new name") { sample.title == self.list && self.rows(sample).last == "Drafts" }
        made = try XCTUnwrap(folder(sample, "Drafts"))
        XCTAssertEqual(made.data.includePeers.peers, [tomas])

        try sample.tap("\(made.id)", button: 1)
        try sample.tap("Delete")
        try sample.tap("dialog-ok")
        try sample.settle("three folders") { self.rows(sample).count == 3 && !self.tabs(sample).contains("\(made.id)") }
        XCTAssertNil(folder(sample, "Drafts"))
    }

    func testChangesAreLostOnlyAfterAQuestion() throws {
        let sample = try start()
        try edit(sample, 2)
        try sample.back(list)
        try edit(sample, 2)
        try rename(sample, "Other")
        try sample.tap("page-close")
        try sample.settle("the question") { sample.dialog == "Are you sure you want to discard all changes?" }
        try sample.tap("dialog-cancel")
        XCTAssertEqual(sample.title, "Folder")
        try sample.tap("page-close")
        try sample.tap("dialog-ok")
        try sample.settle("the list") { sample.title == self.list }
        XCTAssertNotNil(folder(sample, "Work"))
        XCTAssertNil(folder(sample, "Other"))
    }

    func testAnEmptyFolderIsNotSaved() throws {
        let sample = try start()
        try sample.open("add", "Create Folder")
        try rename(sample, "Nothing")
        try sample.act("Create")
        sample.draw(10)
        XCTAssertEqual(sample.title, "Create Folder")
        XCTAssertNil(folder(sample, "Nothing"))
    }

    func testAFolderHasAnIcon() throws {
        let sample = try start()
        try edit(sample, 2)
        try sample.tap("folderIcon")
        try sample.tap("icon:5")
        try sample.settle("the new icon") { sample.sheet.isEmpty && sample.page?.value("data").fields?["icon"]?.asString == "theme:Icon_Sidebar_Home:grayIcon" }
        try sample.act("Done")
        try sample.settle("the list") { sample.title == self.list }
        XCTAssertEqual(folder(sample, "Work")?.emoticon, "🏡")
    }

    func testSuggestedFoldersAreAddedAndMoved() throws {
        let sample = try start()
        let stored = #"{"isSeen": 1, "filters": [{"title": "News", "description": "All channels", "categories": 8, "excludeMuted": 0, "excludeRead": 0, "excludeArchived": 0, "includePeers": [], "pinnedPeers": [], "excludePeers": []}]}"#
        let suggested = try JSONDecoder().decode(ChatListFiltersFeaturedState.self, from: Data(stored.utf8))
        let _ = sample.account.postbox.transaction { $0.updatePreferencesEntry(key: PreferencesKeys.chatListFiltersFeaturedState) { _ in PreferencesEntry(suggested) } }.start()
        try sample.tap("recommended.0")
        try sample.settle("the new folder") { self.rows(sample).last == "News" && !sample.shows("recommended.0") }
        XCTAssertEqual(folder(sample, "News")?.data.categories, [.channels])
        _ = sample.page?.send("reordered", [3, 0])
        try sample.settle("the new order") { self.rows(sample).first == "News" }
        XCTAssertEqual(filters(sample).first?.id, folder(sample, "News")?.id)
    }

    func testTooManyFoldersAreRefused() throws {
        let sample = try start()
        let own = sample.account.peerId
        var limits = AppConfiguration.defaultValue
        limits.data = ["dialog_filters_limit_default": 3.0, "dialog_filters_limit_premium": 4.0]
        let configuration = limits
        let _ = sample.account.postbox.transaction { transaction in
            transaction.updatePreferencesEntry(key: PreferencesKeys.appConfiguration) { _ in PreferencesEntry(configuration) }
            transaction.updatePeersInternal([SamplePeers.user(own.id._internalGetInt64Value())]) { $1 }
        }.start()
        try sample.settle("the limits") { sample.page?.value("limits").fields?["premium"] == false && sample.page?.value("limits").fields?["max"]?.fields?["folders"] == 4 }
        try sample.tap("add")
        try sample.settle("the limit") { sample.dialog.hasPrefix("You have reached the limit of 3 folders.") }
        try sample.tap("dialog-ok")
        XCTAssertEqual(sample.title, list)
        let _ = sample.app.main!.engine.peers.updateChatListFiltersInteractively { filters in filters + filters.suffix(1).map { filter in
            guard case let .filter(_, title, emoticon, data) = filter else { return filter }
            return .filter(id: 9, title: title, emoticon: emoticon, data: data)
        } }.start()
        try sample.settle("no way to add one more") { self.rows(sample).count == 4 && !sample.shows("add") }
    }

    func testTheTabOfAFolderHasAMenu() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.tap("folder.2", button: 1)
        try sample.sheet("Add Chats", "Add Chats", close: "modal-primary") { try sample.tap("Mira Lindqvist") }
        try sample.settle("the added chat") { self.folder(sample, "Work")?.data.includePeers.peers.contains(self.mira) == true }
        XCTAssertEqual(folder(sample, "Work")?.data.includePeers.pinnedPeers, [tomas])
        try sample.tap("folder.2", button: 1)
        try sample.tap("Edit Folder")
        try sample.settle("the editor") { sample.title == "Folder" && sample.shows("inc.\(self.forum.toInt64())") }
        try sample.leave()
        try sample.tap("folder.2", button: 1)
        try sample.tap("Delete")
        try sample.tap("dialog-ok")
        try sample.settle("two folders") { !sample.shows("folder.2") }
        try sample.tap("folder.0", button: 1)
        try sample.tap("Edit Folders")
        try sample.settle("the list") { sample.title == self.list }
    }

    private func modal(_ sample: SampleApp, _ name: String) -> Value { sample.app.screens["modal"]?.value(name) ?? .null }

    private func primary(_ sample: SampleApp) -> String { sample.app.window?.value("modal").fields?["button"]?.asString ?? "" }

    private func links(_ sample: SampleApp) -> [[String]] {
        sample.page?.value("data").fields?["inviteLinks"]?.asList?.map { [$0.fields?["title"]?.asString ?? "", "\($0.fields?["chatCount"]?.asInt ?? 0)"] } ?? []
    }

    private func isMember(_ sample: SampleApp, _ peer: Peer) -> Bool {
        let stored = first(sample.account.postbox.transaction { $0.getPeer(peer.id) }) ?? nil
        return (stored as? TelegramChannel)?.participationStatus == .member
    }

    func testAFolderIsSharedByALink() throws {
        let sample = try start(), club = ClientSampleChannels.club.id, mira = mira
        let _ = sample.app.main!.engine.peers.updateChatListFiltersInteractively { filters in
            var included = ChatListFilterIncludePeers()
            included.setPeers([club, mira])
            let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [], color: nil)
            return filters + [.filter(id: 9, title: ChatFolderTitle(text: "Club", entities: [], enableAnimations: true), emoticon: nil, data: data)]
        }.start()
        try edit(sample, 9)
        try sample.tap("shareInvite")
        try sample.settle("the new link") { sample.sheet == "Share Folder" && self.modal(sample, "data").fields?["ready"] == true && self.primary(sample) == "Done" }
        XCTAssertEqual(modal(sample, "link").fields?["url"], "https://t.me/addlist/sample-1")
        try sample.tap("more")
        try sample.pick("Name Link")
        try sample.settle("the name") { sample.sheet == "Name Link" && sample.app.screens["modal"]?.focus(on: "text", selectAll: true) == true }
        sample.type("Team")
        try sample.tap("modal-primary")
        try sample.settle("the named link") { sample.sheet == "Team" }
        try sample.tap("modal-primary")
        try sample.settle("the saved link") { sample.sheet.isEmpty && self.links(sample) == [["Team", "1"]] }

        try sample.tap("link.sample-1")
        try sample.settle("the link") { sample.sheet == "Team" && self.modal(sample, "data").fields?["ready"] == true }
        try sample.tap("\(club.toInt64())")
        try sample.settle("no chats") { self.primary(sample) == "Delete" }
        try sample.tap("modal-close")
        try sample.settle("the question") { !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("the editor") { sample.sheet.isEmpty }
        XCTAssertEqual(links(sample).count, 1)
        try sample.tap("link.sample-1", button: 1)
        try sample.pick("Delete")
        try sample.tap("dialog-ok")
        try sample.settle("no links") { self.links(sample).isEmpty }
    }

    func testAFolderIsAddedByItsLinkAndLeft() throws {
        let sample = try SampleApp(self, opensSettings: false), trail = ClientSampleFolderLinks.trail, harbour = ClientSampleFolderLinks.harbour
        func visit(_ slug: String, _ button: String) throws {
            sample.app.visit("https://t.me/addlist/" + slug)
            try sample.settle(button) { sample.sheet == "Add Folder" && self.primary(sample) == button }
        }
        try visit("sample-weekend", "Add Folder")
        try sample.tap("\(harbour.id.toInt64())")
        try sample.tap("modal-primary")
        try sample.settle("the added folder") { sample.sheet.isEmpty && !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        XCTAssertEqual(folder(sample, "Weekend")?.data.includePeers.peers.contains(trail.id), true)
        XCTAssertEqual([trail, harbour].map { isMember(sample, $0) }, [true, false])
        try sample.settle("its chats") { sample.chats.contains(trail.id) && !sample.chats.contains(self.mira) }

        try visit("sample-weekend", "Join Chats")
        try sample.tap("modal-primary")
        try sample.settle("the other chat") { sample.sheet.isEmpty && !sample.dialog.isEmpty }
        try sample.tap("dialog-ok")
        XCTAssertTrue(isMember(sample, harbour))
        try visit("sample-weekend", "OK")
        try sample.tap("modal-primary")
        try sample.settle("nothing to add") { sample.sheet.isEmpty }

        let id = try XCTUnwrap(folder(sample, "Weekend")?.id)
        try sample.tap("folder.\(id)", button: 1)
        try sample.pick("Delete")
        try sample.settle("the chats to leave") { sample.sheet == "Remove Folder" && self.primary(sample) == "Remove Folder and Chats" }
        try sample.tap("\(harbour.id.toInt64())")
        try sample.tap("modal-primary")
        try sample.settle("no folder") { sample.sheet.isEmpty && self.folder(sample, "Weekend") == nil }
        XCTAssertEqual([trail, harbour].map { isMember(sample, $0) }, [false, true])
    }

    func testAFolderThatCannotBeAddedTellsWhy() throws {
        let sample = try SampleApp(self, ["tg://addlist?slug=expired"], opensSettings: false)
        try sample.settle("the notice") { sample.dialog == "The folder link has expired" }
        try sample.tap("dialog-ok")
        sample.app.visit("tg://addlist?slug=sample-crowded")
        try sample.settle("the folder") { sample.sheet == "Add Folder" && self.primary(sample) == "Add Folder" }
        try sample.tap("modal-primary")
        try sample.settle("the limit") { sample.dialog.hasPrefix("You can only add ") }
        try sample.tap("dialog-ok")
        XCTAssertEqual(sample.sheet, "Add Folder")
        XCTAssertNil(folder(sample, "Weekend"))
        try sample.tap("modal-close")
        try sample.settle("the chats") { sample.sheet.isEmpty }
    }

    func testAddedChatsKeepTheirOrderAndTheLimit() throws {
        var included = ChatListFilterIncludePeers()
        included.setPeers([tomas, group])
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: [], excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: included, excludePeers: [mira], color: nil)
        let filter = ChatListFilter.filter(id: 2, title: ChatFolderTitle(text: "", entities: [], enableAnimations: true), emoticon: nil, data: data)
        guard case let .filter(_, _, _, updated) = ClientFolderSettings.including([forum, mira, group, tomas], in: filter, limit: 3) else { return XCTFail("no folder") }
        XCTAssertEqual(updated.includePeers.peers, [tomas, group, forum])
        XCTAssertEqual(updated.excludePeers, [mira])
        XCTAssertEqual(ClientFolderSettings.including([mira], in: .allChats, limit: 3), .allChats)
    }

    func testOnlyCustomEmojiOnASymbolIsKeptInATitle() {
        let entity = MessageTextEntity(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 7)), records = ClientFolderTitle.records([entity, MessageTextEntity(range: 3 ..< 5, type: .Bold)])
        XCTAssertEqual(ClientFolderTitle.entities("💎 Friends", records), [entity])
        XCTAssertEqual(ClientFolderTitle.entities("Friends", records), [])
        XCTAssertEqual(ClientFolderTitle.entities("💎 Friends", .null), [])
    }
}
