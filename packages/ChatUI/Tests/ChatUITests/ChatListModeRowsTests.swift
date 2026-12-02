import AppKit
import XCTest
import Postbox
import TelegramCore
import TGUIKit
import ChatHistoryModel
import TelegramTheme
import TelegramUtils
import ThemeSettings
import ColorPalette
@testable import ChatUI

final class ChatListModeRowsTests: XCTestCase {
    private let accountId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(100))
    private let base: Int32 = 1_793_673_600
    private var presentation: TelegramPresentationTheme!

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        ChatHistoryModelHooks.install(.placeholder)
        TelegramUtilsHooks.install(.init(animationsAreLite: { false }, isLite: { _ in true }, peerTitle: { ($0 as? TelegramUser)?.firstName ?? ($0 as? TelegramChannel)?.title ?? "" }, peerLetters: { _ in [] }, peerIsForum: { _ in false }, peerCompactTitle: { _ in "" }, repliesPeerId: { .init(0) }))
        presentation = generateTheme(palette: dayClassicPalette, cloudTheme: nil, bubbled: false, fontSize: 13, wallpaper: ThemeWallpaper(), liquidGlass: false)
    }

    private func user(_ id: Int64, _ title: String, premium: Bool = false, videoAvatar: Bool = false) -> TelegramUser {
        let photo = videoAvatar ? [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 160, height: 160), resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: true)] : []
        return TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)), accessHash: nil, firstName: title, lastName: nil, username: nil, phone: nil, photo: photo, botInfo: nil, restrictionInfo: nil, flags: premium ? [.isPremium] : [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func supergroup(_ id: Int64) -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])), flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func history(chat: Peer, _ lines: [(author: Peer, offset: Int32)]) -> [MessageHistoryEntry] {
        let me = user(100, "Me")
        return lines.enumerated().map { index, line in
            var peers: [PeerId: Peer] = [chat.id: chat, me.id: me]
            peers[line.author.id] = line.author
            let incoming = line.author.id != accountId
            let message = Message(stableId: UInt32(index + 1), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: Int32(index + 1)), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: base + line.offset, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: line.author, text: "Message \(index + 1)", attributes: [], media: [], peers: SimpleDictionary(peers), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
            return MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false))
        }
    }

    private func headers(_ input: [MessageHistoryEntry], renderType: ChatItemRenderType = .list) -> [Bool] {
        let entries = messageEntries(input, location: input.first.map { .peer($0.message.id.peerId) }, dayGrouping: true, renderType: renderType, chatTheme: presentation, accountPeerId: accountId)
        let messages = entries.filter { $0.message != nil && !$0.isFakeMessage }.sorted { $0.message!.id.id < $1.message!.id.id }
        return messages.map { if case .Full = $0.itemType { return true } else { return false } }
    }

    func testListModeStartsANewAuthorWhenTheSenderChangesInAGroup() {
        let other = user(201, "Other"), me = user(100, "Me"), third = user(202, "Third")
        let input = history(chat: supergroup(300), [(other, 0), (other, 20), (me, 40), (other, 60), (me, 80), (me, 100), (third, 120), (third, 130), (other, 140)])
        XCTAssertEqual(headers(input), [true, false, true, true, true, false, true, false, true])
    }

    func testListModeStartsANewAuthorWhenTheSenderChangesInAPrivateChat() {
        let other = user(201, "Other"), me = user(100, "Me")
        let input = history(chat: other, [(other, 0), (other, 10), (me, 20), (other, 30), (me, 40), (me, 50), (other, 60)])
        XCTAssertEqual(headers(input), [true, false, true, true, true, false, true])
    }

    func testListModeStartsANewAuthorAfterTheTimeGap() {
        let other = user(201, "Other")
        let input = history(chat: supergroup(300), [(other, 0), (other, 60), (other, 60 + simpleDif + 1), (other, 60 + simpleDif + 30)])
        XCTAssertEqual(headers(input), [true, false, true, false])
    }

    func testListAvatarIsHostedForAuthorsWithStoriesOrVideoAvatars() {
        XCTAssertFalse(ChatCompactChrome.hostsListAvatar(user(201, "Plain"), hasStories: false))
        XCTAssertTrue(ChatCompactChrome.hostsListAvatar(user(202, "Stories"), hasStories: true))
        XCTAssertTrue(ChatCompactChrome.hostsListAvatar(user(203, "Video", premium: true, videoAvatar: true), hasStories: false))
        XCTAssertFalse(ChatCompactChrome.hostsListAvatar(user(204, "Video without premium", videoAvatar: true), hasStories: false))
    }

    func testListHeaderCacheKeepsAuthorLinkWithoutPassingItToLoom() throws {
        let cache = ChatCompactListHeaderCache()
        let font = NSFont.systemFont(ofSize: 13)
        let key = ChatCompactListHeaderCache.Key(peerId: user(201, "Author").id, text: "Author", color: .black, font: font, openChat: false)
        let link = NSObject()
        let source = NSAttributedString(string: key.text, attributes: [.font: font, .foregroundColor: key.color, .link: link])

        let line = try XCTUnwrap(cache.line(key) { source })
        XCTAssertEqual(line.host.lines.count, 1)
        XCTAssertEqual(line.host.string as String, key.text)
        XCTAssertGreaterThan(line.host.size.width, 0)
        XCTAssertTrue((line.string.attribute(.link, at: 0, effectiveRange: nil) as? NSObject) === link)

        let cached = try XCTUnwrap(cache.line(key) {
            XCTFail("Expected the existing sender header")
            return source
        })
        XCTAssertTrue(cached.string === line.string)
    }
}
