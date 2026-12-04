import Foundation
import LoomCore
import LoomTelegram
import Postbox
import TelegramCore
import TGUIKit
import XCTest
@testable import ChatUI

final class ChatSendFailureTests: XCTestCase {
    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        applyMacEnglishStrings()
    }

    private func makeChannel(id: Int64 = 10, title: String = "News") -> TelegramChannel {
        TelegramChannel(id: PeerId(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(id)),
                        accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0,
                        participationStatus: .member, info: .broadcast(.init(flags: [])), flags: [],
                        restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                        usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                        profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                        approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                        sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }

    private func makeGroup(id: Int64 = 20, title: String = "Team") -> TelegramGroup {
        TelegramGroup(id: PeerId(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(id)),
                      title: title, photo: [], participantCount: 3, role: .member, membership: .Member,
                      flags: [], defaultBannedRights: nil, migrationReference: nil, creationDate: 0, version: 0)
    }

    private func makeUser(id: Int64 = 30, firstName: String = "Alice") -> TelegramUser {
        TelegramUser(id: PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
                     accessHash: nil, firstName: firstName, lastName: nil, username: nil, phone: nil,
                     photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                     usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                     profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil,
                     verificationIconFileId: nil)
    }

    func testChatSendFailureReasonBasedErrors() {
        let channel = makeChannel()
        let group = makeGroup()
        let user = makeUser()

        let flood = ChatSendFailure(code: "PEER_FLOOD", peer: user)
        XCTAssertEqual(flood.text, ChatUI.L.chat.sendMessageErrorFlood)
        XCTAssertTrue(flood.offersSpamBot)
        XCTAssertTrue(flood.allowsRetry)

        let banChannel = ChatSendFailure(code: "USER_BANNED_IN_CHANNEL", peer: channel)
        XCTAssertEqual(banChannel.text, ChatUI.L.chatSend.failureChannelRestricted)
        XCTAssertTrue(banChannel.offersSpamBot)
        XCTAssertFalse(banChannel.allowsRetry)

        let banGroup = ChatSendFailure(code: "USER_BANNED_IN_CHANNEL", peer: group)
        XCTAssertEqual(banGroup.text, ChatUI.L.chat.sendMessageErrorGroupRestricted)
        XCTAssertTrue(banGroup.offersSpamBot)
        XCTAssertFalse(banGroup.allowsRetry)

        let plainForbidden = ChatSendFailure(code: "CHAT_SEND_PLAIN_FORBIDDEN", peer: group)
        XCTAssertEqual(plainForbidden.text, ChatUI.L.chatSend.failurePlainForbidden)
        XCTAssertFalse(plainForbidden.offersSpamBot)
        XCTAssertFalse(plainForbidden.allowsRetry)

        let mediaForbidden = ChatSendFailure(code: "CHAT_SEND_MEDIA_FORBIDDEN", peer: group)
        XCTAssertEqual(mediaForbidden.text, ChatUI.L.chatSend.failureMediaForbidden)
        XCTAssertFalse(mediaForbidden.offersSpamBot)
        XCTAssertFalse(mediaForbidden.allowsRetry)

        let scheduled = ChatSendFailure(code: "SCHEDULE_TOO_MUCH", peer: user)
        XCTAssertEqual(scheduled.text, ChatUI.L.chat.sendMessageErrorTooMuchScheduled)
        XCTAssertFalse(scheduled.offersSpamBot)
        XCTAssertTrue(scheduled.allowsRetry)

        let voice = ChatSendFailure(code: "VOICE_MESSAGES_FORBIDDEN", peer: user)
        XCTAssertEqual(voice.text, ChatUI.L.chat.sendVoicePrivacyError("Alice"))
        XCTAssertTrue(voice.allowsRetry)
        XCTAssertEqual(ChatSendFailure(code: "VOICE_MESSAGES_FORBIDDEN", peer: nil).text, ChatUI.L.chat.sendVoicePrivacyError(""))

        let fast = ChatSendFailure(code: "SENDING_TOO_FAST", peer: user)
        XCTAssertEqual(fast.text, ChatUI.L.chat.sendMessageErrorTooFast)
        XCTAssertTrue(fast.allowsRetry)

        let premium = ChatSendFailure(code: "PRIVACY_PREMIUM_REQUIRED", peer: user)
        XCTAssertEqual(premium.text, ChatUI.L.chat.sendMessageErrorNonPremiumForbidden("Alice"))
        XCTAssertTrue(premium.allowsRetry)

        let stars = ChatSendFailure(code: "BALANCE_TOO_LOW", peer: user)
        XCTAssertEqual(stars.text, ChatUI.L.star.listSpendTopupUnavailable)
        XCTAssertTrue(stars.allowsRetry)
    }

    func testChatSendFailureSlowmodeFormattingAndConcurrency() {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full

        for seconds in [1, 59, 60, 90, 3661] {
            let expected = ChatUI.L.chatSend.failureSlowModeWait(formatter.string(from: TimeInterval(seconds)) ?? "\(seconds)")
            let failure = ChatSendFailure(code: "SLOWMODE_WAIT_\(seconds)", peer: nil)
            XCTAssertEqual(failure.text, expected)
            XCTAssertFalse(failure.offersSpamBot)
            XCTAssertTrue(failure.allowsRetry)
        }

        for invalid in ["SLOWMODE_WAIT", "SLOWMODE_WAIT_0", "SLOWMODE_WAIT_-5", "SLOWMODE_WAIT_abc"] {
            let failure = ChatSendFailure(code: invalid, peer: nil)
            XCTAssertEqual(failure.text, ChatUI.L.chat.sendMessageSlowmodeError, invalid)
            XCTAssertTrue(failure.allowsRetry)
        }

        let expected90 = ChatUI.L.chatSend.failureSlowModeWait(formatter.string(from: 90) ?? "90")
        let group = DispatchGroup()
        let lock = NSLock()
        var mismatches = 0
        for _ in 0..<6 {
            group.enter()
            DispatchQueue.global(qos: .userInitiated).async {
                defer { group.leave() }
                for _ in 0..<100 {
                    if ChatSendFailure(code: "SLOWMODE_WAIT_90", peer: nil).text != expected90 {
                        lock.lock()
                        mismatches += 1
                        lock.unlock()
                    }
                }
            }
        }
        group.wait()
        XCTAssertEqual(mismatches, 0)
    }

    func testChatSendFailureSpecificCodesAndFallbacks() {
        let channel = makeChannel()
        let group = makeGroup()

        XCTAssertEqual(ChatSendFailure(code: "CHAT_RESTRICTED", peer: channel).text, ChatUI.L.chatSend.failureChannelWriteForbidden)
        XCTAssertEqual(ChatSendFailure(code: "CHAT_WRITE_FORBIDDEN", peer: channel).text, ChatUI.L.chatSend.failureChannelWriteForbidden)
        XCTAssertEqual(ChatSendFailure(code: "CHAT_RESTRICTED", peer: group).text, ChatUI.L.chatSend.failureChatWriteForbidden)
        XCTAssertEqual(ChatSendFailure(code: "CHAT_WRITE_FORBIDDEN", peer: nil).text, ChatUI.L.chatSend.failureChatWriteForbidden)

        let nonRetryable: [(String, String)] = [
            ("CHAT_RESTRICTED", ChatUI.L.chatSend.failureChatWriteForbidden),
            ("CHAT_WRITE_FORBIDDEN", ChatUI.L.chatSend.failureChatWriteForbidden),
            ("CHANNEL_INVALID", ChatUI.L.chatSend.failureChatInaccessible),
            ("CHANNEL_PRIVATE", ChatUI.L.chatSend.failureChatInaccessible),
            ("CHAT_ADMIN_REQUIRED", ChatUI.L.chatSend.failureAdminRequired),
            ("CHAT_GUEST_SEND_FORBIDDEN", ChatUI.L.chatSend.failureGuestSendForbidden),
            ("CHAT_FORWARDS_RESTRICTED", ChatUI.L.chatSend.failureForwardsRestricted),
            ("TOPIC_CLOSED", ChatUI.L.chat.inputTopicClosed),
            ("TOPIC_DELETED", ChatUI.L.chatSend.failureTopicDeleted),
            ("MESSAGE_TOO_LONG", ChatUI.L.chatSend.failureMessageTooLong),
            ("ENTITIES_TOO_LONG", ChatUI.L.chatSend.failureEntitiesTooLong),
            ("PREMIUM_ACCOUNT_REQUIRED", ChatUI.L.chatSend.failurePremiumRequired),
            ("USER_IS_BLOCKED", ChatUI.L.chatSend.failureUserBlocked),
        ]
        for (code, expected) in nonRetryable {
            let failure = ChatSendFailure(code: code, peer: group)
            XCTAssertEqual(failure.text, expected, code)
            XCTAssertFalse(failure.offersSpamBot, code)
            XCTAssertFalse(failure.allowsRetry, code)
        }

        for generic in ["internal", ""] {
            let failure = ChatSendFailure(code: generic, peer: nil)
            XCTAssertEqual(failure.text, ChatUI.L.chatSend.failureGeneric)
            XCTAssertTrue(failure.allowsRetry)
        }

        for fileRef in ["FILE_REFERENCE_EXPIRED", "FILE_REFERENCE_0_EXPIRED", "FILEREF_INVALID"] {
            let failure = ChatSendFailure(code: fileRef, peer: nil)
            XCTAssertEqual(failure.text, ChatUI.L.chatSend.failureFileReferenceExpired)
            XCTAssertTrue(failure.allowsRetry)
        }

        let unknown = ChatSendFailure(code: "UNEXPECTED_SERVER_CODE", peer: nil)
        XCTAssertEqual(unknown.text, ChatUI.L.chatSend.failureServerError("UNEXPECTED_SERVER_CODE"))
        XCTAssertTrue(unknown.allowsRetry)
    }

    func testVCardTitleAndDisplayText() {
        let both = TelegramMediaContact(firstName: "Jane", lastName: "Doe", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        let lastOnly = TelegramMediaContact(firstName: "", lastName: "Doe", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        let firstOnly = TelegramMediaContact(firstName: "Jane", lastName: "", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        XCTAssertEqual(VCardLoomLibrary.title(both), "Jane Doe")
        XCTAssertEqual(VCardLoomLibrary.title(lastOnly), "Doe")
        XCTAssertEqual(VCardLoomLibrary.title(firstOnly), "Jane ")

        let libs = LoomLibraries([LoomTelegramLibraries.vcard])
        VCardLoomLibrary.install(libs)
        XCTAssertEqual(libs.callPure("vcard.displayText", [.string("  hello  \n")]), .string("hello"))

        let birthdayComponents = DateComponents(year: 2000, month: 1, day: 15)
        let expectedBirthday = Calendar.current.date(from: birthdayComponents).map { date in
            let formatter = DateFormatter()
            formatter.dateStyle = .long
            return formatter.string(from: date)
        }
        XCTAssertEqual(VCardLoomLibrary.formatBirthday(birthdayComponents), expectedBirthday)

        let photoTimestamp: Int32 = 1_700_000_000
        let photoFormatter = DateFormatter()
        photoFormatter.locale = Locale(identifier: "en_US_POSIX")
        photoFormatter.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        let expectedPhotoName = "photo_\(photoFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(photoTimestamp))))_42.jpg"
        XCTAssertEqual(ChatPhotoSaveAction.fileName(timestamp: photoTimestamp, messageId: 42), expectedPhotoName)
    }

    func testChatPhotoSaveActionFiltersDeduplicatesSortsAndPicksLargestRepresentation() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let smallRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 100, height: 100), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let largeRep = TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: 800, height: 600), resource: EmptyMediaResource(), progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)
        let image = TelegramMediaImage(imageId: MediaId(namespace: 0, id: 1), representations: [smallRep, largeRep], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])

        func msg(id: Int32, timestamp: Int32, media: [Media] = [image], attrs: [MessageAttribute] = []) -> Message {
            Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: 0, id: id),
                    globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: timestamp,
                    flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                    author: nil, text: "", attributes: attrs, media: media, peers: SimpleDictionary(),
                    associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                    associatedThreadInfo: nil, associatedStories: [:])
        }

        let m2 = msg(id: 2, timestamp: 200)
        let m1 = msg(id: 1, timestamp: 100)
        let dup = msg(id: 1, timestamp: 100)
        let noImage = msg(id: 3, timestamp: 150, media: [])
        let secret = msg(id: 4, timestamp: 160, attrs: [AutoremoveTimeoutMessageAttribute(timeout: 10, countdownBeginTime: nil)])

        let items = ChatPhotoSaveAction.items(from: [m2, noImage, secret, m1, dup], cachedData: nil)
        XCTAssertEqual(items.map(\.message.id.id), [1, 2])
        XCTAssertEqual(items[0].representation.dimensions.width, 800)
        XCTAssertEqual(items[0].representation.dimensions.height, 600)
    }

    func testChatMessageTimecodeMediaDuration() {
        let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let video = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 10), partialReference: nil, resource: EmptyMediaResource(),
                                      previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                      mimeType: "video/mp4", size: 1024, attributes: [.Video(duration: 125, size: PixelDimensions(width: 640, height: 480), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                      alternativeRepresentations: [])
        let gif = TelegramMediaFile(fileId: MediaId(namespace: 0, id: 11), partialReference: nil, resource: EmptyMediaResource(),
                                    previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                    mimeType: "video/mp4", size: 1024, attributes: [.Animated, .Video(duration: 10, size: PixelDimensions(width: 320, height: 240), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                    alternativeRepresentations: [])

        func msg(id: Int32, media: [Media], replyTo: Message? = nil) -> Message {
            var attrs: [MessageAttribute] = []
            var associated = SimpleDictionary<MessageId, Message>()
            if let replyTo {
                attrs.append(ReplyMessageAttribute(messageId: replyTo.id, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil))
                associated[replyTo.id] = replyTo
            }
            return Message(stableId: UInt32(id), stableVersion: 0, id: MessageId(peerId: peerId, namespace: 0, id: id),
                           globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100,
                           flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
                           author: nil, text: "", attributes: attrs, media: media, peers: SimpleDictionary(),
                           associatedMessages: associated, associatedMessageIds: [], associatedMedia: [:],
                           associatedThreadInfo: nil, associatedStories: [:])
        }

        let videoMsg = msg(id: 1, media: [video])
        let gifMsg = msg(id: 2, media: [gif])
        let replyToVideo = msg(id: 3, media: [], replyTo: videoMsg)
        let plain = msg(id: 4, media: [])

        XCTAssertEqual(ChatMessageTimecode.mediaDuration(for: videoMsg), 125)
        XCTAssertNil(ChatMessageTimecode.mediaDuration(for: gifMsg))
        XCTAssertEqual(ChatMessageTimecode.mediaDuration(for: replyToVideo), 125)
        XCTAssertNil(ChatMessageTimecode.mediaDuration(for: plain))
    }
}
