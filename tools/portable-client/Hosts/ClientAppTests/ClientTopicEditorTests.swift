@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientTopicEditorTests: XCTestCase {
    private let forum = ClientSample.forum.id

    private static func key(_ id: Int64) -> String { "\(Namespaces.Media.CloudFile)_\(id)" }

    private func start() throws -> SampleApp {
        let sample = try SampleApp(self, opensSettings: false)
        try sample.settle("chats") { sample.chats.contains(self.forum) }
        try sample.tap(PeerAndThreadId(peerId: forum, threadId: nil).row)
        try sample.settle("topics") { sample.place == ClientSample.forum.title && sample.shows("topic-\(self.forum.toInt64())-3") }
        return sample
    }

    private func topic(_ sample: SampleApp, _ id: Int64) -> MessageHistoryThreadData? {
        let forum = forum
        return first(sample.account.postbox.transaction { $0.getMessageHistoryThreadInfo(peerId: forum, threadId: id)?.data.get(MessageHistoryThreadData.self) }) ?? nil
    }

    private func grid(_ sample: SampleApp) -> Screen? { sample.page?.embedded?("forumTopic:picker") }

    private func ids(_ screen: Screen?) -> [String] {
        var ids: [String] = []
        screen?.root.forEachDescendant { ids.append($0.style.id) }
        return ids
    }

    private func choose(_ item: String, _ sample: SampleApp) throws {
        try sample.settle("the icon \(item)") { self.ids(self.grid(sample)).contains { $0.hasSuffix(item) } }
        XCTAssertEqual(grid(sample)?.send("animatedTap", ["", ["id": .string(item), "placeholder": false], ""]), true)
        sample.draw(5)
    }

    private func openInfo(_ topic: Int64, _ sample: SampleApp) throws {
        let place = PeerAndThreadId(peerId: forum, threadId: topic)
        try sample.tap(place.row)
        try sample.settle("topic \(topic)") { sample.history?.place == place && sample.history?.isLoading == false }
        try sample.tap("chat-info")
        try sample.settle("its page") { sample.page?.value("person").fields?["kind"] == "topic" }
    }

    func testAnIconIsReadBackAsItWasWritten() {
        for mark in [ClientTopicMark.emoji(8902), .letter(0x6fb9f0, "Plans: 2027"), .letter(0, ""), .general] {
            XCTAssertEqual(ClientTopicMark(spec: mark.spec), mark)
            XCTAssertEqual(ClientTopicMark(name: "forumTopic:out:" + mark.spec), mark)
        }
        for spec in ["", "emoji:", "emoji:a", "letter:1", "letter:a:b", "general:1"] { XCTAssertNil(ClientTopicMark(spec: spec)) }
        XCTAssertNil(ClientTopicMark(name: "forumTopic:picker"))
    }

    func testTheMenuOfAForumOffersOnlyWhatWorks() throws {
        func names(_ peer: TelegramChannel) throws -> [String] {
            let sample = try start(), menu = try ClientForumMenu(sample.app, account: sample.account.peerId)
            menu.screen.send("composeMenu", [ClientForumMenu.facts(peer, topics: 3, account: sample.account.peerId)])
            try sample.settle("the menu") { sample.shows("menu") }
            return sample.app.window?.value("menu").asList?.compactMap { $0.fields?["title"]?.asString } ?? []
        }
        XCTAssertEqual(try names(ClientSample.forum), ["Create Topic", "Group Info", "Manage group", "Leave Group"])
        XCTAssertEqual(try names(ClientSample.forum.withUpdatedDefaultBannedRights(TelegramChatBannedRights(flags: [.banChangeInfo, .banManageTopics], untilDate: Int32.max))), ["Group Info", "Leave Group"])
    }

    func testANewTopicOpensWithItsNameAndIcon() throws {
        let sample = try start()
        try sample.tap("place-menu")
        try sample.pick("Create Topic")
        try sample.settle("the editor") { sample.title == "New Topic" }
        XCTAssertEqual(sample.app.window?.value("page").fields?["action"]?.fields?["enabled"], false)
        try sample.settle("the field of the name") { sample.page?.editing == true }
        sample.type("Road map")
        try sample.settle("the name") { sample.page?.value("name") == "Road map" }
        XCTAssertEqual(sample.page?.value("icon").fields?["kind"], "letter")
        try choose(Self.key(ClientSample.emoji), sample)
        XCTAssertEqual(sample.page?.value("icon").fields?["fileId"], .string(String(ClientSample.emoji)))
        try sample.act("Create")
        try sample.settle("the new topic") { sample.history?.place.peerId == self.forum && sample.page == nil }
        let id = try XCTUnwrap(sample.history?.place.threadId)
        XCTAssertFalse(ClientSample.topics.contains { Int64($0.id) == id })
        XCTAssertEqual(topic(sample, id)?.info.title, "Road map")
        XCTAssertEqual(topic(sample, id)?.info.icon, ClientSample.emoji)
        try sample.settle("its row") { sample.rows.first == PeerAndThreadId(peerId: self.forum, threadId: id) || sample.rows.dropFirst().first == PeerAndThreadId(peerId: self.forum, threadId: id) }
        XCTAssertEqual(sample.selected, PeerAndThreadId(peerId: forum, threadId: id).row)
    }

    func testATopicWithoutANameIsNotCreated() throws {
        let sample = try start()
        try sample.tap("place-menu")
        try sample.pick("Create Topic")
        try sample.settle("the editor") { sample.title == "New Topic" }
        sample.page?.send("done")
        sample.draw(10)
        XCTAssertEqual(sample.title, "New Topic")
        XCTAssertEqual(sample.page?.value("saving"), false)
        try sample.tap("page-close")
        try sample.settle("no page") { sample.page == nil }
        XCTAssertEqual(sample.rows.count, ClientSample.topics.count)
    }

    func testTheOwnerRenamesATopicAndTakesALetterForItsIcon() throws {
        let sample = try start()
        try openInfo(5, sample)
        XCTAssertEqual(sample.page?.value("person").fields?["title"], "Ideas")
        XCTAssertEqual(sample.page?.value("person").fields?["status"], .string("in " + ClientSample.forum.title))
        try sample.act("Edit")
        try sample.settle("the editor") { sample.title == "Edit Topic" }
        XCTAssertEqual(sample.page?.value("name"), "Ideas")
        try choose(Self.key(ClientSample.emoji + 1), sample)
        try sample.act("Done")
        try sample.settle("the icon") { self.topic(sample, 5)?.info.icon == ClientSample.emoji + 1 }
        try sample.settle("the page of the topic") { sample.page?.value("person").fields?["icon"] == .string("forumTopic:icon:emoji:\(ClientSample.emoji + 1)") }
        try sample.act("Edit")
        try sample.settle("the editor again") { sample.title == "Edit Topic" }
        try sample.tap("name")
        sample.press("end")
        sample.type(" and plans")
        try sample.settle("the longer name") { sample.page?.value("name") == "Ideas and plans" }
        try choose("-1_0", sample)
        try sample.act("Done")
        try sample.settle("the new name") { self.topic(sample, 5)?.info.title == "Ideas and plans" }
        XCTAssertNil(topic(sample, 5)?.info.icon)
        XCTAssertEqual(topic(sample, 5)?.info.iconColor, 0xcb86db)
        try sample.settle("the title of the chat") { sample.app.window?.value("chat").fields?["title"] == "Ideas and plans" }
    }

    func testAnotherSkinKeepsTheTextOfTheEditor() throws {
        let sample = try start()
        try openInfo(5, sample)
        try sample.act("Edit")
        try sample.settle("the editor") { sample.title == "Edit Topic" && sample.page?.editing == true }
        sample.press("end")
        sample.type(" and plans")
        try sample.settle("the longer name") { sample.page?.value("name") == "Ideas and plans" }
        sample.app.reloadSkin()
        sample.draw(5)
        XCTAssertEqual(sample.title, "Edit Topic")
        XCTAssertEqual(sample.page?.value("name"), "Ideas and plans")
        try sample.act("Done")
        try sample.settle("the page of the topic") { sample.page?.value("person").fields?["title"] == "Ideas and plans" }
    }

    func testThePageOfADeletedTopicCloses() throws {
        let sample = try start(), forum = forum
        try openInfo(5, sample)
        _ = first(sample.account.postbox.transaction { $0.setMessageHistoryThreadInfo(peerId: forum, threadId: 5, info: nil) })
        try sample.settle("no page") { sample.page == nil }
    }

    func testOthersCannotEditATopic() throws {
        let sample = try start()
        try openInfo(3, sample)
        sample.draw(5)
        XCTAssertEqual(sample.app.window?.value("page").fields?["action"], .null)
        XCTAssertFalse(sample.shows("leave"))
        XCTAssertFalse(sample.shows("message"))
        try sample.tap("mute")
        try sample.settle("a muted topic") { self.topic(sample, 3)?.notificationSettings.isMuted == true }
        try sample.settle("the button") { sample.page?.value("person").fields?["muted"] == true }
    }

    func testAnAdministratorHidesTheGeneralTopic() throws {
        let sample = try start(), forum = forum
        _ = first(sample.account.postbox.transaction { $0.updatePeersInternal([ClientSample.forum.withUpdatedFlags([.isForum, .isCreator])]) { $1 } })
        try openInfo(1, sample)
        try sample.act("Edit")
        try sample.settle("the switch") { sample.title == "Edit Topic" && sample.shows("hidden") }
        XCTAssertNil(grid(sample))
        try sample.tap("hidden")
        try sample.act("Done")
        try sample.settle("a hidden topic") { self.topic(sample, 1)?.isHidden == true }
        XCTAssertEqual(topic(sample, 1)?.info.title, "General")
        XCTAssertNotNil(first(sample.account.postbox.transaction { $0.getPeer(forum) }) ?? nil)
    }

    func testAnEmptyForumOffersItsOwnerATopic() throws {
        let sample = try start(), forum = forum, chats = try XCTUnwrap(sample.app.screens["chats"])
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([ClientSample.forum.withUpdatedFlags([.isForum, .isCreator])]) { $1 }
            for topic in ClientSample.topics { transaction.setMessageHistoryThreadInfo(peerId: forum, threadId: Int64(topic.id), info: nil) }
        })
        try sample.settle("an empty list") { sample.rows.isEmpty && !self.ids(chats).filter { $0 == "empty" }.isEmpty }
        chats.send("createTopic", ["empty"])
        try sample.settle("the editor") { sample.title == "New Topic" }
        chats.send("disableForum", [.string(String(forum.toInt64()))])
        try sample.settle("a plain group") { self.first(sample.account.postbox.transaction { ($0.getPeer(forum) as? TelegramChannel)?.flags.contains(.isForum) }) == false }
    }

    func testALinkNamesThePublicAddressOrTheNumberOfTheGroup() {
        XCTAssertEqual(ClientProfile.link(3, in: ClientSample.forum), "https://t.me/c/11/3")
        XCTAssertEqual(ClientProfile.link(3, in: ClientSample.forum.withUpdatedAddressName("layout_sample")), "https://t.me/layout_sample/3")
    }
}
