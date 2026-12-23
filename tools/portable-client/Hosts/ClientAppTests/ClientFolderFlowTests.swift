@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientFolderFlowTests: XCTestCase {
    private let mira = SamplePeers.id(2), tomas = SamplePeers.id(3), group = SamplePeers.id(7, Namespaces.Peer.CloudGroup), forum = ClientSample.forum.id
    private let lena = ClientSample.archived[0].id, paul = ClientSample.archived[1].id

    private func start() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("folders") { sample.shows("folder.4") }
        try sample.settle("chats") { sample.chats.contains(self.mira) }
        return sample
    }

    private func enter(_ topic: Int64, _ sample: SampleApp) throws -> ClientHistory {
        let place = PeerAndThreadId(peerId: forum, threadId: topic)
        try sample.tap(place.row)
        try sample.settle("topic \(topic)") { sample.history?.place == place && sample.history?.isLoading == false }
        return try XCTUnwrap(sample.history)
    }

    private func openForum(_ sample: SampleApp) throws {
        try sample.tap(PeerAndThreadId(peerId: forum, threadId: nil).row)
        try sample.settle("topics") { sample.place == ClientSample.forum.title && sample.shows("topic-\(self.forum.toInt64())-3") }
    }

    private func messages(_ sample: SampleApp, _ thread: Int64?) -> [Message] {
        let id = forum
        return first(sample.account.postbox.transaction { transaction in
            var found: [Message] = []
            for namespace in [Namespaces.Message.Cloud, Namespaces.Message.Local] {
                transaction.withAllMessages(peerId: id, namespace: namespace) { message in
                    if message.threadId == thread { found.append(message) }
                    return true
                }
            }
            return found
        }) ?? []
    }

    private func topic(_ sample: SampleApp, _ id: Int64) -> MessageHistoryThreadData? {
        let forum = forum
        return first(sample.account.postbox.transaction { $0.getMessageHistoryThreadInfo(peerId: forum, threadId: id)?.data.get(MessageHistoryThreadData.self) }) ?? nil
    }

    func testAFolderShowsItsOwnChatsAndALiveCount() throws {
        let sample = try start()
        XCTAssertEqual(sample.texts("folder.2").last, "3")
        XCTAssertEqual(sample.texts("folder.3").last, "1")
        XCTAssertEqual(sample.texts("folder.4").last, "3")
        try sample.tap("folder.2")
        try sample.settle("the chats of the folder") { sample.chats.count == 3 }
        XCTAssertEqual(sample.chats.first, tomas)
        XCTAssertEqual(Set(sample.chats), [tomas, group, forum])
        try sample.tap("chat-\(group.toInt64())", button: 1)
        try sample.tap("Mark As Read")
        try sample.settle("a smaller count") { sample.texts("folder.2").last == "2" }
        try sample.tap("folder.4")
        try sample.settle("only unread chats") { Set(sample.chats) == [self.tomas, self.forum] }
        try sample.tap("chat-\(forum.toInt64())", button: 1)
        try sample.tap("Mark As Read")
        try sample.settle("the forum left") { sample.chats == [self.tomas] }
        XCTAssertEqual([topic(sample, 3), topic(sample, 4)].map { $0?.incomingUnreadCount }, [0, 0])
        try sample.tap("folder.0")
        try sample.settle("all chats") { sample.chats.count > 10 }
        XCTAssertFalse(sample.chats.contains(lena))
    }

    private func sidebar() throws -> SampleApp {
        let sample = try start()
        try sample.tap("folder.2")
        try sample.settle("Work") { sample.chats.count == 3 }
        try sample.tap("folder.0", button: 1)
        try sample.tap("Edit Folders")
        try sample.tap("left")
        try sample.settle("the sidebar") { sample.shows("folders.edit") && sample.page?.value("data").fields?["sidebar"] == true }
        try sample.leave()
        return sample
    }

    func testChangingTheFolderBarKeepsTheFolderAndLiveCounts() throws {
        let sample = try sidebar()
        let saved = try XCTUnwrap(first(chatListFolderSettings(sample.account.postbox)))
        XCTAssertTrue(saved.sidebar && saved.interacted)
        XCTAssertEqual(Set(sample.chats), [tomas, group, forum])
        let work = try XCTUnwrap(sample.app.window?.accessNodes().first { $0.element.style.id == "folder.2" })
        XCTAssertEqual(work.role, .button)
        XCTAssertTrue(work.label.hasPrefix("Work\n"))
        XCTAssertEqual(work.value, sample.app.strings.localized("VoiceOver.Common.Selected"))
        XCTAssertEqual(sample.texts("folder.badge.2").last, "3")
        try sample.tap("chat-\(group.toInt64())", button: 1)
        try sample.tap("Mark As Read")
        try sample.settle("the new count") { sample.texts("folder.badge.2").last == "2" }
        try sample.tap("folder.4")
        try sample.settle("unread chats") { Set(sample.chats) == [self.tomas, self.forum] }
        XCTAssertEqual(sample.element("folder.2")?.style.accessibilityValue.asString, "")
        try sample.tap("folders.edit")
        try sample.tap("top")
        try sample.settle("the tabs") { !sample.shows("folders.edit") && sample.shows("folder.4") }
        try sample.leave()
        XCTAssertEqual(first(chatListFolderSettings(sample.account.postbox))?.sidebar, false)
        XCTAssertEqual(Set(sample.chats), [tomas, forum])
        XCTAssertEqual(sample.texts("folder.4").last, "2")
    }

    func testSidebarFollowsTheChatListAfterChoosingItInSettings() throws {
        let sample = try SampleApp(self)
        try sample.open("filters", "Chat Folders")
        try sample.tap("left")
        try sample.settle("the saved choice") { sample.page?.value("data").fields?["sidebar"] == true }
        try sample.leave()
        try sample.tap("settings-close")
        try sample.settle("the sidebar") { sample.shows("folders.edit") }
        try sample.tap("folder.2")
        try sample.settle("Work") { sample.chats.count == 3 }
        for (open, close) in [("search", "search-close"), ("contacts-open", "contacts-close")] {
            try sample.tap(open)
            try sample.settle(open) { sample.shows(close) && !sample.shows("folders") }
            try sample.tap(close)
            try sample.settle("back to Work") { sample.shows("folders.edit") && sample.chats.count == 3 }
        }
    }

    func testMovingThenRemovingTheSelectedSidebarFolder() throws {
        let sample = try sidebar()
        let bar = try XCTUnwrap(sample.app.screens["folders"])
        let (loop, row) = try XCTUnwrap(sample.element("folder.2")?.reorderableRow)
        let from = try XCTUnwrap(loop.reorderIndex(of: row))
        let last = try XCTUnwrap(sample.element("folder.4")?.reorderableRow?.row)
        let to = try XCTUnwrap(loop.reorderIndex(of: last))
        XCTAssertTrue(bar.runtime.moveRow(loop, from: from, to: to))
        bar.relayout()
        bar.runtime.performMove(loop, from: from, to: to)
        let engine = sample.app.main!.engine
        try sample.settle("moved Work") { bar.value("m").fields?["rows"]?.asList?.last?.fields?["id"] == "2" }
        XCTAssertEqual(first(engine.peers.updatedChatListFilters())?.map(\.id), [0, 3, 4, 2])
        XCTAssertEqual(bar.value("selectedElementId"), "folder.2")
        let _ = engine.peers.updateChatListFiltersInteractively { $0.filter { $0.id != 2 } }.start()
        try sample.settle("all chats") { sample.chats.contains(self.mira) && bar.value("selectedElementId") == "folder.0" }
        let _ = engine.peers.updateChatListFiltersInteractively { _ in [] }.start()
        try sample.settle("no folders") { !sample.shows("folders") && !sample.shows("folders.edit") }
    }

    func testSidebarFolderMenuOpensTheEditorFromTheKeyboard() throws {
        let sample = try sidebar()
        try sample.tap("folder.2", button: 1)
        try sample.settle("the folder menu") { sample.app.window?.hostMenu != nil }
        sample.press("down")
        sample.press("enter")
        try sample.settle("the folder editor") { sample.title == "Folder" && sample.shows("inc.\(self.forum.toInt64())") }
    }

    func testADraggedFolderKeepsItsNewPlace() throws {
        let sample = try start()
        _ = sample.app.screens["folders"]?.send("move", ["folders", 1, 3])
        try sample.settle("the new order") { sample.app.screens["folders"]?.value("tabs").asList?.compactMap { $0.fields?["id"]?.asString } == ["0", "3", "4", "2"] }
        XCTAssertEqual(first(sample.app.main!.engine.peers.updatedChatListFilters())?.map(\.id), [0, 3, 4, 2])
    }

    func testTheLastOfManyQuickSwitchesWins() throws {
        let sample = try start()
        for _ in 0 ..< 3 { for id in ["folder.2", "folder.4", "folder.0", "folder.3"] { try sample.tap(id) } }
        try sample.settle("contacts") { sample.chats.contains(self.mira) && !sample.chats.contains(self.group) && !sample.chats.contains(self.forum) }
        for _ in 0 ..< 10 { try sample.settle("the same list") { sample.chats.contains(self.mira) && !sample.chats.contains(self.group) } }
    }

    func testScrollAndSelectionComeBackWithTheList() throws {
        let sample = try start()
        sample.size.height = 700
        try sample.tap("chat-\(mira.toInt64())")
        try sample.settle("an open chat") { sample.history?.peerId == self.mira }
        let list = try XCTUnwrap(sample.app.main?.chats?.screen.scroller)
        list.scrollOffset.y = 200
        try sample.tap("folder.2")
        try sample.settle("the folder") { sample.chats.count == 3 && list.scrollOffset.y == 0 }
        XCTAssertEqual(sample.selected, "chat-\(mira.toInt64())")
        XCTAssertEqual(sample.history?.peerId, mira)
        try sample.tap("folder.0")
        try sample.settle("the old position") { sample.chats.count > 10 && list.scrollOffset.y == 200 }
    }

    func testChatsLeaveAndEnterTheArchiveFromTheirMenu() throws {
        let sample = try start()
        try sample.tap("archive")
        try sample.settle("the archive") { sample.place == "Archived Chats" && sample.chats == [self.lena, self.paul] }
        try sample.tap("place-back")
        try sample.settle("all chats") { sample.place.isEmpty && sample.chats.contains(self.mira) }
        try sample.tap("chat-\(mira.toInt64())", button: 1)
        try sample.tap("Archive")
        try sample.settle("one chat less") { !sample.chats.contains(self.mira) }
        try sample.tap("archive")
        try sample.settle("one more archived chat") { sample.chats == [self.mira, self.lena, self.paul] }
        for id in [mira, lena, paul] {
            try sample.tap("chat-\(id.toInt64())", button: 1)
            try sample.tap("Unarchive")
            try sample.settle("\(id) outside") { !sample.shows("menu") && (sample.place.isEmpty || !sample.chats.contains(id)) }
        }
        try sample.settle("all chats again") { sample.place.isEmpty && Set(sample.chats).isSuperset(of: [self.mira, self.lena, self.paul]) }
        XCTAssertFalse(sample.shows("archive"))
    }

    func testATopicHasItsOwnMessagesDraftAndReadMark() throws {
        let sample = try start()
        try openForum(sample)
        XCTAssertNil(sample.history)
        let releases = try enter(3, sample)
        XCTAssertEqual(sample.app.window?.value("chat").fields?["title"], "Releases")
        XCTAssertEqual(sample.app.window?.value("chat").fields?["status"], .string(ClientSample.forum.title))
        XCTAssertTrue(messages(sample, 3).allSatisfy { releases.message($0.id) != nil })
        XCTAssertTrue(messages(sample, 4).allSatisfy { releases.message($0.id) == nil })
        try sample.settle("read") { self.topic(sample, 3)?.incomingUnreadCount == 0 }
        XCTAssertEqual(topic(sample, 4)?.incomingUnreadCount, 2)
        sample.app.main?.composer.show(Updated_ChatTextInputState(string: "Looks sharp here too"))
        _ = sample.app.main?.handle("send", [])
        try sample.settle("the sent message") { self.messages(sample, 3).contains { $0.text == "Looks sharp here too" && releases.message($0.id) != nil } }
        XCTAssertTrue(messages(sample, nil).isEmpty)
        sample.app.main?.composer.show(Updated_ChatTextInputState(string: "Half a thought"))
        _ = sample.app.main?.handle("typing", ["Half a thought"])
        _ = try enter(5, sample)
        XCTAssertEqual(sample.app.window?.value("draft"), "")
        _ = try enter(3, sample)
        XCTAssertEqual(sample.app.window?.value("draft"), "Half a thought")
        try sample.tap("place-back")
        try sample.settle("all chats") { sample.place.isEmpty && sample.chats.contains(self.mira) }
        try sample.tap("chat-topics")
        try sample.settle("topics again") { sample.place == ClientSample.forum.title && sample.selected == PeerAndThreadId(peerId: self.forum, threadId: 3).row }
        XCTAssertFalse(sample.shows("chat-topics"))
    }

    func testAFoundMessageOpensItsTopic() throws {
        let sample = try start(), message = try XCTUnwrap(messages(sample, 4).first { !$0.text.isEmpty })
        sample.app.main?.open(forum, message: message)
        try sample.settle("the topic of the message") { sample.history?.place == PeerAndThreadId(peerId: self.forum, threadId: 4) && sample.history?.message(message.id) != nil }
        try sample.settle("the way to the topics") { sample.shows("chat-topics") }
        XCTAssertTrue(sample.place.isEmpty)
    }

    func testOnlyAClosedTopicRefusesText() throws {
        let sample = try start()
        try openForum(sample)
        _ = try enter(2, sample)
        try sample.settle("a closed topic") { sample.shows("chat-closed") }
        _ = try enter(5, sample)
        try sample.settle("an open topic") { !sample.shows("chat-closed") && sample.app.window?.value("chat").fields?["writable"] == true }
    }

    func testWhatIsDeletedWhileOpenIsLeft() throws {
        let sample = try start(), forum = forum
        try openForum(sample)
        _ = try enter(5, sample)
        try sample.tap(PeerAndThreadId(peerId: forum, threadId: 5).row, button: 1)
        XCTAssertFalse(sample.shows("Delete"))
        _ = sample.app.window?.emitted?("menuClosed", [])
        let _ = sample.app.main!.engine.peers.removeForumChannelThread(id: forum, threadId: 5).start()
        try sample.settle("a closed chat") { sample.history == nil && sample.app.window?.value("chat") == .null }
        try sample.settle("one topic less") { !sample.shows("topic-\(forum.toInt64())-5") && sample.shows("topic-\(forum.toInt64())-4") }
        let _ = sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([ClientSample.channel(11, "Layout Forum", .group(TelegramChannelGroupInfo(flags: [])))]) { $1 }
        }.start()
        try sample.settle("all chats") { sample.place.isEmpty && sample.chats.contains(self.mira) }
        try sample.tap("folder.2")
        try sample.settle("the folder") { sample.chats.count == 3 }
        let _ = sample.app.main!.engine.peers.updateChatListFiltersInteractively { $0.filter { $0.id != 2 } }.start()
        try sample.settle("all chats after the folder") { sample.chats.count > 10 && !sample.shows("folder.2") }
    }

    func testTopicsArriveInPages() throws {
        let sample = try start(), forum = forum
        let _ = first(sample.account.postbox.transaction { transaction in
            let now = Int32(Date().timeIntervalSince1970)
            for id in Int32(1000) ..< 1080 {
                let _ = transaction.addMessages([StoreMessage(id: MessageId(peerId: forum, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: Int64(id), timestamp: now - 100_000 - id,
                                                              flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: ClientSample.people[0].peer.id, text: "\(id)", attributes: [], media: [])], location: .Random)
                let data = MessageHistoryThreadData(creationDate: now, isOwnedByMe: false, author: ClientSample.people[0].peer.id, info: EngineMessageHistoryThread.Info(title: "Topic \(id)", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false,
                                                    maxIncomingReadId: id, maxKnownMessageId: id, maxOutgoingReadId: id, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                transaction.setMessageHistoryThreadInfo(peerId: forum, threadId: Int64(id), info: StoredMessageHistoryThreadInfo(data: CodableEntry(data)!, summary: StoredMessageHistoryThreadInfo.Summary(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: id)))
            }
        })
        try openForum(sample)
        let chats = try XCTUnwrap(sample.app.main?.chats)
        XCTAssertEqual(sample.rows.count, 60)
        XCTAssertTrue(chats.more())
        try sample.settle("the rest") { sample.rows.count == 85 }
        XCTAssertFalse(chats.more())
    }
}
