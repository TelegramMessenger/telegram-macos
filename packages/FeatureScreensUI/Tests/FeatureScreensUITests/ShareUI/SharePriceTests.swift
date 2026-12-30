@_spi(Testing) import AccountTestSupport
import ChatCore
import ChatModeTypes
import HiddenChats
import InputDataUI
import LoomCore
import LoomTelegramAPI
import LoomUI
import SwiftSignalKit
import TelegramContext
@_spi(Testing) import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import AppAnalytics
@testable import FeatureScreensUI

final class SharePriceTests: OfflinePageTestCase {
    private final class Share: ShareDeliveryObject {
        var submitted: [EnginePeer.Id: StarsAmount]?
        override func possibilityPerformTo(_ peer: EngineRawPeer) -> Bool { true }
        override func outgoingMessageCount(comment: ChatTextInputState?) -> Int { 0 }
        override func performWithResults(to peerIds: [EnginePeer.Id], threadId: Int64?, comment: ChatTextInputState?, sendPaidMessageStars: [EnginePeer.Id: StarsAmount], analyticsContext: AnalyticsContext?) -> Signal<[ShareRecipientDelivery], String> {
            submitted = sendPaidMessageStars
            return .single([])
        }
    }

    private final class OpenChat: ChatSession, LoomPageContent {
        let chatInteraction: ChatInteraction, mode = ChatMode.history
        init(_ interaction: ChatInteraction) { chatInteraction = interaction }
        var openChat: any ChatInteractionProtocol { chatInteraction }
        var chatLocation: ChatLocation { chatInteraction.chatLocation }
        func inheritAnalyticsContext(_ context: AnalyticsContext) {}
        func pageLoaded() {}
    }

