@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import SwiftSignalKit
import TelegramCore
import XCTest

final class ClientSelectionTests: XCTestCase {
    private let me = SamplePeers.id(1), now: Int32 = 2_000_000_000, day: Int32 = 86_400
    private let robin = ClientSample.user(42, "Robin Fisher").peer

    private func message(_ chat: Peer, by author: Peer, _ media: [Media] = [], _ attributes: [MessageAttribute] = [], age: Int32 = 60) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>()
        for one in [chat, author] { peers[one.id] = one }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: now - age,
                       flags: author.id == me ? [] : [.Incoming], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: attributes, media: media, peers: peers,
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func channel(_ info: TelegramChannelInfo, _ flags: TelegramChannelFlags = [], _ rights: TelegramChatAdminRightsFlags? = nil) -> TelegramChannel {
        TelegramChannel(id: SamplePeers.id(900, Namespaces.Peer.CloudChannel), accessHash: .personal(1), title: "Reviews", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: info, flags: flags, restrictionInfo: nil,
                        adminRights: rights.map { TelegramChatAdminRights(rights: $0) }, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                        profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private let talk = TelegramChannelInfo.group(TelegramChannelGroupInfo(flags: [])), news = TelegramChannelInfo.broadcast(TelegramChannelBroadcastInfo(flags: []))

    private func file(_ attributes: [TelegramMediaFileAttribute]) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                          mimeType: "", size: nil, attributes: attributes, alternativeRepresentations: [])
    }

    func testOnlyMessagesWithContentCanBeSelected() {
        let ada = SamplePeers.user(2), photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let secret = TelegramSecretChat(id: SamplePeers.id(5, Namespaces.Peer.SecretChat), creationDate: 0, regularPeerId: ada.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let size = PixelDimensions(width: 10, height: 10), timer = AutoclearTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil), story = StoryId(peerId: ada.id, id: 1)
        func video(_ flags: TelegramMediaVideoFlags) -> TelegramMediaFile { file([.Video(duration: 1, size: size, flags: flags, preloadSize: nil, coverTime: nil, videoCodec: nil)]) }
        func takes(_ media: Media?, _ attributes: [MessageAttribute] = [], in chat: Peer? = nil) -> Bool { ClientSelection.takes(message(chat ?? ada, by: ada, media.map { [$0] } ?? [], attributes)) }
        XCTAssertTrue(takes(nil))
        XCTAssertTrue(takes(photo))
        XCTAssertTrue(takes(TelegramMediaStory(storyId: story, isMention: false)))
        XCTAssertFalse(takes(TelegramMediaStory(storyId: story, isMention: true)))
        XCTAssertFalse(takes(TelegramMediaAction(action: .pinnedMessageUpdated)))
        XCTAssertTrue(takes(TelegramMediaAction(action: .phoneCall(callId: 1, discardReason: nil, duration: 5, isVideo: false))))
        XCTAssertFalse(takes(TelegramMediaExpiredContent(data: .image)))
        XCTAssertFalse(takes(photo, [timer]))
        XCTAssertFalse(takes(video([]), [timer]))
        XCTAssertTrue(takes(video(.instantRoundVideo), [timer]))
        XCTAssertTrue(takes(photo, [timer], in: secret))
    }

