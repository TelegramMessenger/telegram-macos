import ChatPermissions
import Postbox
import TelegramCore
import XCTest

final class SendingRightsTests: XCTestCase {
    private let everyRight: [TelegramChatBannedRightsFlags] = [
        .banSendText, .banSendPhotos, .banSendVideos, .banSendGifs, .banSendMusic, .banSendFiles, .banSendVoice, .banSendInstantVideos, .banSendStickers, .banSendPolls, .banSendGames, .banSendInline
    ]
    private let photo = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
    private let checklist = TelegramMediaTodo(flags: [], text: "List", textEntities: [], items: [])
    private let link = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 1), content: .Pending(0, nil))
    private let poll = TelegramMediaPoll(pollId: MediaId(namespace: 0, id: 1), publicity: .anonymous, kind: .poll(multipleAnswers: false), text: "Poll", textEntities: [], options: [], correctAnswers: nil, results: TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: false, canViewStats: false), isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)

    private var kinds: [(name: String, media: Media?, needs: [TelegramChatBannedRightsFlags])] {
        let video = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 64, height: 64), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let round = TelegramMediaFileAttribute.Video(duration: 1, size: PixelDimensions(width: 64, height: 64), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil)
        let sticker = TelegramMediaFileAttribute.Sticker(displayText: "", packReference: nil, maskData: nil)
        func audio(isVoice: Bool) -> TelegramMediaFileAttribute { .Audio(isVoice: isVoice, duration: 1, title: nil, performer: nil, waveform: nil) }
        return [
            ("text", nil, [.banSendText]),
            ("link", link, [.banSendText]),
            ("contact", TelegramMediaContact(firstName: "Alice", lastName: "", phoneNumber: "1", peerId: nil, vCardData: nil), [.banSendText]),
            ("place", TelegramMediaMap(latitude: 1, longitude: 1, heading: nil, accuracyRadius: nil, venue: nil), [.banSendText]),
            ("photo", photo, [.banSendPhotos]),
            ("video", testFile("video/mp4", [video]), [.banSendVideos]),
            ("GIF", testFile("video/mp4", [video, .Animated]), [.banSendGifs]),
            ("round video", testFile("video/mp4", [round]), [.banSendInstantVideos]),
            ("song", testFile("audio/mpeg", [audio(isVoice: false)]), [.banSendMusic]),
            ("voice message", testFile("audio/ogg", [audio(isVoice: true)]), [.banSendVoice]),
            ("file", testFile("application/pdf", [.FileName(fileName: "a.pdf")]), [.banSendFiles]),
            ("sticker", testFile("image/webp", [sticker]), [.banSendStickers]),
            ("animated sticker", testFile("application/x-tgsticker", [.FileName(fileName: "sticker.tgs"), sticker]), [.banSendStickers]),
            ("video sticker", testFile("video/webm", [sticker, video, .Animated]), [.banSendStickers]),
            ("dice", TelegramMediaDice(emoji: "🎲", value: 1), [.banSendStickers]),
            ("poll", poll, [.banSendPolls]),
            ("checklist", checklist, [.banSendPolls]),
            ("story", TelegramMediaStory(storyId: StoryId(peerId: friend.id, id: 1), isMention: false), [.banSendPhotos, .banSendVideos]),
            ("paid photo", TelegramMediaPaidContent(amount: 1, extendedMedia: [.full(media: photo)]), [.banSendPhotos, .banSendVideos]),
            ("game", TelegramMediaGame(gameId: 1, accessHash: 1, name: "game", title: "Game", description: "", image: nil, file: nil), [.banSendGames]),
        ]
    }

    private func supergroup(_ banned: TelegramChatBannedRightsFlags, admin: TelegramChatAdminRightsFlags? = nil, isMonoforum: Bool = false) -> TelegramChannel {
        let chat = testChannel(admin, info: .group(.init(flags: [])), banned: banned)
        return isMonoforum ? chat.withUpdatedFlags([.isMonoforum]) : chat
    }

    private func basicGroup(_ banned: TelegramChatBannedRightsFlags) -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(4)), title: "Group", photo: [], participantCount: 10, role: .member, membership: .Member, flags: [], defaultBannedRights: TelegramChatBannedRights(flags: banned, untilDate: Int32.max), migrationReference: nil, creationDate: 0, version: 0)
    }

    private func message(_ media: Media?, attributes: [MessageAttribute] = []) -> Message { testMessage(in: friend, attributes: attributes, media: media.map { [$0] } ?? []) }

    func testEveryKindIsStoppedByItsOwnRightsAndByNoOthers() {
        for kind in kinds {
            for right in everyRight {
                let isFree = !kind.needs.contains(right), about = "\(kind.name), without right \(right.rawValue)"
                for chat in [supergroup(right), basicGroup(right)] as [Peer] {
                    XCTAssertEqual(chat.accepts(message(kind.media)), isFree, about)
                    XCTAssertEqual(chat.canSendMessage(media: kind.media), isFree, about)
                    XCTAssertEqual(checkForwardPermission(message(kind.media), for: chat) == nil, isFree, about)
                    XCTAssertEqual(checkForwardPermission(message(kind.media), for: chat), isFree ? nil : permissionText(from: chat, for: right), about)
                }
                XCTAssertTrue(supergroup(right, admin: .canDeleteMessages).accepts(message(kind.media)), about)
            }
        }
    }

    func testAMessageMadeWithABotAlsoNeedsTheRightToUseBots() {
        let viaBot = InlineBotMessageAttribute(peerId: friend.id, title: nil)
        for media in [nil, photo] as [Media?] {
            XCTAssertTrue(supergroup(.banSendInline).accepts(message(media)))
            XCTAssertFalse(supergroup(.banSendInline).accepts(message(media, attributes: [viaBot])))
            XCTAssertEqual(checkForwardPermission(message(media, attributes: [viaBot]), for: supergroup(.banSendInline)), permissionText(from: supergroup(.banSendInline), for: .banSendInline))
            XCTAssertTrue(supergroup([]).accepts(message(media, attributes: [viaBot])))
        }
    }

    func testChecklistsStayOutOfChannelsAndPollsOutOfTheirDirectMessages() {
        let channel = testChannel(.canPostMessages), direct = supergroup([], isMonoforum: true)
        for (media, inChannel, inDirect) in [(photo, true, true), (poll, true, false), (checklist, false, false)] as [(Media, Bool, Bool)] {
            XCTAssertEqual(channel.accepts(message(media)), inChannel)
            XCTAssertEqual(direct.accepts(message(media)), inDirect)
            XCTAssertTrue(supergroup([]).accepts(message(media)))
            XCTAssertTrue(friend.accepts(message(media)))
            XCTAssertFalse(testChannel(nil).accepts(message(media)))
        }
    }

    func testAnAnswerGoesWhereAnythingCanBeSent() {
        let everything = everyRight.reduce(into: TelegramChatBannedRightsFlags()) { $0.formUnion($1) }
        for right in everyRight { XCTAssertTrue(supergroup(right).canSendAnyMessage()) }
        XCTAssertTrue(supergroup(everything.subtracting(.banSendVoice)).canSendAnyMessage())
        XCTAssertFalse(supergroup(everything).canSendAnyMessage())
        XCTAssertFalse(basicGroup(everything).canSendAnyMessage())
        XCTAssertFalse(testChannel(nil).canSendAnyMessage())
        XCTAssertTrue(friend.canSendAnyMessage())
    }

    func testBoostsLiftTheLimitsOfAForwardedMessage() {
        let boosted = CachedChannelData().withUpdatedBoostsToUnrestrict(2).withUpdatedAppliedBoosts(2), viaBot = InlineBotMessageAttribute(peerId: friend.id, title: nil)
        let chat = supergroup([.banSendPhotos, .banSendInline])
        XCTAssertNotNil(checkForwardPermission(message(photo, attributes: [viaBot]), for: chat, cachedData: boosted.withUpdatedAppliedBoosts(1)))
        XCTAssertNil(checkForwardPermission(message(photo, attributes: [viaBot]), for: chat, cachedData: boosted))
    }
}