    private lazy var backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))

    private func submit(_ share: ShareObject, to peers: [EnginePeer.Id], threads: [EnginePeer.Id: Int64] = [:], comment: String = "", mode: String = "send", schedule: Int = 0, onResult: ((SharePickerResult) -> Void)? = nil) throws -> Value? {
        let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: onResult, forwardJourney: nil, shareJourney: nil)
        var answer: Value?
        let threadValues = Dictionary(uniqueKeysWithValues: threads.map { (String($0.key.toInt64()), Value.string(String($0.value))) })
        XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.shareSubmit, ["done", .list(peers.map { .string(String($0.toInt64())) }), .record(threadValues), .string(comment), .list([]), .string(mode), .int(schedule), "sendButton"])), LoomCall { answer = $1.first }, backend))
        try wait { answer != nil }
        host.close()
        return answer
    }

    private func items(_ host: ShareHost, _ arguments: [Value]) throws -> LoomRecord {
        var answer: LoomRecord?
        let stop = try XCTUnwrap(host.observe(try XCTUnwrap(LoomReadRequest(.shareItems, arguments)), LoomCall { _, _ in }, backend) { update in
            if case let .record(fields) = update.value, fields["rows"]?.asList != nil { answer = fields }
        })
        defer { stop() }
        try wait { answer != nil }
        return try XCTUnwrap(answer)
    }

    private func offeredRows(_ share: ShareObject, focused: Bool) throws -> [LoomRecord] {
        let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
        defer { host.close() }
        return try XCTUnwrap(items(host, ["", .bool(focused), 0, "", "", false, false, 50])["rows"]?.asList).compactMap { if case let .record(row) = $0 { return row }; return nil }
    }

    private func message(_ id: Int32, from user: TelegramUser, album: Int64? = nil) -> EngineRawMessage {
        EngineRawMessage(stableId: UInt32(id), stableVersion: 0, id: EngineMessage.Id(peerId: user.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: album,
            groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: user, text: "m", attributes: [], media: [],
            peers: EngineSimpleDictionary([user.id: user]), associatedMessages: EngineSimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testTheChatListSaysWhetherOlderChatsFollowItAndWhoIsOnline() throws {
        let people = (100 ..< 160).map { testUser($0) }, group = ShareListTests.group([], members: 3)
        context.offline = try OfflineAccount.open(at: root.path) { transaction in
            transaction.updatePeersInternal(people + [testUser(1), group], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(group.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: 1, minTimestamp: nil))
            transaction.updatePeerCachedData(peerIds: [group.id]) { _, _ in CachedGroupData().withUpdatedParticipants(.init(participants: people.prefix(3).map { .member(id: $0.id, invitedBy: $0.id, invitedAt: 0, rank: nil) }, version: 1)) }
            transaction.updatePeerPresencesInternal(presences: Dictionary(uniqueKeysWithValues: people.prefix(3).map { ($0.id, EnginePeer.Presence(status: .present(until: .max), lastActivity: 0)._asPresence()) }), merge: { $1 })
            for (index, person) in people.enumerated() {
                transaction.updatePeerChatListInclusion(person.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: Int32(index + 1)))
            }
        }.account
        let host = ShareHost(share: ShareLinkObject(context, link: "https://example.com"), presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
        defer { host.close() }
        XCTAssertEqual(try items(host, ["", false, 0, "", "", false, true, 50])["moreAfter"], 50)
        let all = try items(host, ["", false, 0, "", "", false, true, 100]), row = all["rows"]?.asList?.compactMap { if case let .record(row) = $0, row["peerId"] == .string(String(group.id.toInt64())) { row } else { nil } }.first
        XCTAssertEqual([all["moreAfter"], row?["status"]], [0, "Peer.Status.Member_other, Peer.Status.Member.Online_other"])
    }

    func testEveryKindOfChooserAsksBeforeOfferingSavedMessages() throws {
        let me = testUser(1)
        try open(peers: [me])
        let message = message(1, from: me)
        let story = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let nobody: ([EnginePeer.Id]) -> Signal<Never, NoError> = { _ in .complete() }
        let chat: ([EnginePeer.Id], Int64?) -> Signal<Never, NoError> = { _, _ in .complete() }
        let cases: [(name: String, share: ShareObject, offered: Bool)] = [
            ("forward", ForwardMessagesObject(context, messages: [message]), true),
            ("one message", ShareMessageObject(context, message), true),
            ("contact", ShareContactObject(context, user: me), true),
            ("story", ShareStoryObject(context, media: story, hasLink: true, storyId: EngineStoryId(peerId: me.id, id: 1), additionTopItems: nil, repostAction: {}), true),
            ("picture", ShareImageObject(context, png: nil, caption: "", preview: nil, selected: nil), true),
            ("link", ShareLinkObject(context, link: "https://example.com"), true),
            ("reply elsewhere", ReplyForwardMessageObject(context, message: message, subject: EngineMessageReplySubject(messageId: message.id, quote: nil, innerSubject: nil)), true),
            ("chosen chats", ShareCallbackObject(context, callback: nobody), true),
            ("chosen chats without it", ShareCallbackObject(context, excludePeerIds: [me.id], callback: nobody), false),
            ("members of a list", ChatSelection(context, .folder, chosen: chat), true),
            ("any chat for a bot", ChatSelection(context, .button([]), chosen: chat), true),
            ("a person for a bot", ChatSelection(context, .button(.users), chosen: chat), true),
            ("a group for a bot", ChatSelection(context, .button(.groups), chosen: chat), false),
            ("a chat of users", ChatSelection(context, .topic(["users"]), chosen: chat), true),
            ("a chat of channels", ChatSelection(context, .topic(["channels"]), chosen: chat), false),
            ("business", ChatSelection(context, .chats(["users"], canWrite: false), excluded: [me.id], chosen: chat), false),
            ("storage", ChatSelection(context, .chats(["users", "bots"], canWrite: false), single: true, chosen: chat), true),
        ]
        for item in cases {
            for focused in [false, true] {
                XCTAssertEqual(try offeredRows(item.share, focused: focused).contains { $0["isSelf"] == .bool(true) }, item.offered, "\(item.name), focused: \(focused)")
            }
        }
    }

    func testChooseOnlyPickersLeaveHiddenChatsOutOfRecents() throws {
        let hidden = testUser(2), visible = testUser(3)
        try open(peers: [testUser(1), hidden, visible])
        let account = context.account, visibility = HiddenChatsContext.context(for: account)
        defer { HiddenChatsContext.remove(accountId: account.id) }
        _ = try OfflineAccount.first(combineLatest([hidden, visible].map { context.engine.peers.addRecentlySearchedPeer(peerId: $0.id) }), timeout: 15)
        let filters: [ChatSelection.Filter] = [.folder, .topic(["users"]), .button(.users), .chats(["users"], canWrite: false), .chats(["users", "bots"], canWrite: false)]
        for hide in [false, true] {
            if hide {
                _ = HiddenChatsStorage.update(engine: context.engine, userId: account.peerId) { $0.adding([hidden.id]) }.start()
                try wait { visibility.current.hiddenPeerIds.contains(hidden.id) }
            }
            for filter in filters {
                let picker = ChatSelection(context, filter) { _, _ in .complete() }
                let ids = try offeredRows(picker, focused: true).compactMap { $0["peerId"]?.asString }
                XCTAssertEqual(ids.contains(String(hidden.id.toInt64())), !hide, "\(filter)")
                XCTAssertTrue(ids.contains(String(visible.id.toInt64())), "\(filter)")
            }
        }
    }

    private func localMessages(in peerId: EnginePeer.Id) throws -> [EngineRawMessage] {
        let local = Namespaces.Message.Local
        return try OfflineAccount.first(context.engine.withStoredData { $0.messages(peerId: peerId, namespace: local, from: .lowerBound(peerId: peerId, namespace: local), includeFrom: true, to: .upperBound(peerId: peerId, namespace: local), limit: 20) }, timeout: 15)
    }

    func testForwardReportsIncompleteWhenAChatDropsTheComment() throws {
        let alice = testUser(2, accessHash: .personal(1)), bob = testUser(3, accessHash: .personal(1))
        let noText = testChannel(13, accessHash: .personal(1), broadcast: false, banned: [.banSendText])
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        var source: EngineRawMessage?
        context.offline = try OfflineAccount.open(at: root.path) { tx in
            tx.updatePeersInternal([testUser(1), alice, bob, noText], update: { _, u in u })
            _ = tx.addMessages([EngineTestStoreMessage(id: EngineMessage.Id(peerId: alice.id, namespace: Namespaces.Message.Cloud, id: 1), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: 1, flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: alice.id, text: "", attributes: [], media: [photo])], location: .UpperHistoryBlock)
            source = tx.getMessage(EngineMessage.Id(peerId: alice.id, namespace: Namespaces.Message.Cloud, id: 1))
        }.account
        let share = ForwardMessagesObject(context, messages: [try XCTUnwrap(source)])
        XCTAssertTrue(share.possibilityPerformTo(noText) && share.possibilityPerformTo(alice))
        var results: [SharePickerResult] = []
        XCTAssertEqual(try submit(share, to: [noText.id, alice.id], comment: "Friday", mode: "normal", onResult: { results.append($0) }), ["status": "incomplete", "toast": ""])
        XCTAssertEqual(try localMessages(in: noText.id).map(\.text), [""])
        XCTAssertEqual(try localMessages(in: alice.id).map(\.text), ["Friday", ""])
        XCTAssertEqual(try submit(share, to: [noText.id], comment: "Friday", mode: "silent", onResult: { results.append($0) }), ["status": "incomplete", "toast": ""])
        XCTAssertEqual(try submit(share, to: [noText.id, bob.id], comment: "", mode: "normal", onResult: { results.append($0) }), ["status": "done", "toast": .string(share.successText)])
        XCTAssertEqual(try submit(share, to: [alice.id, bob.id], comment: "Friday", mode: "normal", onResult: { results.append($0) }), ["status": "done", "toast": .string(share.successText)])
        XCTAssertEqual(results, [.partiallyAccepted, .partiallyAccepted, .accepted, .accepted])
    }

    func testTheShareListShowsThePriceThatSendingTakesAndTheOrderOfTopics() throws {
        let cases: [(name: String, peer: EngineRawPeer, personPrice: Int64?, price: Int64)] = [
            ("group of the owner", testChannel(11, broadcast: false, flags: [.isCreator, .isForum], price: 50), nil, 0),
            ("group of an admin", testChannel(12, broadcast: false, admin: true, price: 50), nil, 0),
            ("group of a member", testChannel(13, broadcast: false, price: 50), nil, 50),
            ("channel of the owner", testChannel(14, flags: [.isCreator], price: 50), nil, 0),
            ("messages to a channel", testChannel(15, broadcast: false, flags: [.isMonoforum], price: 50), nil, 50),
            ("person who charges", testUser(21), 100, 100),
            ("person who charges nothing", testUser(22), 0, 0),
            ("person whose price is not known", testUser(23), nil, 0),
            ("mutual contact with a price", testUser(24, flags: [.mutualContact]), 100, 100),
            ("person who also asks for Premium", testUser(25, flags: [.requirePremium]), 100, 100),
        ]
        let forum = String(cases[0].peer.id.toInt64()), direct = String(cases[4].peer.id.toInt64())
        context.offline = try OfflineAccount.open(at: root.path) { transaction in
            transaction.updatePeersInternal([testUser(1)] + cases.map(\.peer), update: { _, updated in updated })
            for item in cases where item.personPrice != nil {
                transaction.updatePeerCachedData(peerIds: [item.peer.id], update: { _, _ in CachedUserData().withUpdatedFlags((item.peer as? TelegramUser)?.flags.contains(.requirePremium) == true ? .premiumRequired : []).withUpdatedSendPaidMessageStars(StarsAmount(value: item.personPrice!, nanos: 0)) })
            }
            for (chat, threads) in [(cases[0].peer.id, 2 ... 4), (cases[4].peer.id, 21 ... 23)] as [(EnginePeer.Id, ClosedRange<Int64>)] {
                transaction.setPeerThreadCombinedState(peerId: chat, state: .init(data: EngineCodableEntry(data: Data()), validIndexBoundary: .init(timestamp: 0, threadId: 0, messageId: 1)))
                _ = transaction.addMessages(threads.map { EngineTestStoreMessage(id: EngineMessage.Id(peerId: chat, namespace: Namespaces.Message.Cloud, id: Int32($0)), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: $0, timestamp: Int32($0), flags: [.Incoming], tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: nil, text: "", attributes: [], media: []) }, location: .UpperHistoryBlock)
                for thread in threads {
                    let data = EngineMessageHistoryThreadData(creationDate: 0, isOwnedByMe: false, author: chat, info: .init(title: "Topic", icon: nil, iconColor: 0), incomingUnreadCount: 0, isMarkedUnread: false, maxIncomingReadId: 0, maxKnownMessageId: 0, maxOutgoingReadId: 0, isClosed: false, isHidden: false, notificationSettings: .defaultSettings, isMessageFeeRemoved: false)
                    transaction.setMessageHistoryThreadInfo(peerId: chat, threadId: thread, info: EngineCodableEntry(data).map { EngineStoredMessageHistoryThreadInfo(data: $0, summary: .init(totalUnreadCount: 0, isMarkedUnread: false, mutedUntil: nil, maxOutgoingReadId: 0)) })
                }
            }
        }.account
        _ = try OfflineAccount.first(combineLatest(cases.map { context.engine.peers.addRecentlySearchedPeer(peerId: $0.peer.id) }), timeout: 15)

        let share = Share(context)
        let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
        var listed: [String: Int] = [:], threads: [String: [String]] = [:]
        for chat in ["", forum, direct] {
            for case let .record(row) in try XCTUnwrap(items(host, ["", true, 0, chat.isEmpty ? "" : "forum", .string(chat), false, false, 50])["rows"]?.asList) {
                if !chat.isEmpty { threads[chat, default: []].append(row["threadId"]?.asString ?? "") }
                else if case let .string(id)? = row["peerId"], case let .int(price)? = row["paidStars"] { listed[id] = price }
            }
        }

        _ = try submit(share, to: cases.map(\.peer.id))
        XCTAssertNotNil(share.submitted)

        for item in cases {
            XCTAssertEqual(listed[String(item.peer.id.toInt64())], Int(item.price), "list: \(item.name)")
            XCTAssertEqual(share.submitted?[item.peer.id]?.value ?? 0, item.price, "sending: \(item.name)")
        }
        XCTAssertEqual(threads, [forum: ["4", "3", "2"], direct: ["23", "22", "21"]], "the newest first")
    }

    func testACommentOfAForwardLeavesTheTextThatWaitsInTheChat() throws {
        let chats = try PrivateChats(), forum = testChannel(11, accessHash: .personal(1), broadcast: false, flags: [.isCreator, .isForum])
        defer { chats.close() }
        context.offline = chats.engine.account
        var options = ChatForwardOptions(), chosen: [Bool] = []
        options.hideNames = true
        let peers = chats.engine.peers, share = ForwardMessagesObject(context, messages: [chats.open], options: options, chosen: { chosen.append($0) })
        _ = try chats.value(chats.engine.messages.debugApplySampleUpdates { $0.updatePeersInternal((1 ... 3).map { testUser($0, accessHash: .personal(1)) } + [forum], update: { $1 }) } |> map { _ in () } |> then(.single(())))
        func forward(_ comment: String = "comment", to chat: EnginePeer.Id, _ thread: Int64?) throws -> (answer: Value?, sent: [String]) {
            chosen = []
            let answer = try submit(share, to: [chat], threads: thread.map { [chat: $0] } ?? [:], comment: comment, mode: "normal")
            return try (answer, localMessages(in: chat).filter { $0.threadId == thread }.map { $0.forwardInfo == nil ? $0.text : "named" })
        }

        let reply = EngineMessageReplySubject(messageId: chats.open.id, quote: nil, innerSubject: nil), friend = chats.locked.id.peerId
        for (chat, thread, text) in [(friend, nil, ""), (friend, nil, "waits"), (forum.id, 3, ""), (forum.id, 4, "waits")] as [(EnginePeer.Id, Int64?, String)] {
            let draft = SynchronizeableChatInputState(replySubject: reply, text: text, entities: [], timestamp: 1, textSelection: nil, messageEffectId: nil, suggestedPost: nil)
            _ = peers.setOpaqueChatInterfaceState(peerId: chat, threadId: thread, state: .init(opaqueData: nil, historyScrollMessageIndex: nil, mediaDraftState: nil, synchronizeableInputState: draft)).start()
            let (answer, sent) = try forward(to: chat, thread)
            XCTAssertEqual(answer, ["status": .string(text.isEmpty ? "restricted" : "done"), "toast": .string(text.isEmpty ? "" : share.successText)])
            XCTAssertEqual(sent, text.isEmpty ? [] : ["comment", "Photo"])
            XCTAssertEqual(chosen.last ?? false, !text.isEmpty)
            XCTAssertEqual(try chats.value(peers.getOpaqueChatInterfaceState(peerId: chat, threadId: thread))?.synchronizeableInputState, draft)
        }

        let session = OpenChat(ChatInteraction(chatLocation: .peer(chats.open.id.peerId), context: context)), chat = session.chatInteraction
        let page = try LoomScreenController(.binary(Document(nodes: [Node(kind: .group)]).encoded()), environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) })
        page.pageSession = session
        context.navigation = LoomNavigationHost(page, context.window)
        for (typed, changed, comment) in [("", "changed", "comment"), ("typed", nil, " \n"), ("typed", "changed", "comment"), ("typed", nil, "comment")] as [(String, String?, String)] {
            let opens = typed.isEmpty || comment == " \n"
            chat.update { $0.updatedInterfaceState { state in
                let state = state.withUpdatedForwardMessageIds([]).withoutEditMessage().withUpdatedInputState(.init(inputText: typed))
                return changed.map { text in state.withEditMessage(chats.open).updatedEditState { $0?.withUpdated(state: .init(inputText: text)) } } ?? state
            } }
            let (answer, sent) = try forward(comment, to: chat.peerId, nil), state = chat.presentation.interfaceState
            XCTAssertEqual(answer, ["status": "done", "toast": .string(opens ? "" : share.successText)])
            XCTAssertEqual(sent.suffix(2), opens ? [] : ["comment", "Photo"])
            XCTAssertEqual(chosen.last, true)
            XCTAssertEqual([state.inputState.inputText, state.editState?.inputState.inputText], [typed.isEmpty ? comment : typed, changed])
            XCTAssertEqual(state.forwardMessageIds, opens ? [chats.open.id] : [])
        }
    }

    func testAnotherSourceLanguageTranslatesAgain() throws {
        try open()
        let host = try XCTUnwrap(TranslateHost(.init(account: context, state: ["text": "text", "toLang": "en"])))
        var sources: [String?] = [], results: [Value] = []
        host.translateBlock = { _, _, source, _, _ in
            sources.append(source)
            return .single((source ?? "bg", "from \(source ?? "auto")", []))
        }
        let call = LoomCall { name, values in if name == "translated" { results.append(values[1]) } }
        for (revision, source) in [Value.null, "ru", "bg", .null].enumerated() {
            XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.translateRequest, [.int(revision), "translate", source, "en", "", .null, false])), call, backend))
            try wait { results.count == revision + 1 }
        }
        XCTAssertEqual(sources, [nil, "ru"])
        XCTAssertEqual(results, ["from auto", "from ru", "from auto", "from auto"])
    }

    func testSlowModeAllowsSingleOutgoingMessageAndBlocksExtraComment() throws {
        let user = testUser(2, accessHash: .personal(1)), groups = [13, 14, 15, 16].map { testChannel($0, accessHash: .personal(1), broadcast: false, groupFlags: [.slowModeEnabled], price: $0 == 15 ? 50 : nil) }
        context.offline = try OfflineAccount.open(at: root.path) { tx in
            tx.updatePeersInternal([testUser(1), user] + groups, update: { _, u in u })
            tx.updatePeerCachedData(peerIds: [groups[2].id], update: { _, _ in CachedChannelData().withUpdatedSlowModeValidUntilTimestamp(Int32(Date().timeIntervalSince1970) + 600) })
        }.account
        for filter in [ChatSelection.Filter.folder, .button(.groups), .topic(["groups"]), .chats(["groups"], canWrite: false)] {
            let picker = ChatSelection(context, filter) { ids, _ in XCTAssertEqual(ids, [groups[2].id]); return .complete() }
            XCTAssertEqual(try submit(picker, to: [groups[2].id]), ["status": "done", "toast": .string(picker.successText)])
        }
        let m1 = message(1, from: user)
        let story = TelegramMediaStory(storyId: EngineStoryId(peerId: user.id, id: 1), isMention: false), gid = Value.string(String(groups[0].id.toInt64()))
        let blocked: Value = ["status": "blocked", "failedIds": .list([gid]), "target": "comment", "targetId": gid, "waitSeconds": .null]
        for (share, text) in [
            (ForwardMessagesObject(context, messages: [m1]), "hi"),
            (ShareMessageObject(context, m1), "hi"),
            (ShareContactObject(context, user: user), "hi"),
            (ShareStoryObject(context, media: story, hasLink: true, storyId: EngineStoryId(peerId: user.id, id: 1), additionTopItems: nil, repostAction: {}), "hi"),
            (ShareImageObject(context, image: Data([1]), link: "https://t.me/+x"), "hi"),
            (ShareImageObject(context, png: nil, caption: "", preview: nil, selected: nil), String(repeating: "a", count: 4097)),
        ] as [(ShareObject, String)] { XCTAssertEqual(try submit(share, to: [groups[0].id], comment: text), blocked) }
        let pair = [m1, message(2, from: user)]
        let album = [3, 4].map { message($0, from: user, album: 5) }
        let cases: [(name: String, messages: [EngineRawMessage], mode: String, chats: ArraySlice<TelegramChannel>, stops: Bool)] = [
            ("one message twice", [m1, m1], "send", groups[...0], false),
            ("two without sound", pair, "silent", groups[...0], true),
            ("two to several chats", pair, "normal", groups[...1], true),
            ("a message and an album", [m1] + album, "silent", groups[...0], true),
            ("one album", album, "silent", groups[...0], false),
            ("two that open the chat", pair, "normal", groups[...0], false),
            ("two on schedule", pair, "schedule", groups[3...], false),
        ]
        for item in cases {
            let answer = try submit(ForwardMessagesObject(context, messages: item.messages), to: item.chats.map(\.id), mode: item.mode, schedule: Int(Date().timeIntervalSince1970) + 3600)
            guard case let .record(fields)? = answer else { XCTFail(item.name); continue }
            XCTAssertEqual(fields["status"] == "blocked", item.stops, item.name)
        }
        let link = ShareLinkObject(context, link: "https://example.com", text: "hi"), textOnly = ShareImageObject(context, png: nil, caption: "hi", preview: nil, selected: nil)
        XCTAssertEqual(try submit(link, to: [groups[0].id], comment: "hi"), ["status": "done", "toast": .string(link.successText)])
        XCTAssertEqual(try submit(link, to: [groups[0].id], comment: "hi"), ["status": "blocked", "failedIds": .list([gid]), "target": "token", "targetId": gid, "waitSeconds": .null])
        XCTAssertEqual(try submit(textOnly, to: [groups[1].id], comment: "hi"), ["status": "done", "toast": .string(textOnly.successText)])
        if case let .record(w)? = try submit(link, to: [groups[2].id], comment: "hi") { XCTAssertTrue(w["status"] == "blocked" && w["target"] == "token" && (w["waitSeconds"]?.asInt ?? 0) > 0) } else { XCTFail() }
    }
}
