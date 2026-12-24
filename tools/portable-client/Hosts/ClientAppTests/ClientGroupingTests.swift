@testable import ClientApp
import Foundation
import LoomCore
import Postbox
import TelegramCore
import XCTest

final class ClientGroupingTests: XCTestCase {
    private let ada = SamplePeers.user(2, "Ada"), account = SamplePeers.id(1), start: Int32 = 1_700_000_000
    private let group = TelegramChannel(id: SamplePeers.id(7, Namespaces.Peer.CloudChannel), accessHash: nil, title: "Group", username: nil, photo: [], creationDate: 0, version: 0, participationStatus: .member, info: .group(.init(flags: [])),
                                        flags: [], restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
                                        emojiStatus: nil, approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil, sendPaidMessageStars: nil, linkedMonoforumId: nil)

    private func message(_ id: Int32, in chat: Peer? = nil, by author: Peer? = nil, after seconds: Int32 = 0, flags: MessageFlags = [.Incoming], album: Int64? = nil, media: [Media] = [], _ attributes: MessageAttribute...) -> Message {
        let chat = chat ?? ada, author = author ?? chat
        return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), globallyUniqueId: nil, groupingKey: album, groupInfo: nil, threadId: nil, timestamp: start + seconds, flags: flags,
                       tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: author, text: "Hello", attributes: attributes, media: media, peers: SimpleDictionary([chat, author].reduce(into: [:]) { $0[$1.id] = $1 }),
                       associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }

    private func bubble(_ sample: SampleApp) throws -> ClientBubble {
        let screen = try XCTUnwrap(sample.app.screens["chats"]), labels = try SamplePeers.labels(), pictures = ClientPictures(sample.account)
        return ClientBubble(screen: screen, labels: labels, account: account, width: 592, media: ClientMedia(sample.account, engine: TelegramEngine(account: sample.account), pictures: pictures), avatars: ClientAvatars(labels, pictures: pictures))
    }

    func testBubblesJoinByTheRulesOfTheMacApp() throws {
        let sample = try SampleApp(self, opensSettings: false), bubble = try bubble(sample)
        func check(_ upper: Message, _ lower: Message, _ expected: Bool, _ name: String) {
            XCTAssertEqual(bubble.joins(upper, lower), expected, name)
            XCTAssertEqual(bubble.joins(lower, upper), expected, name + ", asked from below")
        }
        let keyboard = ReplyMarkupMessageAttribute(rows: [ReplyMarkupRow(buttons: [ReplyMarkupButton(title: "Go", titleWhenForwarded: nil, action: .text, style: nil)])], flags: [.inline], placeholder: nil)
        let paid = PaidStarsMessageAttribute(stars: StarsAmount(value: 10, nanos: 0), postponeSending: false)
        let round = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil,
                                      attributes: [.Video(duration: 5, size: PixelDimensions(width: 100, height: 100), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
        let one = AuthorSignatureMessageAttribute(signature: "One"), two = AuthorSignatureMessageAttribute(signature: "Two")
        check(message(1), message(2, after: 599), true, "same author")
        check(message(1), message(2, after: 600), false, "ten minutes")
        check(message(1), message(2, flags: []), false, "other side")
        check(message(1, keyboard), message(2), false, "after an inline keyboard")
        check(message(1), message(2, keyboard), true, "before an inline keyboard")
        check(message(1, paid), message(2, paid), false, "paid messages")
        check(message(1, media: [TelegramMediaStory(storyId: StoryId(peerId: ada.id, id: 1), isMention: true)]), message(2), false, "story mention")
        check(message(1), message(2, media: [round]), false, "round video")
        check(message(1), message(2, media: [TelegramMediaAction(action: .historyCleared)]), false, "service message")
        check(message(1, in: group, one), message(2, in: group, one), true, "same anonymous admin")
        check(message(1, in: group, one), message(2, in: group, two), false, "other anonymous admin")
        XCTAssertFalse(bubble.joins(message(1), nil))
    }

    func testBubblesOfTwoDaysStayApart() throws {
        let sample = try SampleApp(self, opensSettings: false), bubble = try bubble(sample)
        let midnight = try XCTUnwrap(Calendar.current.dateInterval(of: .day, for: Date(timeIntervalSince1970: Double(start)))).end
        let after = Int32(midnight.timeIntervalSince1970) - start
        XCTAssertFalse(bubble.joins(message(1, after: after - 10), message(2, after: after)))
        XCTAssertTrue(bubble.joins(message(1, after: after), message(2, after: after + 10)))
    }

    func testAlbumStaysWholeWhereBubblesDoNotJoin() throws {
        let sample = try SampleApp(self, opensSettings: false), bubble = try bubble(sample)
        func entry(_ message: Message) -> MessageHistoryEntry { MessageHistoryEntry(message: message, isRead: true, location: nil, monthLocation: nil, attributes: .init(authorIsContact: false)) }
        let paid = PaidStarsMessageAttribute(stars: StarsAmount(value: 10, nanos: 0), postponeSending: false)
        let first = message(1, album: 5, paid), second = message(2, album: 5, paid)
        XCTAssertFalse(bubble.joins(first, second))
        XCTAssertTrue(bubble.inAlbum(entry(first), entry(second)))
        XCTAssertFalse(bubble.inAlbum(entry(first), entry(message(2, album: 6, paid))))
        XCTAssertFalse(bubble.inAlbum(entry(first), entry(message(2, flags: [], album: 5, paid))))
    }
}
