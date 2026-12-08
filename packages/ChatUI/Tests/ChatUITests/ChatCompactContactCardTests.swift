import AppKit
import BuildConfig
import CaptureExclusion
import ChatHistoryModel
import ChatModeTypes
import ColorPalette
import DiceCache
import FetchManager
import HostedRows
import InAppSettings
import InlineStickerLayer
import InlineStickers
import InputDataUI
import LoomCore
import LoomUI
import MtProtoKit
import OpenSSLEncryption
import Postbox
import Reactions
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import XCTest
@testable import ChatUI

final class ChatCompactContactCardTests: XCTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let contactId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        LinkHooks.install(.init(callbackLink: { text, _ in text }, globalLinkExecutor: { TextViewInteractions() },
                                openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { _, text in text },
                                linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
        ChatHistoryUIHooks.install(.init(
            peerInfoLink: { _, _, _, _, _, _ in "" },
            followResolvedNameLink: { _, _, _, _, _, _, _ in "" },
            botCommandLink: { command, _ in command },
            codeLink: { code, _ in code },
            hashtagLink: { hashtag, _ in hashtag },
            externalLink: { _, _ in fatalError() },
            giftLink: { _, _, _ in fatalError() },
            inAppLink: { _, _, _, _, _, _, _, _, _ in fatalError() },
            executeLink: { _ in },
            detectLinks: { _, _, _, _, _, _, _, _, _, _ in },
            copyContextText: { _ in "" },
            applyCodeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in },
            generateSyntaxThemeParams: { _, _, _ in [:] },
            makeShareMessageModal: { _, _ in nil },
            makeShareGroupedMessagesModal: { _, _, _ in nil },
            pushReactionPeerInfo: { _, _, _, _ in },
            pushEditPeerInfo: { _, _, _ in },
            openTopic: { _, _, _, _ in .complete() },
            makeChannelParticipantController: { _, _, _ in nil },
            participantModerationMenuItems: { _, _, _, _ in [] },
            makeFragmentAdsInfoController: { _, _, _ in nil },
            makeRichMessageTranslateModal: { _, _, _, _, _, _, _, _, _ in nil },
            makePollTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeMessageTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeSelectedTextTranslateModal: { _, _, _, _, _, _, _ in nil },
            makeTranscriptionTranslateModal: { _, _, _, _, _, _, _ in nil },
            communityFilterCategories: { _ in .single([:]) },
            chatListFilterPredicate: { _, _ in nil },
            chatListFilterIsAllChats: { _ in false },
            forumChatListItems: { _, _ in .single([]) },
            makeDownloadSearch: { _ in },
            folderEmoticonDrawable: { _ in fatalError() },
            makeForwardMessagesObject: { _, _, _, _ in fatalError() },
            antiSpamBotConfiguration: { _ in fatalError() },
            checkForUpdates: {},
            navigateToScheduledChat: { _, _, _ in },
            messageNewReactions: { _, _, _ in
                XCTFail("A preview reaction must not change the message")
                return []
            },
            makeReactionsWindow: { _, _, _, _, _, _, _ in fatalError() },
            currencyAmount: { _, amount, _ in amount },
            currentCountriesConfiguration: { _ in fatalError() },
            reactionSettings: { _ in .default },
            chatListFilterTitle: { _ in "" },
            emptyChatControllerType: { ViewController.self },
            wallet: nil,
            richText: nil
        ))
    }

    func testContactWithoutAPhoneNumberStillBuildsACardWithoutAPhoneLine() throws {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "", peerId: contactId, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        XCTAssertNil(card.phone)
        XCTAssertEqual(card.phoneWidth, 0)
        XCTAssertEqual(card.name.attributedString.string, "Ada Lovelace")
        XCTAssertNotNil(card.actionText)
        XCTAssertGreaterThan(card.contentSize.width, 70)
    }

    func testContactWithoutNameAndPhoneStillBuildsACard() throws {
        let contact = TelegramMediaContact(firstName: "", lastName: "", phoneNumber: "", peerId: contactId, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        XCTAssertNil(card.phone)
        XCTAssertFalse(card.name.attributedString.string.isEmpty)
    }

    func testContactWithoutANameShowsThePhoneNumberAsTheName() throws {
        let contact = TelegramMediaContact(firstName: "", lastName: "", phoneNumber: "+15550100", peerId: nil, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        XCTAssertEqual(card.name.attributedString.string.filter(\.isNumber), "15550100")
    }

    func testLongNameAndPhoneTruncateInsteadOfDroppingTheCard() throws {
        let contact = TelegramMediaContact(firstName: String(repeating: "Wolfeschlegelstein", count: 6), lastName: "Hausen",
                                           phoneNumber: "+155501000000000000000000000000000000", peerId: contactId, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        let fitted = try XCTUnwrap(card.fitted(blockWidth: 200))
        XCTAssertLessThanOrEqual(fitted.name.layoutSize.width, 150.5)
        XCTAssertLessThanOrEqual(try XCTUnwrap(fitted.phone).layoutSize.width, 150.5)
        XCTAssertLessThanOrEqual(fitted.contentSize.width, 220.5)
        let wide = try XCTUnwrap(fitted.fitted(blockWidth: 2000))
        XCTAssertEqual(wide.name.layoutSize.width, card.name.layoutSize.width, accuracy: 0.5)
    }

    func testSharedContactWhoseUserIsNotInTheMessagePeersStillHasACard() {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        let sent = message(contact, includeContactPeer: false)
        XCTAssertTrue(ChatCompactContactCard.handles(sent))
        let peer = ChatCompactContactCard.cardPeer(contact, name: "Ada Lovelace", message: sent)
        XCTAssertEqual(peer.id, contactId)
        XCTAssertEqual((peer as? TelegramUser)?.firstName, "Ada")
        XCTAssertEqual((peer as? TelegramUser)?.lastName, "Lovelace")
        XCTAssertEqual((peer as? TelegramUser)?.phone, "+15550100")
    }

    func testSharedContactUsesTheResolvedUserWhenPresent() {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        let received = message(contact, includeContactPeer: true)
        XCTAssertTrue(ChatCompactContactCard.handles(received))
        XCTAssertEqual((ChatCompactContactCard.cardPeer(contact, name: "Ada Lovelace", message: received) as? TelegramUser)?.username, "ada")
    }

    func testVCardContactWithoutAUserKeepsAPlaceholderPeer() {
        let contact = TelegramMediaContact(firstName: "Card", lastName: "Only", phoneNumber: "+15550122", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")
        let card = message(contact, includeContactPeer: false)
        XCTAssertTrue(ChatCompactContactCard.handles(card))
        XCTAssertEqual(ChatCompactContactCard.cardPeer(contact, name: "Card Only", message: card).id.id._internalGetInt64Value(), 0)
    }

    func testSharedUsersNameHasNoLinkSoEveryTapOpensTheChatAndStillLaysOutAsOneLine() throws {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        XCTAssertEqual(card.name.host.lines.count, 1)
        XCTAssertGreaterThan(card.name.layoutSize.width, 0)
        XCTAssertFalse(hasLink(card.name.attributedString))
        XCTAssertEqual(card.name.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .systemBlue)
        XCTAssertEqual(card.name.attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, card.color.main)
    }

    func testAContactWithoutAPhoneDoesNotForceTheTimeOntoItsOwnLine() throws {
        let short = TelegramMediaContact(firstName: "Bob", lastName: "", phoneNumber: "", peerId: contactId, vCardData: nil)
        let long = TelegramMediaContact(firstName: String(repeating: "Bobbington", count: 6), lastName: "", phoneNumber: "", peerId: contactId, vCardData: nil)
        let right = ChatCompactRowGeometry.Right(date: CGSize(width: 50, height: 12), state: CGSize(width: 14, height: 12), read: nil)
        func height(_ contact: TelegramMediaContact) throws -> CGFloat {
            let card = try XCTUnwrap(build(contact))
            let fitted = try XCTUnwrap(card.fitted(blockWidth: 480))
            return try XCTUnwrap(ChatCompactCardGeometry.contact(fitted, rowWidth: 600, isIncoming: false, chrome: .none, right: right)).height
        }
        XCTAssertEqual(try height(short), try height(long), accuracy: 0.5)
    }

    func testLinkedNameTruncatesToOneLineInANarrowBubble() throws {
        let contact = TelegramMediaContact(firstName: String(repeating: "Wolfeschlegelstein", count: 4), lastName: "Hausen",
                                           phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        let card = try XCTUnwrap(build(contact))
        let fitted = try XCTUnwrap(card.fitted(blockWidth: 200))
        XCTAssertEqual(fitted.name.host.lines.count, 1)
        XCTAssertLessThanOrEqual(fitted.name.layoutSize.width, 150.5)
    }

    func testWithoutLinksKeepsFontAndColorAndDropsOnlyTheLink() {
        let text = NSMutableAttributedString(string: "Ada", attributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: NSColor.red])
        text.addAttribute(.link, value: "x", range: NSRange(location: 0, length: 3))
        let plain = ChatCompactTextLayout.withoutLinks(text)
        XCTAssertFalse(hasLink(plain))
        XCTAssertNotNil(plain.attribute(.font, at: 0, effectiveRange: nil))
        XCTAssertEqual(plain.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .red)
        XCTAssertTrue(hasLink(text))
    }

    func testPendingAndFailedOutgoingContactsAreStillContactMessages() {
        let contact = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        for flags: MessageFlags in [.Unsent, .Failed, [.Unsent, .Sending]] {
            let pending = message(contact, includeContactPeer: true, namespace: Namespaces.Message.Local, flags: flags)
            XCTAssertTrue(ChatCompactContactCard.handles(pending))
            XCTAssertEqual(ChatCompactContactCard.cardPeer(contact, name: "Ada Lovelace", message: pending).id, contactId)
        }
    }

    func testSharingYourOwnContactBuildsACardForYourOwnUser() throws {
        let own = TelegramMediaContact(firstName: "Me", lastName: "Myself", phoneNumber: "+15550001", peerId: chatId, vCardData: nil)
        let card = try XCTUnwrap(build(own))
        XCTAssertEqual(card.actionText, L.chat.contactSendMessage)
        XCTAssertEqual(card.peer.id, chatId)
    }

    func testVCardOnlyContactHasViewContactAndNoPeerLink() throws {
        let contact = TelegramMediaContact(firstName: "Card", lastName: "Only", phoneNumber: "+15550122", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")
        let card = try XCTUnwrap(build(contact))
        XCTAssertEqual(card.actionText, L.chat.viewContact)
        XCTAssertFalse(hasLink(card.name.attributedString))
    }

    private func hasLink(_ text: NSAttributedString) -> Bool {
        var found = false
        text.enumerateAttribute(.link, in: NSRange(location: 0, length: text.length), options: []) { value, _, _ in
            if value != nil { found = true }
        }
        return found
    }

    private func build(_ contact: TelegramMediaContact) -> ChatCompactContactCard? {
        let sent = message(contact, includeContactPeer: false)
        let name = ChatCompactContactCard.displayName(contact)
        return ChatCompactContactCard.build(contact: contact, message: sent, peer: ChatCompactContactCard.cardPeer(contact, name: name, message: sent),
                                            color: PeerNameColors.Colors(main: .systemBlue, secondary: nil, tertiary: nil), textColor: .black)
    }

    private func user(_ id: PeerId, name: String, username: String? = nil) -> TelegramUser {
        TelegramUser(id: id, accessHash: nil, firstName: name, lastName: nil, username: username, phone: nil, photo: [], botInfo: nil, restrictionInfo: nil,
                     flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                     profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private func message(_ contact: TelegramMediaContact, includeContactPeer: Bool, namespace: MessageId.Namespace = Namespaces.Message.Cloud, flags: MessageFlags = []) -> Message {
        let chat = user(chatId, name: "Chat")
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[chatId] = chat
        if includeContactPeer { peers[contactId] = user(contactId, name: "Ada", username: "ada") }
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: chatId, namespace: namespace, id: 1),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: flags, tags: [],
                       globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: [], media: [contact],
                       peers: peers, associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }
}
