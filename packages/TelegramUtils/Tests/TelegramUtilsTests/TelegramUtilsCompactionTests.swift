import Cocoa
import Foundation
import FoundationUtils
import Localization
import LocalizedDateFormatting
import Postbox
import SwiftSignalKit
import TelegramCore
@testable import TelegramUtils
import LoomAppKit; import Colors
import XCTest

final class TelegramUtilsCompactionTests: XCTestCase {
    private func makeUser(_ id: Int64, first: String? = "A", last: String? = nil, username: String? = nil, flags: UserInfoFlags = [], bot: Bool = false) -> TelegramUser {
        TelegramUser(
            id: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)),
            accessHash: nil, firstName: first, lastName: last, username: username, phone: nil, photo: [],
            botInfo: bot ? BotUserInfo(flags: [], inlinePlaceholder: nil) : nil,
            restrictionInfo: nil, flags: flags, emojiStatus: nil, usernames: [], storiesHidden: nil,
            nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil,
            subscriberCount: nil, verificationIconFileId: nil
        )
    }

    private func makeFile(_ id: Int64, mime: String = "video/webm", attrs: [TelegramMediaFileAttribute] = []) -> TelegramMediaFile {
        TelegramMediaFile(
            fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: id),
            partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [],
            videoThumbnails: [], immediateThumbnailData: nil, mimeType: mime, size: nil,
            attributes: attrs, alternativeRepresentations: []
        )
    }

    private func makeMessage(_ id: Int32, peerId: PeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1)), namespace: MessageId.Namespace = Namespaces.Message.Cloud, stableVersion: UInt32 = 1, text: String = "hi", attrs: [MessageAttribute] = [], media: [Media] = [], peers: SimpleDictionary<PeerId, Peer> = SimpleDictionary(), assoc: SimpleDictionary<MessageId, Message> = SimpleDictionary()) -> Message {
        Message(
            stableId: UInt32(id), stableVersion: stableVersion,
            id: MessageId(peerId: peerId, namespace: namespace, id: id),
            globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100,
            flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil,
            author: nil, text: text, attributes: attrs, media: media, peers: peers,
            associatedMessages: assoc, associatedMessageIds: [], associatedMedia: [:],
            associatedThreadInfo: nil, associatedStories: [:]
        )
    }

    func testChatRightsLocalizedStringsAndParticipantComparison() {
        let adminFlags: [TelegramChatAdminRightsFlags] = [
            .canAddAdmins, .canBanUsers, .canChangeInfo, .canInviteUsers, .canDeleteMessages,
            .canEditMessages, .canPinMessages, .canPostMessages, .canManageDirect,
            .canBeAnonymous, .canManageCalls, .canManageTopics
        ]
        for flag in adminFlags {
            XCTAssertFalse(flag.localizedString.isEmpty)
            XCTAssertNotEqual(flag.localizedString, "Undefined Promotion")
        }
        XCTAssertEqual(TelegramChatAdminRightsFlags().localizedString, "Undefined Promotion")

        let nonEmptyBanned: [TelegramChatBannedRightsFlags] = [
            .banSendGifs, .banPinMessages, .banAddMembers, .banSendPolls, .banEmbedLinks,
            .banSendGames, .banSendInline, .banSendMedia, .banSendText, .banSendStickers,
            .banChangeInfo, .banEditRank
        ]
        for flag in nonEmptyBanned {
            XCTAssertFalse(flag.localizedString.isEmpty)
        }
        XCTAssertEqual(TelegramChatBannedRightsFlags.banSendGames.localizedString, TelegramChatBannedRightsFlags.banEmbedLinks.localizedString)
        XCTAssertEqual(TelegramChatBannedRightsFlags.banReadMessages.localizedString, "")
        XCTAssertEqual(TelegramChatBannedRightsFlags.banEditRank.localizedString, "Edit Custom Tag")
        XCTAssertEqual(TelegramChatBannedRightsFlags().localizedString, "")

        let u1 = makeUser(1), u2 = makeUser(2)
        let creator = RenderedChannelParticipant(participant: .creator(id: u1.id, adminInfo: nil, rank: nil), peer: EnginePeer(u1))
        let early = RenderedChannelParticipant(participant: .member(id: u2.id, invitedAt: 10, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(u2))
        let late = RenderedChannelParticipant(participant: .member(id: u2.id, invitedAt: 20, adminInfo: nil, banInfo: nil, rank: nil, subscriptionUntilDate: nil), peer: EnginePeer(u2))
        XCTAssertTrue(creator.isValueLess(than: early))
        XCTAssertTrue(early.isValueLess(than: late))
        XCTAssertFalse(late.isValueLess(than: creator))
    }

    func testCachedResourceRepresentations() {
        let sizeA = CGSize(width: 40, height: 60), sizeB = CGSize(width: 80, height: 60)
        let f1 = makeFile(11), f2 = makeFile(22)
        let slot = SlotMachineValue(rawValue: 1)

        let reps: [(CachedMediaResourceRepresentation, CachedMediaResourceRepresentation, CachedMediaResourceRepresentation, String)] = [
            (CachedStickerAJpegRepresentation(size: nil), CachedStickerAJpegRepresentation(size: nil), CachedStickerAJpegRepresentation(size: sizeA), "sticker-v3-png"),
            (CachedStickerAJpegRepresentation(size: sizeA), CachedStickerAJpegRepresentation(size: sizeA), CachedStickerAJpegRepresentation(size: sizeB), "sticker-v3-png-40x60"),
            (CachedScaledImageRepresentation(size: sizeA), CachedScaledImageRepresentation(size: sizeA), CachedScaledImageRepresentation(size: sizeB), "scaled-image-40x60"),
            (CachedVideoFirstFrameRepresentation(), CachedVideoFirstFrameRepresentation(), CachedBlurredWallpaperRepresentation(), "first-frame"),
            (CachedScaledVideoFirstFrameRepresentation(size: sizeA), CachedScaledVideoFirstFrameRepresentation(size: sizeA), CachedScaledVideoFirstFrameRepresentation(size: sizeB), "scaled-frame-40x60"),
            (CachedBlurredWallpaperRepresentation(), CachedBlurredWallpaperRepresentation(), CachedVideoFirstFrameRepresentation(), "blurred-wallpaper"),
            (CachedAnimatedStickerRepresentation(thumb: true, size: sizeA, fitzModifier: 1, frame: 2, isVideo: true), CachedAnimatedStickerRepresentation(thumb: true, size: sizeA, fitzModifier: 1, frame: 2, isVideo: true), CachedAnimatedStickerRepresentation(thumb: false, size: sizeA), "2animated-sticker-v18-1-w:40.0-h:60.0-fitz1-f2-m1true"),
            (CachedAnimatedStickerRepresentation(thumb: false, size: sizeA), CachedAnimatedStickerRepresentation(thumb: false, size: sizeA), CachedAnimatedStickerRepresentation(thumb: true, size: sizeA), "2animated-sticker-v18-0-w:40.0-h:60.0-f0-m1false"),
            (CachedPatternWallpaperMaskRepresentation(size: sizeA, settings: nil, model: f1, pattern: f2), CachedPatternWallpaperMaskRepresentation(size: sizeA, settings: nil, model: f1, pattern: f2), CachedPatternWallpaperMaskRepresentation(size: sizeA, settings: nil, model: f2, pattern: f1), "-------pattern-wallpaper-mask-40x60-22-11"),
            (CachedDiceRepresentation(emoji: "🎲", value: "3", size: sizeA), CachedDiceRepresentation(emoji: "🎲", value: "3", size: sizeA), CachedDiceRepresentation(emoji: "🎲", value: "4", size: sizeA), "🎲3:dice2"),
            (CachedSlotMachineRepresentation(value: slot, size: sizeA), CachedSlotMachineRepresentation(value: slot, size: sizeA), CachedSlotMachineRepresentation(value: slot, size: sizeB), "l: \(slot.left.hashValue), c: \(slot.center.hashValue), c: \(slot.right.hashValue) :slot1"),
        ]
        for (a, same, diff, uid) in reps {
            XCTAssertEqual(a.uniqueId, uid)
            XCTAssertEqual(a.keepDuration, .general)
            XCTAssertTrue(a.isEqual(to: same))
            XCTAssertFalse(a.isEqual(to: diff))
        }
        XCTAssertEqual(CachedBlurredWallpaperRepresentation.uniqueId, "blurred-wallpaper")
    }

    func testCoreExtensionsModelsAndAccessors() {
        let future = Int32(Date().timeIntervalSince1970) + 3600
        let past = Int32(Date().timeIntervalSince1970) - 3600
        let mutedSettings = TelegramPeerNotificationSettings(muteState: .muted(until: future), messageSound: .default, displayPreviews: .default, storySettings: .default)
        let expiredSettings = TelegramPeerNotificationSettings(muteState: .muted(until: past), messageSound: .default, displayPreviews: .default, storySettings: .default)
        let unmutedSettings = TelegramPeerNotificationSettings(muteState: .unmuted, messageSound: .default, displayPreviews: .default, storySettings: .default)
        XCTAssertTrue(mutedSettings.isMuted)
        XCTAssertFalse(expiredSettings.isMuted)
        XCTAssertFalse(unmutedSettings.isMuted)

        let peerId = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(42))
        XCTAssertEqual(CachedChannelData.LinkedDiscussionPeerId.known(peerId).peerId, peerId)
        XCTAssertNil(CachedChannelData.LinkedDiscussionPeerId.unknown.peerId)
        XCTAssertEqual(CachedPeerAutoremoveTimeout.known(.init(peerValue: 60)).timeout, .init(peerValue: 60))
        XCTAssertNil(CachedPeerAutoremoveTimeout.unknown.timeout)

        let u1 = makeUser(1, username: "alice"), u2 = makeUser(2, flags: [.requirePremium]), bot = makeUser(3, bot: true)
        XCTAssertEqual(u1.username, "alice")
        XCTAssertTrue(u1.canBeDirectRecipient(accountPeerId: u2.id))
        XCTAssertFalse(u1.canBeDirectRecipient(accountPeerId: u1.id))
        XCTAssertFalse(bot.canBeDirectRecipient(accountPeerId: u2.id))
        XCTAssertEqual(uniquePeers(from: [u1, u2, u1]).map(\.id), [u1.id, u2.id])
        XCTAssertTrue(u2.maybePremiumRequired)
        XCTAssertFalse(u1.maybePremiumRequired)

        let emojiFile = makeFile(10, mime: "video/webm", attrs: [.CustomEmoji(isPremium: false, isSingleColor: true, alt: "😀", packReference: .iconStatusEmoji)])
        XCTAssertTrue(emojiFile.paintToText)
        XCTAssertEqual(emojiFile.emojiReference, .iconStatusEmoji)
        XCTAssertTrue((emojiFile as Media).isWebm)
        XCTAssertFalse((makeFile(11, mime: "image/webp") as Media).isWebm)

        let emptyResults = TelegramMediaPollResults(voters: nil, totalVoters: nil, recentVoters: [], solution: nil, hasUnseenVotes: nil, canViewStats: false)
        let pollClosed = TelegramMediaPoll(pollId: MediaId(namespace: 0, id: 1), publicity: .anonymous, kind: .quiz(multipleAnswers: true), text: "Q", textEntities: [], options: [], correctAnswers: nil, results: emptyResults, isClosed: true, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
        let pollEntries: [LocalizationEntry] = [
            .string(key: "Chat.Poll.Type.Closed", value: "Closed"),
            .string(key: "Chat.Poll.Type.AnonymousQuiz", value: "AnonQuiz"),
            .string(key: "Chat.Poll.Type.Quiz", value: "Quiz"),
            .string(key: "Chat.Poll.Type.Anonymous", value: "Anon"),
            .string(key: "Chat.Poll.Type.Public", value: "Public"),
            .string(key: "SlowMode.Multiple.Error", value: "SlowMulti"),
        ]
        applyUILocalization(.init(primaryComponent: .init(languageCode: "en", localizedName: "English", localization: .init(version: 1, entries: pollEntries), customPluralizationCode: nil), secondaryComponent: nil))
        defer { applyUILocalization(.init(primaryComponent: .init(languageCode: "en", localizedName: "English", localization: .init(version: 1, entries: []), customPluralizationCode: nil), secondaryComponent: nil)) }
        XCTAssertEqual(pollClosed.title, "Closed")
        XCTAssertTrue(pollClosed.isMultiple)
        XCTAssertTrue(pollClosed.isQuiz)
        for (pub, kind, expected) in [
            (TelegramMediaPollPublicity.anonymous, TelegramMediaPollKind.quiz(multipleAnswers: false), "AnonQuiz"),
            (.public, .quiz(multipleAnswers: false), "Quiz"),
            (.anonymous, .poll(multipleAnswers: false), "Anon"),
            (.public, .poll(multipleAnswers: true), "Public"),
        ] {
            let p = TelegramMediaPoll(pollId: MediaId(namespace: 0, id: 1), publicity: pub, kind: kind, text: "Q", textEntities: [], options: [], correctAnswers: nil, results: emptyResults, isClosed: false, deadlineTimeout: nil, deadlineDate: nil, pollHash: 0)
            XCTAssertEqual(p.title, expected)
        }

        let slow = SlowMode(validUntil: 100, timeout: 0, sendingIds: [])
        XCTAssertNil(slow.timeout)
        XCTAssertFalse(slow.hasLocked)
        XCTAssertNil(slow.errorText)
        let slowTimed = slow.withUpdatedTimeout(65)
        XCTAssertTrue(slowTimed.hasLocked)
        XCTAssertEqual(slowTimed.errorText, slowModeTooltipText(65))
        let mid = MessageId(peerId: u1.id, namespace: 0, id: 5)
        let slowSending = slow.withUpdatedSendingIds([mid])
        XCTAssertTrue(slowSending.hasLocked)
        XCTAssertEqual(slowSending.errorText, "SlowMulti")
        XCTAssertEqual(slow.withUpdatedValidUntil(200).validUntil, 200)

        for (raw, expected) in [("disabled", VideoCallsConfiguration.VideoCallsSupport.disabled), ("full", .full), ("only_video", .onlyVideo), ("other", .full)] {
            var appConfig = AppConfiguration.defaultValue
            appConfig.data = JSON(dictionary: ["video_calls_support": raw])
            let cfg = VideoCallsConfiguration(appConfiguration: appConfig)
            XCTAssertEqual(cfg.videoCallsSupport, expected)
        }
        XCTAssertEqual(VideoCallsConfiguration(appConfiguration: AppConfiguration.defaultValue).videoCallsSupport, .full)

        XCTAssertNil(ChatFocusTarget(messageId: nil))
        XCTAssertEqual(ChatFocusTarget(messageId: mid)?.messageId, mid)
        let targetQ = ChatFocusTarget(messageId: mid, quote: EngineMessageReplyQuote(text: "abc", offset: 4, entities: [], media: nil))
        XCTAssertEqual(targetQ.range, NSRange(location: 4, length: 3))
        XCTAssertNil(ChatFocusTarget(messageId: mid, quote: EngineMessageReplyQuote(text: "", offset: 4, entities: [], media: nil)).range)
        let searchMessage = makeMessage(5, text: "found")
        let searchTarget = ChatFocusTarget(searchMessage: searchMessage)
        XCTAssertEqual(searchTarget.messageId, searchMessage.id)
        XCTAssertEqual(searchTarget.searchMessage, searchMessage)
        XCTAssertNil(searchTarget.string)

        let starsR = ContextReaction.stars(file: emojiFile, isSelected: true)
        XCTAssertEqual(starsR.fileId, 10)
        XCTAssertTrue(starsR.isSelected)
        XCTAssertEqual(starsR.value, .stars)
        XCTAssertNil(starsR.appearAnimation)
        let fSel = makeFile(12), fApp = makeFile(13)
        let builtinR = ContextReaction.builtin(value: .builtin("🔥"), staticFile: emojiFile, selectFile: fSel, appearFile: fApp, isSelected: false)
        XCTAssertEqual(builtinR.selectedAnimation?.fileId.id, 12)
        XCTAssertEqual(builtinR.appearAnimation?.fileId.id, 13)
        XCTAssertEqual(builtinR.value, .builtin("🔥"))
        let customR = ContextReaction.custom(value: .custom(99), fileId: 99, nil, isSelected: true)
        XCTAssertEqual(customR.fileId, 99)
        XCTAssertNil(customR.file)

        XCTAssertNil(ResolvePeerResult.progress.result)
        XCTAssertTrue(ResolvePeerResult.progress.isValueEqual(to: .progress))
        XCTAssertFalse(ResolvePeerResult.progress.isValueEqual(to: .result(nil)))
        XCTAssertTrue(ResolvePeerResult.result(EnginePeer(u1)).isValueEqual(to: .result(EnginePeer(u1))))
        XCTAssertFalse(ResolvePeerResult.result(EnginePeer(u1)).isValueEqual(to: .result(EnginePeer(u2))))
        XCTAssertEqual(PeerEquatable(u1), PeerEquatable(peer: u1))
        XCTAssertNil(PeerEquatable(nil))

        let reqA = RequestWebViewResult(flags: [], queryId: 1, url: "https://t.me", keepAliveSignal: nil)
        let reqB = RequestWebViewResult(flags: [], queryId: 1, url: "https://t.me", keepAliveSignal: nil)
        let reqC = RequestWebViewResult(flags: [], queryId: 2, url: "https://t.me", keepAliveSignal: nil)
        XCTAssertTrue(reqA.isValueEqual(to: reqB))
        XCTAssertFalse(reqA.isValueEqual(to: reqC))

        XCTAssertEqual(CurrencyAmount.Currency.stars.stringValue, "XTR")
        XCTAssertEqual(CurrencyAmount.Currency.ton.stringValue, "TON")
        XCTAssertEqual(CurrencyAmount.Currency("TON"), .ton)
        XCTAssertEqual(CurrencyAmount.Currency("XTR"), .stars)
        XCTAssertEqual(CurrencyAmount.Currency("USD"), .stars)
        XCTAssertFalse(CurrencyAmount(amount: StarsAmount(value: 15, nanos: 0), currency: .stars).fullyFormatted.isEmpty)
    }

    func testCombinedPeersFollowReplacedAndRenamedPeers() {
        let recent = Promise<[Peer]>([makeUser(1), makeUser(2)])
        let frequent = Promise<[Peer]>([makeUser(2), makeUser(3)])
        var received: [[Peer]] = []
        let disposable = combinedPeers(recent.get(), frequent.get()).start(next: { received.append($0) })
        defer { disposable.dispose() }
        func ids(_ peers: [Peer]?) -> [Int64]? { peers?.map { $0.id.id._internalGetInt64Value() } }

        XCTAssertEqual(ids(received.last), [1, 2, 3])
        recent.set(.single([makeUser(4), makeUser(1)]))
        XCTAssertEqual(ids(received.last), [4, 1, 2, 3])
        recent.set(.single([makeUser(5), makeUser(4)]))
        XCTAssertEqual(ids(received.last), [5, 4, 2, 3])
        recent.set(.single([makeUser(5, first: "New"), makeUser(4)]))
        XCTAssertEqual((received.last?.first as? TelegramUser)?.firstName, "New")
        XCTAssertEqual(received.count, 4)
        recent.set(.single([makeUser(5, first: "New"), makeUser(4)]))
        XCTAssertEqual(received.count, 4)
    }

    func testChatListFilterFormattingMessagesAndEntries() {
        let data = ChatListFilterData(isShared: false, hasSharedLinks: false, categories: .contacts, excludeMuted: false, excludeRead: false, excludeArchived: false, includePeers: .init(), excludePeers: [], color: nil)
        let filter = ChatListFilter.filter(id: 2, title: ChatFolderTitle(text: "Work", entities: [], enableAnimations: true), emoticon: "💼", data: data)
        XCTAssertTrue(ChatListFilter.allChats.isAllChats)
        XCTAssertNil(ChatListFilter.allChats.data)
        XCTAssertFalse(ChatListFilter.allChats.title.isEmpty)
        XCTAssertFalse(ChatListFilter.allChats.enableAnimations)
        XCTAssertNil(ChatListFilter.allChats.emoticon)
        XCTAssertEqual(ChatListFilter.allChats.withUpdatedData(data), .allChats)
        XCTAssertFalse(filter.isAllChats)
        XCTAssertEqual(filter.title, "Work")
        XCTAssertTrue(filter.enableAnimations)
        XCTAssertEqual(filter.emoticon, "💼")
        XCTAssertEqual(filter.withUpdatedData(data).data, data)

        XCTAssertNotEqual(String.stringForShortCallDurationSeconds(for: 45), String.stringForShortCallDurationSeconds(for: 125))
        XCTAssertNil(decodeTinyThumbnail(data: Data([0, 10, 10])))
        let tiny = decodeTinyThumbnail(data: Data([1, 20, 30, 0xAA, 0xBB]))
        XCTAssertNotNil(tiny)
        XCTAssertEqual(tiny?[164], 20)
        XCTAssertEqual(tiny?[166], 30)

        let u1 = makeUser(1, first: "Alice"), u1Renamed = makeUser(1, first: "Bob")
        let assocA = makeMessage(10, text: "a")
        let assocB = makeMessage(10, stableVersion: 2, text: "b")
        let m1 = makeMessage(1, peers: SimpleDictionary([u1.id: u1]), assoc: SimpleDictionary([assocA.id: assocA]))
        let m1Copy = makeMessage(1, peers: SimpleDictionary([u1.id: u1]), assoc: SimpleDictionary([assocA.id: assocA]))
        let m1DiffPeer = makeMessage(1, peers: SimpleDictionary([u1.id: u1Renamed]), assoc: SimpleDictionary([assocA.id: assocA]))
        let m1DiffAssoc = makeMessage(1, peers: SimpleDictionary([u1.id: u1]), assoc: SimpleDictionary([assocB.id: assocB]))
        XCTAssertTrue(isEqualMessages(m1, m1))
        XCTAssertTrue(isEqualMessages(m1, m1Copy))
        XCTAssertFalse(isEqualMessages(m1, m1DiffPeer))
        XCTAssertFalse(isEqualMessages(m1, m1DiffAssoc))

        let updateMsg = makeMessage(1, peerId: servicePeerId, namespace: Namespaces.Message.Local, text: "11.2 (260000)\nNotes", attrs: [TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: 0 ..< 13, type: .Bold)])])
        XCTAssertEqual(AppUpdateMessage.text(of: updateMsg), "11.2 (260000)\nNotes")
        let nonUpdate = makeMessage(2, peerId: servicePeerId, namespace: Namespaces.Message.Local, text: "Hello\nWorld")
        XCTAssertNil(AppUpdateMessage.text(of: nonUpdate))

        let now = Date()
        let cal = Calendar(identifier: .gregorian)
        let todayB = TelegramBirthday(day: Int32(cal.component(.day, from: now)), month: Int32(cal.component(.month, from: now)), year: 1995)
        XCTAssertTrue(todayB.isToday)
        XCTAssertFalse(todayB.isTomorrow())
        XCTAssertFalse(todayB.isYesterday())
        XCTAssertTrue(todayB.isEligble)
        XCTAssertNotNil(todayB.dateForPicker)
        XCTAssertNotNil(todayB.yearsSince())
        XCTAssertNil(TelegramBirthday(day: 31, month: 2, year: 2000).dateForPicker)

        for month in 1 ... 12 {
            var comps = DateComponents(year: 2037, month: month, day: 15, hour: 12, minute: 30)
            comps.timeZone = TimeZone(secondsFromGMT: 0)
            let ts = Int32(cal.date(from: comps)!.timeIntervalSince1970)
            XCTAssertFalse(stringForMediumDate(timestamp: ts).isEmpty)
            XCTAssertFalse(stringForFullDate(timestamp: ts).isEmpty)
            XCTAssertFalse(stringForDate(timestamp: ts).isEmpty)
        }

        XCTAssertEqual(normalizedEmojiKeywordQuery("  Hi   There "), "hi there")
        var matches: [String] = []
        _ = searchEmojiKeywordMatches(query: "cat", languageCodes: ["en-US"], completeMatch: false) { _, _, _ in
            .single([EmojiKeywordSearchEntry(keyword: "cat", emoticons: ["🐱", "🐈", "🐱"])])
        }.start(next: { matches = $0 })
        XCTAssertEqual(matches, ["🐱", "🐈"])
    }
}