    func testDeletingFollowsTheRightsInTheChat() {
        let own = SamplePeers.user(1), ada = SamplePeers.user(2)
        func allows(_ chat: Peer, by authors: Peer..., with attributes: [MessageAttribute] = []) -> Bool { ClientDeletion.allows(authors.map { message(chat, by: $0, [], attributes) }, account: me) }
        XCTAssertTrue(allows(ada, by: ada, own))
        XCTAssertTrue(allows(SamplePeers.group(7, members: 3), by: ada, own))
        XCTAssertTrue(allows(channel(talk), by: own))
        XCTAssertFalse(allows(channel(talk), by: own, ada))
        XCTAssertTrue(allows(channel(talk, [], .canDeleteMessages), by: own, ada))
        XCTAssertTrue(allows(channel(talk, .isCreator), by: ada))
        XCTAssertFalse(allows(channel(news), by: own))
        XCTAssertTrue(allows(channel(news, [], .canPostMessages), by: own))
        XCTAssertFalse(allows(channel(news, [], .canPostMessages), by: own, ada))
        XCTAssertTrue(allows(channel(news, [], .canDeleteMessages), by: ada))
        let ad = AdMessageAttribute(opaqueId: Data(), messageType: .sponsored, url: "", buttonText: "", sponsorInfo: nil, additionalInfo: nil, canReport: false, hasContentMedia: false, minDisplayDuration: nil, maxDisplayDuration: nil)
        XCTAssertFalse(allows(ada, by: ada, with: [ad]))
        XCTAssertFalse(allows(ada))
    }

    func testForEveryoneIsOfferedOnlyWhereItWorks() {
        let own = SamplePeers.user(1), ada = SamplePeers.user(2), group = SamplePeers.group(7, members: 3), dice = TelegramMediaDice(emoji: "🎲")
        let led = TelegramGroup(id: group.id, title: "", photo: [], participantCount: 3, role: .admin(TelegramChatAdminRights(rights: []), rank: nil), membership: .Member, flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 1)
        func made(_ messages: [Message], open: Bool) -> ClientDeletion {
            let limits = EngineConfiguration.Limits(maxGroupMemberCount: 200, maxSupergroupMemberCount: 200, maxMessageForwardBatchSize: 50, maxRecentStickerCount: 20, maxMessageEditingInterval: 2 * day, canRemoveIncomingMessagesInPrivateChats: open,
                                                     maxMessageRevokeInterval: 2 * day, maxMessageRevokeIntervalInPrivateChats: 2 * day)
            return ClientDeletion(messages, account: me, limits: limits, now: now)
        }
        func shared(_ chat: Peer, by author: Peer, _ media: [Media] = [], age: Int32 = 60, open: Bool = false) -> Bool { made([message(chat, by: author, media, age: age)], open: open).isShared }
        XCTAssertTrue(shared(ada, by: own))
        XCTAssertFalse(shared(ada, by: own, age: 3 * day))
        XCTAssertFalse(shared(ada, by: ada))
        XCTAssertTrue(shared(ada, by: ada, age: 900 * day, open: true))
        XCTAssertFalse(shared(ada, by: own, [dice], open: true))
        XCTAssertTrue(shared(ada, by: own, [dice], age: 2 * day, open: true))
        XCTAssertFalse(shared(SamplePeers.user(3, isBot: true), by: own, open: true))
        XCTAssertFalse(shared(own, by: own, open: true))
        XCTAssertFalse(shared(SamplePeers.user(1_271_266_957), by: own, open: true))
        XCTAssertTrue(shared(group, by: own, open: true))
        XCTAssertFalse(shared(group, by: ada, open: true))
        XCTAssertFalse(shared(group, by: own, age: 3 * day))
        XCTAssertTrue(shared(led, by: ada, age: 3 * day))
        XCTAssertFalse(made([message(ada, by: own), message(ada, by: ada)], open: false).isShared)
        let post = made([message(channel(talk), by: own)], open: true)
        XCTAssertTrue(post.isForced)
        XCTAssertFalse(post.isShared)
        XCTAssertFalse(made([message(ada, by: own)], open: true).isForced)
    }

