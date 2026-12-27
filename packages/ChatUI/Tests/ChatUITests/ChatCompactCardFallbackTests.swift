import Foundation
import ChatCore
import InlineStickerLayer
import InputView
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import PlatformServices
import Colors
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testLinksWithOtherWordsAskBeforeTheyOpenTheirAddress() throws {
        var opened: [String] = []
        func open(_ link: Any) {
            switch link as? inAppLink {
            case let .external(url, confirm): opened.append("\(url) \(confirm)")
            case let .botCommand(command, send): send(command)
            default: XCTFail("\(link)")
            }
        }
        inAppLink.execute = { link, _ in open(link) }
        inAppLink.executeTracked = { link, _ in open(link) }
        defer { inAppLink.execute = { _, _ in }; inAppLink.executeTracked = nil }
        try cardContext { _, peer, interaction in
            installChatHistoryTestHooks()
            interaction.sendPlainText = { opened.append("sent \($0)") }
            interaction.reportFeedEvent = { _, _ in }
            for url in ["https://example.com/page", "/start"] {
                interaction.processRichTextButton(.init(title: "Open", titleWhenForwarded: nil, action: .url(url), style: nil), in: cardMessage(chat: peer, media: []))
            }
            XCTAssertEqual(opened, ["https://example.com/page true", "/start true"])

            let types: [MessageTextEntityType] = [.TextUrl(url: "/start"), .TextUrl(url: "/start"), .TextUrl(url: "/Start"), .TextUrl(url: "/start@lab_bot"), .BotCommand]
            let words = ["Photos", "/start", "/start", "/start", "/start"]
            let entities = types.enumerated().map { MessageTextEntity(range: $0.offset * 7 ..< $0.offset * 7 + 6, type: $0.element) }
            let text = plainTextMessage(chat: peer, text: words.joined(separator: " ")).withUpdatedAttributes([TextEntitiesMessageAttribute(entities: entities)])
            let plain: [RichText] = zip(types, words).map { type, words in
                if case let .TextUrl(url) = type { return .url(text: .plain(words), url: url, webpageId: nil) }
                return .textBotCommand(text: .plain(words))
            }
            let page = InstantPage(blocks: plain.map { .paragraph($0) }, media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let rich = plainTextMessage(chat: peer, id: 2, text: "").withUpdatedAttributes([RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)])
            for message in [text, rich] {
                opened = []
                let item = try XCTUnwrap(prepareRows([bubbleTestEntry(message, isRead: false)], interaction: interaction).first as? ChatCompactTextItem)
                let layout = try XCTUnwrap(item.textRowLayout(width: 460, textOffset: 0))
                item.textSpans.links.sorted { $0.range.location < $1.range.location }.forEach { open($0.value) }
                for text in layout.extras.texts {
                    guard let entry = text.richText else { continue }
                    for link in entry.links {
                        text.layout.interactions.processURL(ChatLoomDrawnRichTextHost.Link(item: link.value, displayed: (entry.label.string as NSString).substring(with: link.range)))
                    }
                }
                XCTAssertEqual(opened, ["/start true", "sent /start", "/Start true", "/start@lab_bot true", "sent /start"])
            }
        }
    }

    func testInvoiceGiveawayAndTodoCardFallbacksAndReplies() throws {
        try cardContext { context, peer, interaction in
            installChatHistoryTestHooks()
            func invoice(_ desc: String, photo: [TelegramMediaFileAttribute]? = nil) -> TelegramMediaInvoice {
                TelegramMediaInvoice(title: "Lab sneakers", description: desc, photo: photo.map { .init(resource: LocalFileMediaResource(fileId: 41), mimeType: "image/jpeg", size: 0, attributes: $0) },
                                     receiptMessageId: nil, currency: "XTR", totalAmount: 1999, startParam: "lab", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
            }
            let corners = ChatCompactInvoiceCard.corners(isIncoming: false, neighbors: .extracted, hasHeader: false)
            let headerCard = try XCTUnwrap(ChatCompactInvoiceCard.make(try XCTUnwrap(ChatCompactInvoiceCard.source(cardMessage(chat: peer, media: [invoice("Limited")]), interaction: interaction, presentation: theme, isIncoming: true)), blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: true, neighbors: .extracted, hasHeader: true)))
            let right = ChatCompactRowGeometry.Right(date: CGSize(width: 44, height: 14))
            let named = try XCTUnwrap(ChatCompactCardGeometry.invoice(headerCard, rowWidth: 460, isIncoming: true, chrome: .init(avatarInset: 36, headerHeight: 17, nameWidth: 80), right: right))
            let anon = try XCTUnwrap(ChatCompactCardGeometry.invoice(headerCard, rowWidth: 460, isIncoming: true, chrome: .none, right: right))
            XCTAssertTrue(headerCard.arguments == nil && named.contentFrame.minY > anon.contentFrame.minY && named.height > anon.height)

            let noSizeSource = try XCTUnwrap(ChatCompactInvoiceCard.source(cardMessage(chat: peer, media: [invoice("A pair", photo: [])]), interaction: interaction, presentation: theme, isIncoming: false))
            let noSizeCard = try XCTUnwrap(ChatCompactInvoiceCard.make(noSizeSource, blockWidth: 320, corners: corners))
            XCTAssertTrue(noSizeSource.photoSize == nil && noSizeCard.arguments == nil)
            let emptySource = try XCTUnwrap(ChatCompactInvoiceCard.source(cardMessage(id: 2, chat: peer, media: [invoice("")]), interaction: interaction, presentation: theme, isIncoming: false))
            XCTAssertTrue(!emptySource.text.string.hasSuffix("\n") && ChatCompactInvoiceCard.make(emptySource, blockWidth: 320, corners: corners) != nil)

            let original = cardMessage(id: 5, chat: peer, media: [])
            for photo in [nil, [TelegramMediaFileAttribute.ImageSize(size: PixelDimensions(width: 640, height: 400))]] as [[TelegramMediaFileAttribute]?] {
                let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(cardMessage(id: 6, chat: peer, media: [invoice("A pair", photo: photo)], replyTo: original), isRead: false), interaction: interaction, presentation: theme))
                _ = item.makeSize(460, oldWidth: 0)
                XCTAssertTrue(item.compactReply != nil && item.geometry?.drawable == true && (item.geometry?.height ?? 0) > 0)
            }
            let linkedSrc = try XCTUnwrap(ChatCompactInvoiceCard.source(cardMessage(chat: peer, media: [invoice("Details at https://example.com/shoes today")]), interaction: interaction, presentation: theme, isIncoming: false))
            XCTAssertEqual(linkedSrc.text.links.first?.range, (linkedSrc.text.string as NSString).range(of: "https://example.com/shoes"))
            let linkedCard = try XCTUnwrap(ChatCompactInvoiceCard.make(linkedSrc, blockWidth: 320, corners: corners))
            XCTAssertTrue(linkedCard.text.host.backgroundFills.isEmpty && ChatCompactInvoiceCard.makeList(linkedSrc, blockWidth: 320) != nil)

            let long = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(20)), name: String(repeating: "Wolfeschlegelstein", count: 8))
            let short = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(21)), name: "Lab")
            let missingId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(22))
            let giveaway = TelegramMediaGiveaway(flags: [], channelPeerIds: [long.id, missingId, short.id], countries: [], quantity: 3, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil)
            let gCard = try XCTUnwrap(ChatCompactGiveawayCard.make(try XCTUnwrap(ChatCompactGiveawayCard.source(cardMessage(chat: peer, media: [giveaway], peers: [long, short]), interaction: interaction, presentation: theme, isIncoming: false)), blockWidth: 400))
            XCTAssertEqual(gCard.channels.count, 2)
            XCTAssertTrue(gCard.channels.allSatisfy { $0.text.layoutSize.width <= gCard.contentSize.width - 46 + 0.5 })
            let results = TelegramMediaGiveawayResults(flags: [], launchMessageId: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), additionalChannelsCount: 0, winnersPeerIds: [long.id, missingId], winnersCount: 2, unclaimedCount: 0, prize: .premium(months: 3), untilDate: 1_900_000_000, prizeDescription: nil)
            XCTAssertEqual(try XCTUnwrap(ChatCompactGiveawayCard.make(try XCTUnwrap(ChatCompactGiveawayCard.source(cardMessage(id: 2, chat: peer, media: [results], peers: [long]), interaction: interaction, presentation: theme, isIncoming: false)), blockWidth: 400)).channels.count, 1)
            let gReply = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: bubbleTestEntry(cardMessage(id: 6, chat: peer, media: [giveaway], replyTo: original), isRead: false), interaction: interaction, presentation: theme))
            _ = gReply.makeSize(460, oldWidth: 0)
            XCTAssertTrue(gReply.compactReply != nil && gReply.geometry?.drawable == true && (gReply.geometry?.height ?? 0) > 0)

            let emojiTodo = TelegramMediaTodo(flags: [], text: "\u{1F600}\u{1F600} plan", textEntities: [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 9_001))],
                                              items: [.init(text: "\u{1F600} Book", entities: [.init(range: 0 ..< 2, type: .CustomEmoji(stickerPack: nil, fileId: 9_002))], id: 1)], completions: [])
            let emojiCard = try XCTUnwrap(ChatCompactTodoCard.make(try XCTUnwrap(ChatCompactTodoCard.source(cardMessage(chat: peer, media: [emojiTodo]), context: context, presentation: theme, isIncoming: false)), blockWidth: 320))
            XCTAssertTrue((emojiCard.title as? TelegramTextLayout)?.embeddedItems.count == 1 && (emojiCard.options[0].name as? TelegramTextLayout)?.embeddedItems.count == 1)
            let groupTodo = TelegramMediaTodo(flags: [.othersCanComplete], text: "Trip", textEntities: [], items: [.init(text: "Book", entities: [], id: 1), .init(text: "Pack", entities: [], id: 2)],
                                              completions: [.init(id: 1, date: 1_800_000_000, completedBy: long.id), .init(id: 2, date: 1_800_000_000, completedBy: missingId)])
            let todoCard = try XCTUnwrap(ChatCompactTodoCard.make(try XCTUnwrap(ChatCompactTodoCard.source(cardMessage(chat: peer, media: [groupTodo], peers: [long]), context: context, presentation: theme, isIncoming: false)), blockWidth: 320))
            XCTAssertLessThanOrEqual(try XCTUnwrap(todoCard.options[0].author).layoutSize.width, 320 - ChatCompactTodoCard.leftOptionInset + 0.5)
            XCTAssertNil(todoCard.options[1].author)
        }
    }
}

