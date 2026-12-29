import PeerDisplayName
import TelegramCore
import XCTest
@testable import TelegramUtils

final class PeerDisplayTests: XCTestCase {
    private let group = EnginePeer.Id(namespace: Namespaces.Peer.CloudGroup, id: ._internalFromInt64Value(2))

    func testDisplayLettersUseTheFirstGraphemeOfEachAvailableName() {
        XCTAssertEqual([("ßeta", "👩🏽‍🚀Name"), ("Alice", ""), (nil as String?, "Example")].map { peerDisplayLetters(user(firstName: $0.0, lastName: $0.1)) }, [["SS", "👩🏽‍🚀"], ["A"], ["E"]])
    }

    func testThePhotosOfAPersonAreKeptForEachAccount() {
        _ = updateCachedPeerPhotos(account: AccountRecordId(rawValue: 1), peerId: group, photos: [], cachedData: nil)
        XCTAssertEqual([1, 2].map { cachedPeerPhotos(account: AccountRecordId(rawValue: $0), peerId: group) != nil }, [true, false])
    }

    func testNamelessUsersUseTheLocalizedDeletedUserInitial() {
        let name = TelegramUtils.L.peer.deletedUser
        let expected = name.isEmpty ? [] : [name.prefix(1).uppercased()]
        XCTAssertEqual([nil, ""].map { peerDisplayLetters(user(firstName: $0, lastName: $0)) }, [expected, expected])
    }

    func testChannelDisplayLettersUseTheTitle() {
        XCTAssertEqual(["équipe", ""].map { peerDisplayLetters(channel(title: $0, flags: [])) }, [["É"], []])
    }

    func testOnlyNumbersThatAPeerIdKeepsAreTaken() {
        let kept: [Int64] = [Int64(Int32.min), 0, 1, 4294967296, 0x00ffffffffffffff], refused: [Int64] = [.min, Int64(Int32.min) - 1, 0x0100000000000000, .max]
        XCTAssertEqual((kept + refused).compactMap { EnginePeer.Id._optionalInternalFromInt64Value($0)?._internalGetInt64Value() }, kept)
    }

    func testOnlyAChannelWithTheForumFlagIsAChannelForum() {
        XCTAssertEqual([TelegramChannelFlags.isForum, .isMonoforum].map { peerIsChannelForum(channel(flags: $0)) }, [true, false])
        XCTAssertFalse(peerIsChannelForum(user(firstName: "Bot", lastName: nil, botInfo: BotUserInfo(flags: [.hasForum], inlinePlaceholder: nil))))
    }

    func testCompleteAndRawTitlesJoinOnlyTheNamePartsThatExist() {
        let samples: [(String?, String?, String?, String, String)] = [
            ("Ada", "Lovelace", nil, "Ada Lovelace", "Ada Lovelace"),
            ("", "Lovelace", nil, "Lovelace", "Lovelace"),
            ("Ada", "", nil, "Ada", "Ada"),
            ("", "", "1555", "", "1555"),
            ("", nil, "1555", "", "1555"),
            ("", nil, nil, "", " "),
            (nil, "", nil, "", " "),
            (nil, "Lovelace", nil, "Lovelace", "Lovelace"),
            (nil, nil, "1555", "", TelegramUtils.L.peer.deletedUser),
        ]
        for (first, last, phone, raw, displayed) in samples {
            let peer: EngineRawPeer = user(firstName: first, lastName: last, phone: phone)
            XCTAssertEqual(peer.rawDisplayTitle, raw, "\(String(describing: first)) \(String(describing: last)) \(String(describing: phone))")
            XCTAssertEqual(peer.displayTitle, displayed, "\(String(describing: first)) \(String(describing: last)) \(String(describing: phone))")
            XCTAssertEqual(PeerDisplayRule.title(peer), displayed)
        }
    }