    private func line(_ id: Int32, _ text: String, own: Bool = false, in chat: PeerId, media: [Media] = [], group: Int64? = nil, protected: Bool = false) -> StoreMessage {
        let flags: StoreMessageFlags = own ? [] : protected ? [.Incoming, .CopyProtected] : [.Incoming]
        return StoreMessage(id: MessageId(peerId: chat, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: group, threadId: nil, timestamp: Int32(Date().timeIntervalSince1970) - 600 + id,
                     flags: flags, tags: ClientSampleChannels.tags(media), globalTags: [], localTags: [], forwardInfo: nil, authorId: own ? me : robin.id, text: text, attributes: [], media: media)
    }

    private func open(_ chat: Peer? = nil, protected: Bool = false) throws -> (sample: SampleApp, ids: [MessageId]) {
        let sample = try SampleApp(self, opensSettings: false), chat = chat ?? robin, robin = robin
        let lines = [line(1, "One", in: chat.id), line(2, "Two", own: true, in: chat.id), line(3, "", in: chat.id, media: [TelegramMediaAction(action: .historyCleared)]), line(4, "Three", in: chat.id, protected: protected), line(5, "Four", in: chat.id)]
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([robin, chat]) { $1 }
            ClientSample.keep(lines, in: chat.id, last: 5, transaction)
        })
        try enter(sample, chat.id, "Three")
        return (sample, [1, 2, 4].map { MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: $0) })
    }

    private func enter(_ sample: SampleApp, _ chat: PeerId, _ text: String) throws {
        try sample.settle("the chats") { sample.app.screens["chats"] != nil }
        try XCTUnwrap(sample.app.screens["chats"]).send("open", [.string("chat-\(chat.toInt64())")])
        try sample.settle(text) { sample.shows(text) }
    }

    private func start(_ sample: SampleApp) throws {
        try sample.tap("chat-menu")
        try sample.pick("Edit")
        try sample.settle("the bar") { sample.shows("Select messages") && sample.app.window?.value("menu") == .null }
        sample.draw(5)
    }

    private func escape(_ sample: SampleApp) throws {
        Desktop.screen = sample.app.window
        defer { Desktop.screen = nil }
        key(0, UInt32(try XCTUnwrap(Screen.keys.firstIndex(of: "escape"))), 0)
        sample.draw()
    }

    private func dialog(_ sample: SampleApp, _ name: String) -> String { sample.app.window?.value("dialog").fields?[name]?.asString ?? "" }

    private func marks(_ sample: SampleApp, _ id: MessageId) -> [String: Value] {
        guard let key = sample.history?.message(id)?.stableId else { return [:] }
        return sample.app.screens["history"]?.value("ix").fields?[String(key)]?.fields ?? [:]
    }

    private func isMarked(_ sample: SampleApp, _ id: MessageId) -> Bool? { marks(sample, id)["ck"]?.fields?["s"].map(\.isTruthy) }

    private func removed(_ sample: SampleApp, _ chat: PeerId) -> [String] {
        first(sample.account.postbox.transaction { transaction -> [String] in
            var found: [String] = []
            transaction.operationLogEnumerateEntries(peerId: chat, tag: OperationLogTags.CloudChatRemoveMessages) { entry in
                if let made = entry.contents as? CloudChatRemoveMessagesOperation { found.append("\(made.messageIds.map(\.id).sorted()) \(made.type)") }
                return true
            }
            return found
        }) ?? []
    }

    func testClicksCountAndTheLastOneEndsTheSelection() throws {
        let (sample, ids) = try open()
        sample.type("Later")
        try start(sample)
        XCTAssertFalse(sample.shows("composer"))
        XCTAssertFalse(sample.shows("chat-menu"))
        XCTAssertEqual(ids.map { isMarked(sample, $0) }, [false, false, false])
        try sample.tap("One")
        try sample.settle("one message") { sample.shows("1 messages selected") }
        XCTAssertEqual(ids.map { isMarked(sample, $0) }, [true, false, false])
        try sample.tap("Two")
        try sample.settle("two messages") { sample.shows("2 messages selected") }
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[1]])
        try sample.tap("One")
        try sample.settle("one message") { sample.shows("1 messages selected") }
        try sample.tap("Two")
        try sample.settle("the composer") { sample.shows("composer") }
        XCTAssertNil(sample.app.main?.selection)
        XCTAssertEqual(sample.app.window?.value("draft"), .string("Later"))
        try sample.settle("no marks") { ids.allSatisfy { self.isMarked(sample, $0) == nil && self.marks(sample, $0)["dx"] == nil } }
    }

    func testTheMenuOfAMessageStartsWithItAndServiceLinesStayOut() throws {
        let (sample, ids) = try open()
        try sample.tap("Two", button: 1)
        try sample.pick("Select")
        try sample.settle("one message") { sample.shows("1 messages selected") }
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1]])
        let service = try XCTUnwrap(sample.history?.message(MessageId(peerId: robin.id, namespace: Namespaces.Message.Cloud, id: 3)))
        XCTAssertNil(isMarked(sample, service.id))
        try sample.tap(XCTUnwrap(sample.history?.labels.service(service)))
        try sample.tap("One", button: 1)
        sample.draw(5)
        XCTAssertEqual(sample.app.window?.value("menu"), .null)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1]])
        XCTAssertEqual(marks(sample, ids[0])["dx"]?.asDouble, 0)
        XCTAssertEqual(marks(sample, ids[1])["dx"]?.asDouble, -32)
    }

    private func spot(_ sample: SampleApp, _ name: String) throws -> CGPoint {
        let area = try XCTUnwrap(sample.area(name), name)
        return CGPoint(x: area.midX, y: area.midY)
    }

    private func hold(_ sample: SampleApp, _ point: CGPoint, modifiers: UInt32 = 0) { sample.app.window?.down(point, button: 0, clicks: 1, modifiers: modifiers) }

    private func move(_ sample: SampleApp, _ point: CGPoint) {
        sample.app.window?.move(point, held: true)
        sample.draw()
    }

    private func release(_ sample: SampleApp, _ point: CGPoint, modifiers: UInt32 = 0) {
        sample.app.window?.up(point, button: 0, clicks: 1, modifiers: modifiers)
        sample.draw()
    }

    private func shiftTap(_ sample: SampleApp, _ name: String) throws {
        let point = try spot(sample, name)
        hold(sample, point, modifiers: 1)
        release(sample, point, modifiers: 1)
    }

    func testDraggingTakesWhatItPassesAndGivesItBack() throws {
        let (sample, ids) = try open()
        try start(sample)
        let one = try spot(sample, "One"), two = try spot(sample, "Two"), three = try spot(sample, "Three")
        hold(sample, one)
        move(sample, CGPoint(x: one.x + 3, y: one.y + 2))
        XCTAssertEqual(sample.app.main?.selection?.ids, [])
        move(sample, three)
        XCTAssertEqual(sample.app.main?.selection?.ids, Set(ids))
        move(sample, two)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[1]])
        release(sample, two)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[1]])
        hold(sample, two)
        move(sample, one)
        XCTAssertEqual(sample.app.main?.selection?.ids, [])
        move(sample, two)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0]])
        move(sample, one)
        XCTAssertFalse(sample.shows("composer"))
        release(sample, one)
        try sample.settle("the composer") { sample.shows("composer") }
        XCTAssertNil(sample.app.main?.selection)
    }

    func testDraggingBeyondTheEdgeScrolls() throws {
        let sample = try SampleApp(self, opensSettings: false), robin = robin, lines = (1 ... 200).map { line($0, "Line \($0)", in: robin.id) }
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([robin]) { $1 }
            ClientSample.keep(lines, in: robin.id, last: 200, transaction)
        })
        try enter(sample, robin.id, "Line 200")
        try start(sample)
        let list = try XCTUnwrap(sample.app.screens["history"]?.scroller), area = try XCTUnwrap(sample.area("selection-area")), start = try spot(sample, "Line 199"), from = list.scrollOffset.y
        hold(sample, start)
        move(sample, CGPoint(x: start.x, y: area.minY + 4))
        let seen = try XCTUnwrap(sample.app.main?.selection?.ids)
        XCTAssertEqual(list.scrollOffset.y, from)
        move(sample, CGPoint(x: start.x, y: area.minY - 200))
        XCTAssertEqual(list.scrollOffset.y, from - 200, accuracy: 0.5)
        let ids = try XCTUnwrap(sample.app.main?.selection?.ids).map(\.id).sorted()
        XCTAssertGreaterThan(ids.count, seen.count)
        XCTAssertEqual(ids, Array(ids[0] ... 199))
        XCTAssertGreaterThan(try XCTUnwrap(sample.area("Line \(ids[0])")).maxY, area.minY - 12)
        move(sample, CGPoint(x: start.x, y: area.maxY + 100))
        XCTAssertEqual(list.scrollOffset.y, from - 48, accuracy: 0.5)
        release(sample, try spot(sample, "Line 199"))
        XCTAssertEqual(sample.app.main?.selection?.ids.map(\.id), [199])
    }

    private func catchUp(_ sample: SampleApp) {
        _ = first(sample.account.postbox.transaction { _ in })
        sample.draw(5)
    }

    func testARangeStaysInItsTopic() throws {
        let sample = try SampleApp(self, opensSettings: false), place = PeerAndThreadId(peerId: ClientSample.forum.id, threadId: 5), author = ClientSample.people[0].peer.id, time = Int32(Date().timeIntervalSince1970) - 9000
        let notes = [(1000, 5), (1001, 4), (1002, 5)].map { id, topic in
            StoreMessage(id: MessageId(peerId: place.peerId, namespace: Namespaces.Message.Cloud, id: Int32(id)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: Int64(topic), timestamp: time + Int32(id),
                         flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author, text: "Note \(id)", attributes: [], media: [])
        }
        _ = first(sample.account.postbox.transaction { transaction in
            _ = transaction.addMessages(notes, location: .UpperHistoryBlock)
            transaction.closeHistoryRange(peerId: place.peerId, threadId: 5, namespace: Namespaces.Message.Cloud, space: .everywhere, range: 1 ... Int32.max - 1)
        })
        try sample.settle("the chats") { !sample.chats.isEmpty }
        sample.app.main?.open(place)
        try sample.settle("the topic") { sample.history?.place == place && sample.shows("Note 1002") }
        try sample.tap("Note 1000", button: 1)
        try sample.pick("Select")
        try sample.settle("one message") { sample.shows("1 messages selected") && sample.app.window?.value("menu") == .null }
        sample.draw(5)
        try shiftTap(sample, "Note 1002")
        catchUp(sample)
        XCTAssertEqual(sample.app.main?.selection?.ids.map(\.id).sorted(), [1000, 1002])
    }

    func testAClickWithShiftTakesEverythingInBetween() throws {
        let (sample, ids) = try open()
        try start(sample)
        try shiftTap(sample, "Two")
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1]])
        try sample.tap("Two")
        try sample.settle("the composer") { sample.shows("composer") }
        try start(sample)
        try sample.tap("One")
        try shiftTap(sample, "Three")
        try sample.settle("three messages") { sample.shows("3 messages selected") }
        XCTAssertEqual(sample.app.main?.selection?.ids, Set(ids))
        try shiftTap(sample, "Two")
        catchUp(sample)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[2]])
        try shiftTap(sample, "Three")
        catchUp(sample)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0]])
        try sample.tap("Three")
        try sample.tap("One")
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[2]])
        try shiftTap(sample, "One")
        try sample.settle("the range up from the next one") { sample.app.main?.selection?.ids == Set(ids) }
    }

    func testEscapeAndDoneEndTheSelection() throws {
        let (sample, _) = try open()
        for finish in [{ try self.escape(sample) }, { try sample.tap("selection-done") }] {
            try start(sample)
            try sample.tap("One")
            try finish()
            try sample.settle("the composer") { sample.shows("composer") }
            XCTAssertNil(sample.app.main?.selection)
        }
        XCTAssertEqual(sample.history?.peerId, robin.id)
    }

    func testTheQuestionIsAskedOnceAndDecidesForWhom() throws {
        let (sample, ids) = try open()
        try start(sample)
        try sample.tap("Two")
        try sample.settle("the button") { sample.shows("delete") }
        try sample.tap("delete")
        try sample.settle("a question") { !dialog(sample, "title").isEmpty }
        XCTAssertEqual(dialog(sample, "title"), "Delete selected messages?")
        XCTAssertEqual(dialog(sample, "option"), "Delete for Me and Robin")
        try sample.tap("dialog-cancel")
        sample.draw(5)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1]])
        XCTAssertEqual(removed(sample, robin.id), [])
        try sample.tap("One")
        try sample.settle("two messages") { sample.shows("2 messages selected") }
        try sample.settle("the rights") { sample.app.main?.selection?.isLoaded == true }
        try sample.tap("delete")
        try sample.settle("a question") { !dialog(sample, "title").isEmpty }
        XCTAssertEqual(dialog(sample, "option"), "")
        XCTAssertEqual(dialog(sample, "text"), "Delete selected messages?")
        try sample.tap("dialog-ok")
        try sample.settle("the composer") { sample.shows("composer") }
        try sample.settle("one line") { !sample.shows("One") && !sample.shows("Two") && sample.shows("Three") }
        XCTAssertEqual(removed(sample, robin.id), ["[1, 2] forLocalPeer"])
    }

    func testTheCheckBoxChoosesBetweenMeAndEveryone() throws {
        for (clears, expected) in [(false, "[2] forEveryone"), (true, "[2] forLocalPeer")] {
            let (sample, _) = try open()
            try sample.tap("Two", button: 1)
            try sample.pick("Delete")
            try sample.settle("a question") { !dialog(sample, "option").isEmpty }
            if clears { try sample.tap("option.0") }
            try sample.tap("dialog-ok")
            try sample.settle("one line less") { !sample.shows("Two") }
            XCTAssertEqual(removed(sample, robin.id), [expected])
        }
    }

    func testDeletingAnEditedMessageEndsTheEditing() throws {
        let (sample, _) = try open()
        sample.type("Later")
        try sample.tap("Two", button: 1)
        try sample.pick("Edit")
        try sample.settle("the text") { sample.app.window?.value("draft").asString == "Two" }
        try sample.tap("Two", button: 1)
        try sample.pick("Delete")
        try sample.settle("a question") { !dialog(sample, "option").isEmpty }
        try sample.tap("dialog-ok")
        try sample.settle("the draft") { sample.app.window?.value("draft").asString == "Later" }
        XCTAssertFalse(sample.shows("quote"))
    }

    func testAMessageDeletedElsewhereLeavesTheSelection() throws {
        let (sample, ids) = try open()
        try start(sample)
        try sample.tap("One")
        try sample.tap("Three")
        try sample.settle("two messages") { sample.shows("2 messages selected") }
        _ = first(sample.account.postbox.transaction { $0.deleteMessages([ids[0]], forEachMedia: nil) })
        try sample.settle("one message") { sample.shows("1 messages selected") }
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[2]])
    }

    func testAWithdrawnRightStopsTheDeletion() throws {
        let chat = channel(talk, [], .canDeleteMessages), (sample, ids) = try open(chat), less = channel(talk)
        try start(sample)
        try sample.tap("One")
        try sample.settle("the button") { sample.shows("delete") }
        try sample.tap("delete")
        try sample.settle("a question") { !dialog(sample, "title").isEmpty }
        XCTAssertEqual(dialog(sample, "text"), "Are you sure you want to delete these messages for everyone?")
        _ = first(sample.account.postbox.transaction { $0.updatePeersInternal([less]) { $1 } })
        try sample.tap("dialog-ok")
        try sample.settle("a notice") { dialog(sample, "text") == sample.app.strings.localized("UnknownError") }
        XCTAssertEqual(removed(sample, chat.id), [])
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0]])
        try sample.tap("dialog-ok")
        try sample.settle("no button") { !sample.shows("delete") }
    }

    func testForwardingWaitsForAChatAndKeepsTheOrder() throws {
        let (sample, ids) = try open(), mira = SamplePeers.id(2)
        try start(sample)
        for text in ["Three", "One"] { try sample.tap(text) }
        try sample.settle("the rights") { sample.app.main?.selection?.isLoaded == true }
        try sample.tap("forward")
        try sample.settle("a choice") { sample.app.window?.value("forwarding").asString == "2 messages selected" }
        try escape(sample)
        try sample.settle("no choice") { sample.app.window?.value("forwarding").asString == "" }
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[2]])
        try sample.tap("forward")
        try sample.settle("a choice") { sample.app.window?.value("forwarding").asString != "" }
        try sample.chat("Mira Lindqvist")
        try sample.settle("the other chat") { sample.history?.peerId == mira && sample.shows("quote") }
        XCTAssertNil(sample.app.main?.selection)
        try sample.tap("send")
        try sample.settle("both lines") { ["One", "Three"].allSatisfy(sample.shows) }
        let sent = first(sample.account.postbox.transaction { transaction -> [Message] in
            var found: [Message] = []
            transaction.withAllMessages(peerId: mira, namespace: Namespaces.Message.Local) { found.append($0); return true }
            return found
        }) ?? []
        XCTAssertEqual(sent.sorted { $0.index < $1.index }.map(\.text).filter(["One", "Three"].contains), ["One", "Three"])
    }

    func testSlowModeRefusesSeveralForwardsAtOnce() throws {
        let (sample, _) = try open(), slow = channel(.group(TelegramChannelGroupInfo(flags: .slowModeEnabled)))
        let rules = line(1, "Rules", in: slow.id)
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([slow]) { $1 }
            ClientSample.keep([rules], in: slow.id, last: 1, transaction)
        })
        try start(sample)
        for text in ["One", "Two"] { try sample.tap(text) }
        try sample.settle("the rights") { sample.app.main?.selection?.isLoaded == true }
        try sample.tap("forward")
        try sample.settle("a choice") { sample.app.window?.value("forwarding").asString != "" }
        try enter(sample, slow.id, "Rules")
        try sample.settle("two waiting lines") { sample.shows("quote") }
        try sample.tap("send")
        try sample.settle("the reason") { dialog(sample, "text") == sample.app.strings.localized("SlowMode.Multiple.Error") }
        try sample.tap("dialog-ok")
        XCTAssertTrue(sample.shows("quote"))
        XCTAssertFalse(sample.shows("One"))
    }

    func testAnotherChatStartsWithoutASelection() throws {
        let (sample, _) = try open()
        try start(sample)
        try sample.tap("One")
        try sample.chat("Mira Lindqvist")
        try sample.settle("the other chat") { sample.history?.peerId == SamplePeers.id(2) && sample.shows("composer") }
        XCTAssertNil(sample.app.main?.selection)
        XCTAssertNil(sample.app.screens["selection"])
        XCTAssertFalse(sample.shows("selection-done"))
    }

    func testTheKeysOfABotComeBackAfterTheSelection() throws {
        let sample = try SampleApp(self, opensSettings: false)
        try enter(sample, ClientSample.trip, "Trip Guide")
        try sample.settle("the keys") { sample.shows("keyboard") }
        try start(sample)
        XCTAssertFalse(sample.shows("keyboard"))
        XCTAssertFalse(sample.shows("composer"))
        try escape(sample)
        try sample.settle("the keys") { sample.shows("keyboard") && sample.shows("composer") }
    }

    func testTheWheelStillScrollsAndTheWayDownStaysAboveTheBar() throws {
        let sample = try SampleApp(self, opensSettings: false), robin = robin, lines = (1 ... 200).map { line($0, "Line \($0)", in: robin.id) }
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([robin]) { $1 }
            ClientSample.keep(lines, in: robin.id, last: 200, transaction)
        })
        try enter(sample, robin.id, "Line 200")
        try start(sample)
        let list = try XCTUnwrap(sample.app.screens["history"]?.scroller), bar = try XCTUnwrap(sample.area("selection"))
        XCTAssertEqual(list.scrollOffset.y, list.maxScrollOffset, accuracy: 0.5)
        XCTAssertLessThanOrEqual(try XCTUnwrap(sample.area("Line 200")).maxY, bar.minY)
        try sample.scroll("selection-area", by: 300)
        try sample.settle("the way down") { sample.shows("newest") }
        sample.draw(5)
        XCTAssertLessThanOrEqual(try XCTUnwrap(sample.area("newest")).maxY, bar.minY)
        try sample.tap("newest")
        try sample.settle("the end") { !sample.shows("newest") && sample.shows("Line 200") }
        XCTAssertEqual(sample.app.main?.selection?.ids, [])
    }

    func testProtectedMessagesSayWhyTheyStay() throws {
        let (sample, ids) = try open(protected: true)
        try start(sample)
        for text in ["One", "Three"] { try sample.tap(text) }
        try sample.settle("the rights") { sample.app.main?.selection?.isLoaded == true }
        try sample.tap("forward")
        try sample.settle("the reason") { sample.app.window?.value("toast").asString == sample.app.strings.localized("Conversation.CopyProtectionForwardingDisabledSecret") }
        XCTAssertEqual(sample.app.window?.value("forwarding").asString, "")
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[0], ids[2]])
    }

    func testPhotosOfAnAlbumAreSelectedOneByOne() throws {
        let sample = try SampleApp(self, opensSettings: false), robin = robin
        func photo(_ id: Int64) -> TelegramMediaImage {
            let image = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 512, height: 512), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [image], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        let lines = [line(1, "Lake", in: robin.id, media: [photo(1)], group: 5), line(2, "", in: robin.id, media: [photo(2)], group: 5), line(3, "Later", in: robin.id), line(4, "End", in: robin.id)], ids = [1, 2].map { MessageId(peerId: robin.id, namespace: Namespaces.Message.Cloud, id: $0) }
        _ = first(sample.account.postbox.transaction { transaction in
            transaction.updatePeersInternal([robin]) { $1 }
            ClientSample.keep(lines, in: robin.id, last: 4, transaction)
        })
        try enter(sample, robin.id, "Lake")
        try start(sample)
        let picture = ClientMedia.prefix + "photo \(Namespaces.Media.LocalImage) 2"
        try sample.tap(picture)
        try sample.settle("one photo") { sample.shows("1 messages selected") }
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1]])
        XCTAssertEqual(marks(sample, ids[0])["tk"]?.asList?.map { $0.fields?["s"]?.isTruthy }, [false, true])
        XCTAssertEqual(isMarked(sample, ids[0]), false)
        try sample.tap("Lake")
        try sample.settle("both photos") { sample.shows("2 messages selected") }
        XCTAssertEqual(isMarked(sample, ids[0]), true)
        try sample.tap("Lake")
        try sample.settle("the composer") { sample.shows("composer") }
        try start(sample)
        let later = try spot(sample, "Later"), tile = try spot(sample, picture), last = MessageId(peerId: robin.id, namespace: Namespaces.Message.Cloud, id: 3)
        hold(sample, later)
        move(sample, tile)
        XCTAssertEqual(sample.app.main?.selection?.ids, [ids[1], last])
        move(sample, try spot(sample, "Lake"))
        XCTAssertEqual(sample.app.main?.selection?.ids, Set(ids + [last]))
        move(sample, later)
        release(sample, later)
        XCTAssertEqual(sample.app.main?.selection?.ids, [last])
        hold(sample, try spot(sample, ClientMedia.prefix + "photo \(Namespaces.Media.LocalImage) 1"))
        move(sample, tile)
        release(sample, tile)
        XCTAssertEqual(sample.app.main?.selection?.ids, Set(ids + [last]))
    }

}
