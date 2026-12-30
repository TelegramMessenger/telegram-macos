import Foundation
import ChatModeTypes
import InputView
import SwiftSignalKit
import TelegramCore
import AccountTestSupport
import LoomCore
import LoomTelegramAPI
import NetworkPrimitives
import PlatformServices
import TelegramEngineBackend
import XCTest
@testable import FeatureScreensUI

final class ShareBehaviorTests: OfflinePageTestCase {

    private func shareMessage(_ peer: EnginePeer, text: String, media: [EngineMedia] = []) -> EngineMessage {
        EngineMessage(stableId: 1, stableVersion: 0, id: EngineMessage.Id(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 42), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 0, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: peer, text: text, attributes: [], media: media, peers: [peer.id: peer], associatedMessages: [:], associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    func testDeliveryStatusFirstResultAndAITargets() {
        let p = testPeerId(Namespaces.Peer.CloudUser, 10)
        let m1 = EngineMessage.Id(peerId: p, namespace: Namespaces.Message.Cloud, id: 1), m2 = EngineMessage.Id(peerId: p, namespace: Namespaces.Message.Cloud, id: 2)
        for (exp, res, status) in [(0, [], .notAttempted), (1, nil, .unknown), (2, [m1], .unknown), (2, [m1, m2], .accepted), (2, [m1, nil], .partial), (2, [nil, nil], .rejected)] as [(Int, [EngineMessage.Id?]?, ShareDeliveryStatus)] {
            XCTAssertEqual(ShareDeliveryPart(expectedCount: exp, result: res).status, status)
        }
        let acc = ShareDeliveryPart(expectedCount: 1, result: [m1]), rej = ShareDeliveryPart(expectedCount: 1, result: [nil]), unk = ShareDeliveryPart(expectedCount: 1, result: nil), na = ShareDeliveryPart(expectedCount: 0, result: [])
        for (comment, content, status) in [(nil, acc, .accepted), (rej, acc, .partial), (unk, acc, .unknown), (rej, rej, .rejected), (nil, na, .notAttempted)] as [(ShareDeliveryPart?, ShareDeliveryPart, ShareDeliveryStatus)] {
            XCTAssertEqual(ShareRecipientDelivery(peerId: p, comment: comment, content: content).status, status)
        }
        let del: (ShareDeliveryPart) -> ShareRecipientDelivery = { ShareRecipientDelivery(peerId: p, comment: nil, content: $0) }
        for (deliveries, expected) in [([], .unknown), ([del(na)], .unknown), ([del(unk)], .unknown), ([del(acc)], .accepted), ([del(acc), del(rej)], .partiallyAccepted), ([del(rej)], .rejected)] as [([ShareRecipientDelivery], SharePickerResult)] {
            XCTAssertEqual(SharePickerResult(deliveries: deliveries), expected)
        }
        let exp = expectation(description: "firstResult"); var values: [Int] = []
        let d1 = shareFirstResult(Signal<Int, String>.complete(), or: 99).start(next: { values.append($0) }, completed: { _ = shareFirstResult(Signal<Int, String>.single(7), or: 99).start(next: { values.append($0) }, completed: { exp.fulfill() }) })
        wait(for: [exp], timeout: 1.0); d1.dispose(); XCTAssertEqual(values, [99, 7])

        let u1 = EnginePeer.user(testUser(10, first: "Alpha")), u2 = EnginePeer.user(testUser(20, first: "Beta"))
        let t1 = ShareAITarget(id: 2, title: "Alpha Bot", status: "ready", peer: u1, date: 100), t2 = ShareAITarget(id: 1, title: "Beta Helper", status: "ready", peer: u2, date: 100), t3 = ShareAITarget(id: 3, title: "alpha recent", status: "ready", peer: u1, date: 200)
        XCTAssertTrue(t1 == ShareAITarget(id: 2, title: "Alpha Bot", status: "ready", peer: u1, date: 100) && t1 != t2 && ShareAITargets.isFolder(ShareAITargets.folder) && !ShareAITargets.isFolder(.allChats))
        XCTAssertTrue(ShareAITargets.tabs([ShareAITargets.folder], hasTargets: false).isEmpty && ShareAITargets.tabs([], hasTargets: true) == [.allChats, ShareAITargets.folder] && ShareAITargets.tabs([.allChats, ShareAITargets.folder], hasTargets: true) == [.allChats, ShareAITargets.folder])
        XCTAssertEqual(ShareAITargets.matching([t1, t2, t3], query: "   ").map(\.id), [3, 1, 2])
        XCTAssertEqual(ShareAITargets.matching([t1, t2, t3], query: "ALPHA").map(\.id), [3, 2])
    }

    func testLinkCommentKeepsItsFormatting() {
        let comment = ChatTextInputState(inputText: "👍 see this", selectionRange: 0 ..< 0, attributes: [.animated(0 ..< 2, "👍", 77, nil, nil), .bold(3 ..< 6), .uid(7 ..< 11, 10)])
        let text = shareLinkText("https://t.me/a", comment: comment)
        XCTAssertEqual(text.inputText, "https://t.me/a\n👍 see this")
        XCTAssertEqual(text.messageTextEntities(), [
            MessageTextEntity(range: 18 ..< 21, type: .Bold),
            MessageTextEntity(range: 22 ..< 26, type: .TextMention(peerId: testPeerId(Namespaces.Peer.CloudUser, 10))),
            MessageTextEntity(range: 15 ..< 17, type: .CustomEmoji(stickerPack: nil, fileId: 77)),
        ])
        for empty in [nil, ChatTextInputState()] {
            XCTAssertEqual(shareLinkText("https://t.me/a", comment: empty).inputText, "https://t.me/a")
        }
    }

    func testScheduledShareKeepsRepeatPeriod() throws {
        try open(); let peer = testUser(2, first: "Alice"), share = ShareContactObject(context, user: peer)
        let schedule = { share.attributes(peer.id, sendPaidMessageStars: nil).compactMap { $0 as? OutgoingScheduleInfoMessageAttribute }.first }
        XCTAssertNil(schedule())
        share.scheduleDate = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(schedule()?.scheduleTime, 1_800_000_000)
        XCTAssertNil(schedule()?.repeatPeriod)
        share.scheduleRepeatPeriod = 604_800
        XCTAssertEqual(schedule()?.repeatPeriod, 604_800)
    }

    func testSharingAnInviteOrStudioCardNeedsPhotoPermissionAndKeepsTheLinkSeparate() {
        let user = testUser(2), group = testChannel(4, broadcast: false, banned: [.banSendPhotos])
        let secret = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 7), creationDate: 0, regularPeerId: user.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let image = Data([1])
        let share = ShareImageObject(context, image: image, link: "https://t.me/+sample")
        XCTAssertTrue(share.hasLink)
        XCTAssertEqual(share.messagesCount, 1)
        XCTAssertEqual(share.outgoingMessageCount(comment: nil), 1)
        XCTAssertTrue(share.initialComment.isEmpty)
        XCTAssertTrue(share.possibilityPerformTo(user))
        XCTAssertFalse(share.possibilityPerformTo(secret))
        XCTAssertFalse(share.possibilityPerformTo(group))
        XCTAssertFalse(ShareImageObject(context, image: image, link: "").hasLink)
    }

    func testAPluginCanStillPrefillTextAloneOrWithAPhoto() {
        let group = testChannel(4, broadcast: false, banned: [.banSendPhotos])
        let text = ShareImageObject(context, png: nil, caption: "Note", preview: nil, selected: group.id)
        XCTAssertTrue(text.possibilityPerformTo(group))
        XCTAssertEqual(text.defaultSelectedIds, [group.id])
        XCTAssertEqual(text.initialComment, "Note")
        XCTAssertFalse(text.hasLink)
        let photo = ShareImageObject(context, png: Data([1]), caption: "Caption", preview: nil, selected: nil)
        XCTAssertFalse(photo.possibilityPerformTo(group))
        let small = ShareImageObject(context, png: Data([1]), caption: "", preview: testPixels(32), selected: nil)
        XCTAssertTrue(small.possibilityPerformTo(group))
        XCTAssertFalse(small.possibilityPerformTo(testChannel(5, broadcast: false, banned: [.banSendFiles])))
        XCTAssertTrue(photo.defaultSelectedIds.isEmpty)
        XCTAssertEqual(photo.initialComment, "Caption")
        XCTAssertEqual(photo.outgoingMessageCount(comment: ChatTextInputState(inputText: "Caption")), 1)
    }

    func testPeerFilteringShareObjects() {
        let u = testUser(2, first: "Alice", last: "Smith", phone: "+123"), bot = testUser(3, botFlags: [])
        let broadcast = testChannel(4, broadcast: true, username: "news", admin: true), group = testChannel(5, broadcast: false)
        let sc = TelegramSecretChat(id: testPeerId(Namespaces.Peer.SecretChat, 7), creationDate: 0, regularPeerId: u.id, accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        let comm = TelegramCommunity(id: testPeerId(Namespaces.Peer.CloudChannel, 8), accessHash: nil, title: "Community", photo: [], creationDate: 0, participationStatus: .member, flags: [], collapsedInDialogs: nil, adminRights: nil, defaultBannedRights: nil)

        func topic(_ kinds: [String]) -> ShareObject { shareObject(.topic(kinds) { _, _ in }, context: context, origin: nil) }
        let fUsers = topic(["users"])
        XCTAssertTrue(fUsers.possibilityPerformTo(u) && !fUsers.possibilityPerformTo(bot) && !fUsers.possibilityPerformTo(group) && !fUsers.possibilityPerformTo(broadcast))
        let fBots = topic(["bots"])
        XCTAssertTrue(fBots.possibilityPerformTo(bot) && !fBots.possibilityPerformTo(u))
        let fAll = topic(["users", "bots", "groups", "channels"])
        XCTAssertTrue(fAll.possibilityPerformTo(bot) && fAll.possibilityPerformTo(group) && fAll.possibilityPerformTo(broadcast))
        let ptUsers = shareObject(.chat(.users) { _ in }, context: context, origin: nil), ptGroups = shareObject(.chat(.groups) { _ in }, context: context, origin: nil)
        XCTAssertTrue(ptUsers.possibilityPerformTo(u) && ptUsers.possibilityPerformTo(bot) && !ptUsers.possibilityPerformTo(group) && ptGroups.possibilityPerformTo(group) && !ptGroups.possibilityPerformTo(u))

        let sel = ChatSelection(context, .folder, limit: 5, limitText: "Max") { _, _ in .complete() }
        XCTAssertTrue(!sel.selectTopics && sel.canSelectCommunity && !sel.hasFolders && !sel.hasCaptionView && sel.blockCaptionView && sel.alwaysEnableDone && sel.searchPlaceholderKey == "ChatList.Add.Placeholder" && !sel.possibilityPerformTo(sc) && sel.possibilityPerformTo(u) && canDisplaySharePeer(comm, share: sel))

        let business = ChatSelection(context, .chats(["users"], canWrite: false), excluded: [context.peerId], contacts: [u.id]) { _, _ in .complete() }
        XCTAssertTrue(business.possibilityPerformTo(u) && !business.showsPresence && business.alwaysEnableDone)
        XCTAssertFalse(([bot, group, broadcast, sc, comm] as [EngineRawPeer]).contains { canDisplaySharePeer($0, share: business) })
        XCTAssertNotEqual(business.statusString(u, presence: nil, autoDeletion: nil), business.statusString(testUser(10), presence: nil, autoDeletion: nil))
        let readOnly = testChannel(11, broadcast: true), storage = ChatSelection(context, .chats(["channels"], canWrite: false), excluded: [broadcast.id], single: true) { _, _ in .complete() }
        XCTAssertTrue(storage.possibilityPerformTo(readOnly) && !storage.possibilityPerformTo(broadcast) && !storage.possibilityPerformTo(group))
        XCTAssertFalse(storage.hasInteraction || storage.selectTopics || storage.mutableSelection || storage.blockCaptionView || storage.showsPresence)
        XCTAssertFalse(fAll.possibilityPerformTo(readOnly))
        var result: (EnginePeer.Id, Int64?)?
        let web = shareObject(.topic(["groups"]) { result = ($0, $1) }, context: context, origin: nil)
        _ = web.perform(to: [group.id], threadId: 99).start()
        XCTAssertEqual(result?.0, group.id)
        XCTAssertEqual(result?.1, 99)

        let link = ShareLinkObject(context, link: "https://t.me/hello%20world", text: " hi ")
        XCTAssertTrue(link.hasLink && link.messagesCount == 1 && link.outgoingMessageCount(comment: nil) == 1 && shareAIContent(link) == .text("hi\nhttps://t.me/hello%20world"))
        XCTAssertEqual(ShareContactObject(context, user: u).outgoingMessageCount(comment: .init(inputText: String(repeating: "note ", count: 1000))), 3)
        XCTAssertEqual(link.outgoingMessageCount(comment: .init(inputText: String(repeating: "note ", count: 1000))), 3)
        for url in ["https://example.com/a%20b", "https://example.com/?q=a%26b%2Bc&next=1", "https://example.com/100%"] {
            XCTAssertEqual(ShareLinkObject(context, link: url).link, url)
        }

        let contact = ShareContactObject(context, user: u), media = contact.media as? TelegramMediaContact
        XCTAssertTrue(contact.messagesCount == 1 && media?.firstName == "Alice" && media?.lastName == "Smith" && media?.phoneNumber == "+123")
        let story = ShareStoryObject(context, media: TelegramMediaStory(storyId: EngineStoryId(peerId: u.id, id: 1), isMention: false), hasLink: true, storyId: EngineStoryId(peerId: u.id, id: 1), additionTopItems: nil, repostAction: {})
        XCTAssertTrue(story.hasLink && !story.possibilityPerformTo(sc) && story.possibilityPerformTo(u))

        let msg = shareMessage(.channel(broadcast), text: "hi")._asMessage()
        let msgObj = ShareMessageObject(context, msg), replyObj = ReplyForwardMessageObject(context, message: msg, subject: EngineMessageReplySubject(messageId: msg.id, quote: nil, innerSubject: nil))
        XCTAssertTrue(msgObj.link == "https://t.me/news/42" && msgObj.hasLink && msgObj.messagesCount == 1 && shareAIContent(msgObj) == .messages([msg.id]))
        XCTAssertTrue(!replyObj.multipleSelection && !replyObj.mutableSelection && replyObj.messagesCount == 1 && !replyObj.possibilityPerformTo(sc) && replyObj.possibilityPerformTo(u))
    }

    func testChatsAreOfferedByWhatTheyAccept() {
        func offered(_ share: ShareObject) -> [String] {
            let banned: [(String, TelegramChatBannedRightsFlags)] = [("photos", .banSendPhotos), ("videos", .banSendVideos), ("polls", .banSendPolls), ("text", .banSendText)]
            return banned.filter { share.possibilityPerformTo(testChannel(6, broadcast: false, banned: $0.1)) }.map(\.0)
        }
        let user = testUser(2, first: "Alice"), subject = { EngineMessageReplySubject(messageId: $0, quote: nil, innerSubject: nil) }
        let photo = TelegramMediaImage(imageId: EngineMedia.Id(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        let story = TelegramMediaStory(storyId: EngineStoryId(peerId: user.id, id: 1), isMention: false), checklist = TelegramMediaTodo(flags: [], text: "List", textEntities: [], items: [])
        for (media, chats) in [([.image(photo)], ["videos", "polls", "text"]), ([.story(story)], ["polls", "text"]), ([.todo(checklist)], ["photos", "videos", "text"]), ([], ["photos", "videos", "polls"])] as [([EngineMedia], [String])] {
            let message = shareMessage(.user(user), text: "", media: media)._asMessage()
            XCTAssertEqual(offered(ShareMessageObject(context, message)), chats)
            XCTAssertEqual(offered(ReplyForwardMessageObject(context, message: message, subject: subject(message.id))), ["photos", "videos", "polls", "text"])
        }
        XCTAssertEqual(offered(ShareStoryObject(context, media: story, hasLink: true, storyId: EngineStoryId(peerId: user.id, id: 1), additionTopItems: nil, repostAction: {})), ["polls", "text"])
        XCTAssertEqual(offered(ShareContactObject(context, user: user)), ["photos", "videos", "polls"])
    }

    func testCopyLinkReportsOnlyAfterALinkIsInTheClipboard() throws {
        func tlString(_ s: String) -> Data {
            let u = Array(s.utf8)
            return Data([UInt8(u.count)] + u + [UInt8](repeating: 0, count: (4 - ((1 + u.count) % 4)) % 4))
        }
        final class LinkServer: OfflineServer {
            let pending = Atomic<[NetworkEngineRequest]>(value: []), cancelled = Atomic<Int>(value: 0)
            override func add(_ request: NetworkEngineRequest) -> Disposable {
                guard [words(2072899360), words(-432034325)].contains(where: { request.payload.range(of: $0) != nil }) else { return EmptyDisposable }
                _ = pending.modify { $0 + [request] }
                return ActionDisposable { [cancelled] in _ = cancelled.modify { $0 + 1 } }
            }
            func next() -> NetworkEngineRequest? {
                var first: NetworkEngineRequest?
                _ = pending.modify { first = $0.first; return Array($0.dropFirst()) }
                return first
            }
        }
        let server = LinkServer(), board = MemoryPasteboard(), previous = Platform.current
        Platform.install(Platform.headless(pasteboard: board))
        defer { Platform.install(previous) }
        let user = testUser(2, accessHash: .personal(1)), channel = testChannel(4, accessHash: .personal(2), broadcast: true, username: "news")
        try open(server, peers: [testUser(1), user, channel])
        let backend = LoomAppDataAccountBackend(engine: context.engine, hooks: LoomAppDataAccountHooks(visibility: .complete()))
        let info = NetworkEngineResponseInfo(timestamp: 0, networkType: 0, duration: 0)
        var hosts: [ShareHost] = []
        defer { hosts.removeAll() }
        func copy(_ share: ShareObject) throws -> (ShareHost, () -> [Bool]) {
            board.clearContents()
            let host = ShareHost(share: share, presentation: nil, origin: shareAnalyticsContext(context), completion: nil, resultCompletion: nil, forwardJourney: nil, shareJourney: nil)
            hosts.append(host)
            var replies: [Bool] = []
            XCTAssertTrue(host.perform(try XCTUnwrap(LoomActionRequest(.shareCopyLink, ["linkCopied"])), LoomCall { if $0 == "linkCopied", case let .bool(ok)? = $1.first { replies.append(ok) } }, backend))
            return (host, { replies })
        }
        let story = ShareStoryObject(context, media: TelegramMediaStory(storyId: EngineStoryId(peerId: user.id, id: 7), isMention: false), hasLink: true, storyId: EngineStoryId(peerId: user.id, id: 7), additionTopItems: nil, repostAction: {})
        let msg = shareMessage(.channel(channel), text: "hi")._asMessage()
        let msgShare = ShareMessageObject(context, msg)
        var copiedCallbacks = 0
        msgShare.onCopyLink = { copiedCallbacks += 1 }
        enum Reply { case immediate, fail, ok(Data), close }
        let cases: [(ShareObject, Reply, [Bool], String?)] = [
            (story, .fail, [false], nil),
            (story, .ok(words(1070138683) + tlString("https://t.me/alice/s/7")), [true], "https://t.me/alice/s/7"),
            (story, .close, [], nil),
            (msgShare, .ok(words(1571494644) + tlString("https://t.me/news/42?single") + tlString("")), [true], "https://t.me/news/42?single"),
            (ShareLinkObject(context, link: "https://example.com"), .immediate, [true], "https://example.com"),
            (ShareImageObject(context, image: Data([1]), link: ""), .immediate, [false], nil),
        ]
        for (share, reply, expected, clip) in cases {
            let (host, replies) = try copy(share)
            if case .immediate = reply {} else {
                try wait { !server.pending.with { $0.isEmpty } }
                let req = try XCTUnwrap(server.next())
                XCTAssertTrue(replies().isEmpty && board.string(forType: .string) == nil)
                if case .close = reply {
                    host.close()
                    try wait { server.cancelled.with { $0 } == 1 }
                } else {
                    if case let .ok(payload) = reply { req.completed(.success(.init(result: try XCTUnwrap(req.parse(payload)), info: info))) }
                    else { req.completed(.failure(NetworkEngineRequestFailure(error: MTRpcError(errorCode: 400, errorDescription: "STORY_ID_INVALID"), info: info))) }
                    try wait { replies() == expected }
                }
            }
            XCTAssertEqual(replies(), expected)
            XCTAssertEqual(board.string(forType: .string), clip)
        }
        XCTAssertEqual(copiedCallbacks, 1)
    }
}