    func testTheRuleAnswersTheSameForEveryKindOfPeer() {
        let hidden = user(firstName: "Hidden", lastName: nil, id: 2_666_000)
        XCTAssertTrue(hidden.id.isAnonymousSavedMessages)
        XCTAssertEqual(PeerDisplayRule.title(hidden), L.chatList.authorHidden)
        XCTAssertEqual(PeerDisplayRule.compact(hidden), L.chatList.authorHidden)
        let bot = user(firstName: "Helper", lastName: "Bot", botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil))
        XCTAssertEqual(PeerDisplayRule.title(bot), "Helper Bot")
        XCTAssertEqual(PeerDisplayRule.title(channel(title: "News", flags: [])), "News")
        XCTAssertEqual(PeerDisplayRule.title(channel(title: "", flags: [])), " ")
        XCTAssertEqual(PeerDisplayRule.raw(channel(title: "", flags: [])), "")
        let secret = TelegramSecretChat(id: EnginePeer.Id(namespace: Namespaces.Peer.SecretChat, id: ._internalFromInt64Value(5)), creationDate: 0, regularPeerId: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(6)), accessHash: 0, role: .creator, embeddedState: .active, messageAutoremoveTimeout: nil)
        XCTAssertEqual(PeerDisplayRule.title(secret), " ")
        XCTAssertEqual(secret.displayTitle, " ")
    }

    func testNamedAnswersNothingWhereTheTitleWouldBeABlankAndCanLeaveTheNumberOut() {
        XCTAssertEqual(PeerDisplayRule.named(user(firstName: "", lastName: nil)), "")
        XCTAssertEqual(PeerDisplayRule.named(channel(title: "", flags: [])), "")
        XCTAssertEqual(PeerDisplayRule.named(user(firstName: "", lastName: "", phone: "1555")), "1555")
        XCTAssertEqual(PeerDisplayRule.named(user(firstName: "", lastName: "", phone: "1555"), phone: false), "")
        XCTAssertEqual(PeerDisplayRule.named(user(firstName: "Ada", lastName: "Lovelace", phone: "1555"), phone: false), "Ada Lovelace")
        XCTAssertEqual(PeerDisplayRule.named(user(firstName: nil, lastName: nil, phone: "1555"), phone: false), TelegramUtils.L.peer.deletedUser)
    }

    func testCompactTitlesTakeTheFirstNameThenTheLastNameThenThePhone() {
        let samples: [(String?, String?, String?, String)] = [
            ("Ada", "Lovelace", nil, "Ada"),
            ("", "Lovelace", nil, "Lovelace"),
            (nil, "Lovelace", "1555", "Lovelace"),
            ("", "", "1555", "1555"),
            ("", nil, nil, " "),
            (nil, nil, "1555", "1555"),
            (nil, nil, nil, TelegramUtils.L.peer.deletedUser),
        ]
        for (first, last, phone, compact) in samples {
            let peer: EngineRawPeer = user(firstName: first, lastName: last, phone: phone)
            XCTAssertEqual(peer.compactDisplayTitle, compact)
            XCTAssertEqual(PeerDisplayRule.compact(peer), compact)
        }
        XCTAssertEqual(channel(title: "News", flags: []).compactDisplayTitle, "News")
    }

    func testFolderAndRepostObjectsKeepTheirOwnTitles() {
        XCTAssertEqual(TelegramFilterCategory(category: .contacts).displayTitle, TelegramUtils.L.chatList.filterContacts)
        XCTAssertEqual(TelegramFilterCategory(category: .contacts).compactDisplayTitle, TelegramUtils.L.chatList.filterContacts)
        XCTAssertEqual(TelegramFilterCategory(category: [.contacts, .bots]).displayTitle, " ")
    }

    func testFilterCategoryTitlesAreAvailableOnlyForSingleCategories() {
        XCTAssertEqual(TelegramFilterCategory(category: .contacts).displayTitle, TelegramUtils.L.chatList.filterContacts)
        XCTAssertEqual(TelegramFilterCategory(category: .premiumUsers).displayTitle, TelegramUtils.L.chatList.filterPremiumUsers)
        XCTAssertNil(TelegramFilterCategory(category: [.contacts, .bots]).displayTitle)
        XCTAssertNil(TelegramFilterCategory(category: []).icon)
    }

    func testUniquePeersKeepFirstOccurrencesInOrder() {
        let first = user(firstName: "Ada", lastName: nil)
        let second = channel(flags: [])
        XCTAssertEqual(uniquePeers(from: [first, second, first]).map(\.id), [first.id, second.id])
    }

    func testCompactDisplayTitlesSkipMissingPeersWithoutLeavingASeparator() {
        let ada = user(firstName: "Ada", lastName: nil, id: 1)
        let bob = user(firstName: "Bob", lastName: nil, id: 2)
        let missing = user(firstName: "Cy", lastName: nil, id: 3)
        let dict = EngineSimpleDictionary<EnginePeer.Id, EngineRawPeer>([ada.id: ada, bob.id: bob])
        XCTAssertEqual(peerCompactDisplayTitles([ada.id, bob.id, missing.id], dict), "Ada, Bob")
        XCTAssertEqual(peerCompactDisplayTitles([ada.id, bob.id, ada.id], dict), "Ada, Bob, Ada")
    }

    func testActivityLineTakesItsStringFromTheKindOfChat() throws {
        let ann = user(firstName: "Ann", lastName: "Lee", id: 5)
        let direct = try XCTUnwrap(ChatActivityPresentation.resolve((ann.id, [(ann, .recordingVoice)])))
        XCTAssertEqual(direct.text, TelegramUtils.L.peer.activityUserRecordingAudio)
        XCTAssertEqual(direct.fallbackText, direct.text)
        let inGroup = try XCTUnwrap(ChatActivityPresentation.resolve((group, [(ann, .recordingVoice)])))
        XCTAssertEqual(inGroup.text, TelegramUtils.L.peer.activityChatRecordingAudio(ann.compactDisplayTitle))
        XCTAssertEqual(inGroup.fallbackText, direct.text)
        XCTAssertNil(ChatActivityPresentation.resolve((group, []), includesCompactTitle: true))
        let two = (group, [(ann, PeerInputActivity.recordingVoice), (ann, .recordingVoice)] as [(EngineRawPeer, PeerInputActivity)])
        XCTAssertNil(ChatActivityPresentation.resolve(two)?.compactTitle)
        XCTAssertEqual(ChatActivityPresentation.resolve(two, includesCompactTitle: true)?.compactTitle, TelegramUtils.L.peer.activityChatMultiRecordingAudio1(ann.compactDisplayTitle, 1))
    }

    func testSendingAVideoMessageIsNotShownAsTyping() throws {
        let ann = user(firstName: "Ann", lastName: "Lee", id: 5), bo = user(firstName: "Bo", lastName: nil, id: 6)
        let direct = try XCTUnwrap(ChatActivityPresentation.resolve((ann.id, [(ann, .uploadingInstantVideo(progress: 1))])))
        XCTAssertEqual(direct.text, TelegramUtils.L.peer.activityUserSendingVideo)
        let inGroup = try XCTUnwrap(ChatActivityPresentation.resolve((group, [(ann, .uploadingInstantVideo(progress: 1))])))
        XCTAssertEqual(inGroup.text, TelegramUtils.L.peer.activityChatSendingVideo(ann.compactDisplayTitle))
        let several = try XCTUnwrap(ChatActivityPresentation.resolve((group, [(ann, .uploadingInstantVideo(progress: 1)), (bo, .uploadingInstantVideo(progress: 1))])))
        XCTAssertEqual(several.text, TelegramUtils.L.peer.activityChatMultiSendingVideo1(ann.displayTitle, 1))
        XCTAssertEqual(several.animation, .uploading)
    }

    func testActivityLinePicksItsAnimation() throws {
        let ann = user(firstName: "Ann", lastName: nil, id: 5), bo = user(firstName: "Bo", lastName: nil, id: 6)
        let expected: [(PeerInputActivity, ChatActivityAnimation)] = [
            (.typingText, .text), (.playingGame, .text), (.recordingVoice, .recording), (.recordingInstantVideo, .recording),
            (.uploadingFile(progress: 1), .uploading), (.uploadingPhoto(progress: 1), .uploading), (.uploadingVideo(progress: 1), .uploading),
            (.uploadingInstantVideo(progress: 1), .uploading),
            (.choosingSticker, .choosingSticker), (.seeingEmojiInteraction(emoticon: "👍"), .choosingSticker),
        ]
        for (activity, animation) in expected {
            XCTAssertEqual(try XCTUnwrap(ChatActivityPresentation.resolve((group, [(ann, activity)]))).animation, animation, "\(activity)")
        }
        XCTAssertEqual(try XCTUnwrap(ChatActivityPresentation.resolve((group, [(ann, .recordingVoice), (bo, .typingText)]))).animation, .text)
    }

    private func user(firstName: String?, lastName: String?, botInfo: BotUserInfo? = nil, phone: String? = nil, id: Int64 = 1) -> TelegramUser {
        return TelegramUser(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(id)),
                            accessHash: nil, firstName: firstName, lastName: lastName, username: nil, phone: phone,
                            photo: [], botInfo: botInfo, restrictionInfo: nil, flags: [], emojiStatus: nil,
                            usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                            profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func channel(title: String = "Channel", flags: TelegramChannelFlags) -> TelegramChannel {
        return TelegramChannel(id: EnginePeer.Id(namespace: Namespaces.Peer.CloudChannel, id: ._internalFromInt64Value(1)),
                               accessHash: nil, title: title, username: nil, photo: [], creationDate: 0, version: 0,
                               participationStatus: .member, info: .group(.init(flags: [])), flags: flags,
                               restrictionInfo: nil, adminRights: nil, bannedRights: nil, defaultBannedRights: nil,
                               usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil,
                               profileColor: nil, profileBackgroundEmojiId: nil, emojiStatus: nil,
                               approximateBoostLevel: nil, subscriptionUntilDate: nil, verificationIconFileId: nil,
                               sendPaidMessageStars: nil, linkedMonoforumId: nil)
    }
}