final class ChatCompactContactCardTests: XCTestCase {
    private let chatId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
    private let contactId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(77))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
        installChatHistoryTestHooks()
    }

    private func message(_ contact: TelegramMediaContact, includePeer: Bool = false, namespace: MessageId.Namespace = Namespaces.Message.Cloud, flags: MessageFlags = []) -> Message {
        var peers = SimpleDictionary<PeerId, Peer>([chatId: makeChatTestUser(id: chatId, firstName: "Chat")])
        if includePeer { peers[contactId] = makeChatTestUser(id: contactId, firstName: "Ada", username: "ada") }
        return makeChatTestMessage(stableId: 1, id: MessageId(peerId: chatId, namespace: namespace, id: 1), timestamp: 1, flags: flags, media: [contact], peers: peers)
    }

    private func build(_ contact: TelegramMediaContact) -> ChatCompactContactCard? {
        let msg = message(contact)
        let name = ChatCompactContactCard.displayName(contact)
        return ChatCompactContactCard.build(contact: contact, message: msg, peer: ChatCompactContactCard.cardPeer(contact, name: name, message: msg),
                                            color: .init(main: Platform.current.application.systemColor(.blue, appearance: nil)), textColor: .black)
    }

    func testContactCardFieldsTruncationPeerResolutionAndActions() throws {
        let noPhone = try XCTUnwrap(build(.init(firstName: "Ada", lastName: "Lovelace", phoneNumber: "", peerId: contactId, vCardData: nil)))
        XCTAssertTrue(noPhone.phone == nil && noPhone.phoneWidth == 0 && noPhone.name.value.string == "Ada Lovelace" && noPhone.actionText != nil && noPhone.contentSize.width > 70)
        let blank = try XCTUnwrap(build(.init(firstName: "", lastName: "", phoneNumber: "", peerId: contactId, vCardData: nil)))
        XCTAssertTrue(blank.phone == nil && !blank.name.value.string.isEmpty)
        XCTAssertEqual(try XCTUnwrap(build(.init(firstName: "", lastName: "", phoneNumber: "+15550100", peerId: nil, vCardData: nil))).name.value.string.filter(\.isNumber), "15550100")

        let long = try XCTUnwrap(build(.init(firstName: String(repeating: "Wolfeschlegelstein", count: 6), lastName: "Hausen", phoneNumber: "+155501000000000000000000000000000000", peerId: contactId, vCardData: nil)))
        let fitted = try XCTUnwrap(long.fitted(blockWidth: 200))
        let fittedPhone = try XCTUnwrap(fitted.phone)
        XCTAssertTrue(fitted.name.host.lines.count == 1 && fitted.name.layoutSize.width <= 150.5 && fittedPhone.layoutSize.width <= 150.5 && fitted.contentSize.width <= 220.5)
        XCTAssertEqual(try XCTUnwrap(fitted.fitted(blockWidth: 2000)).name.layoutSize.width, long.name.layoutSize.width, accuracy: 0.5)

        let shared = TelegramMediaContact(firstName: "Ada", lastName: "Lovelace", phoneNumber: "+15550100", peerId: contactId, vCardData: nil)
        let standard = try XCTUnwrap(build(shared))
        XCTAssertTrue(standard.name.host.lines.count == 1 && standard.name.value.linkRuns.isEmpty && standard.name.value.color(at: 0) == standard.color.main)

        let right = ChatCompactRowGeometry.Right(date: CGSize(width: 50, height: 12), state: CGSize(width: 14, height: 12), read: nil)
        func height(_ first: String) throws -> CGFloat {
            try XCTUnwrap(ChatCompactCardGeometry.contact(try XCTUnwrap(try XCTUnwrap(build(.init(firstName: first, lastName: "", phoneNumber: "", peerId: contactId, vCardData: nil))).fitted(blockWidth: 480)), rowWidth: 600, isIncoming: false, chrome: .none, right: right)).height
        }
        XCTAssertEqual(try height("Bob"), try height(String(repeating: "Bobbington", count: 6)), accuracy: 0.5)

        let missingPeerMsg = message(shared, includePeer: false)
        let fallbackPeer = ChatCompactContactCard.cardPeer(shared, name: "Ada Lovelace", message: missingPeerMsg) as? TelegramUser
        XCTAssertTrue(ChatCompactContactCard.handles(missingPeerMsg) && fallbackPeer?.id == contactId && fallbackPeer?.firstName == "Ada" && fallbackPeer?.phone == "+15550100")
        XCTAssertEqual((ChatCompactContactCard.cardPeer(shared, name: "Ada Lovelace", message: message(shared, includePeer: true)) as? TelegramUser)?.username, "ada")
        for flags: MessageFlags in [.Unsent, .Failed, [.Unsent, .Sending]] {
            let pending = message(shared, includePeer: true, namespace: Namespaces.Message.Local, flags: flags)
            XCTAssertTrue(ChatCompactContactCard.handles(pending) && ChatCompactContactCard.cardPeer(shared, name: "Ada Lovelace", message: pending).id == contactId)
        }
        let own = try XCTUnwrap(build(.init(firstName: "Me", lastName: "Myself", phoneNumber: "+15550001", peerId: chatId, vCardData: nil)))
        XCTAssertTrue(own.actionText == ChatUI.L.chat.contactSendMessage && own.peer.id == chatId)
        let vcard = TelegramMediaContact(firstName: "Card", lastName: "Only", phoneNumber: "+15550122", peerId: nil, vCardData: "BEGIN:VCARD\nEND:VCARD")
        let vcardCard = try XCTUnwrap(build(vcard))
        XCTAssertTrue(ChatCompactContactCard.handles(message(vcard)) && ChatCompactContactCard.cardPeer(vcard, name: "Card Only", message: message(vcard)).id.id._internalGetInt64Value() == 0)
        XCTAssertTrue(vcardCard.actionText == ChatUI.L.chat.viewContact && vcardCard.name.value.linkRuns.isEmpty)
    }
}
