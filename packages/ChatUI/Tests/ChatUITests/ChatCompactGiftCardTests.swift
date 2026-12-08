import AppKit
import ChatHistoryModel
import ChatModeTypes
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
import UniqueGiftBackground
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func giftEntry(_ action: TelegramMediaActionType, incoming: Bool = true, bubble: Bool = true, in context: MediaModeTestContext)
        throws -> (item: ChatCompactGiftCardItem?, entry: ChatHistoryEntry, interaction: ChatInteraction, message: Message) {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
        var peers = SimpleDictionary<PeerId, Peer>()
        peers[peer.id] = peer
        let author: Peer = incoming ? peer : user(context.peerId, name: "Me")
        peers[author.id] = author
        let message = Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), globallyUniqueId: nil,
                              groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1_800_000_000, flags: incoming ? [.Incoming] : [], tags: [], globalTags: [],
                              localTags: [], customTags: [], forwardInfo: nil, author: author, text: "", attributes: [], media: [TelegramMediaAction(action: action)], peers: peers,
                              associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
        let entry = ChatHistoryEntry.MessageEntry(message, message.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let item = ChatCompactGiftCardItem.makeGift(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme)
        _ = item?.makeSize(460, oldWidth: 0)
        return (item, entry, interaction, message)
    }

    private func starGiftAction(animated: Bool = false, peerId: PeerId? = nil, limited: Bool = false) -> TelegramMediaActionType {
        var attributes: [TelegramMediaFileAttribute] = [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)]
        if animated {
            attributes.append(.Video(duration: 2, size: PixelDimensions(width: 512, height: 512), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil))
        }
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_800_001), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_800_001),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: animated ? "video/webm" : "image/webp", size: 100,
                                     attributes: attributes, alternativeRepresentations: [])
        let gift = StarGift.Gift(id: 9_800_001, title: "Cupcake", file: file, price: 100, convertStars: 50, availability: limited ? StarGift.Gift.Availability(remains: 3, total: 100, resale: 0, minResaleStars: nil) : nil, soldOut: nil, flags: [], upgradeStars: nil,
                                 releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil,
                                 upgradeVariantsCount: nil, background: nil)
        return .starGift(gift: .generic(gift), convertStars: 50, text: nil, entities: nil, nameHidden: false, savedToProfile: false, converted: false, upgraded: false,
                         canUpgrade: false, upgradeStars: nil, isRefunded: false, isPrepaidUpgrade: false, upgradeMessageId: nil, peerId: peerId, senderId: nil, savedId: nil,
                         prepaidUpgradeHash: nil, giftMessageId: nil, upgradeSeparate: false, isAuctionAcquired: false, toPeerId: nil, number: nil)
    }

    func testStarGiftIsACardWithStickerTextAndButton() throws {
        try withContext { context in
            for (bubble, animated) in [(true, false), (false, false), (true, true)] {
                let row = try giftEntry(starGiftAction(animated: animated), bubble: bubble, in: context)
                let item = try XCTUnwrap(row.item)
                XCTAssertGreaterThanOrEqual(item.height, item.data.height)
                let card = try XCTUnwrap(item.drawnCard(width: 460), "bubble \(bubble)")
                XCTAssertEqual(card.kind, .gift)
                let region = try XCTUnwrap(card.regions.first(where: { $0.name == ChatCompactGiftCardItem.openRegion }))
                XCTAssertEqual(region.frame.height, item.cardHeight, accuracy: 0.5)
                XCTAssertEqual(region.frame.width, ChatCompactGiftCardItem.giftWidth, accuracy: 0.5)
                XCTAssertGreaterThanOrEqual(card.texts.count, 3, "pill, header and button")
                XCTAssertEqual(item.stickerSize, NSMakeSize(120, 120))
                let loaded = expectation(description: "sticker file")
                DispatchQueue.main.async { loaded.fulfill() }
                wait(for: [loaded], timeout: 2)
                let drawn = try XCTUnwrap(item.drawnCard(width: 460))
                if animated {
                    XCTAssertEqual(drawn.media.count, 1)
                    XCTAssertTrue(drawn.media[0].token.hasPrefix("gift.sticker."))
                    XCTAssertEqual(drawn.media[0].frame.size, item.stickerSize)
                } else {
                    let layers = drawn.groups.flatMap(\.layers)
                    XCTAssertTrue(layers.contains(where: { if case .imageSource = $0 { return true }; return false }))
                }
            }
        }
    }

    func testOtherActionsAreNotGiftCards() throws {
        try withContext { context in
            XCTAssertTrue(ChatCompactGiftCardItem.isGiftAction(starGiftAction()))
            XCTAssertFalse(ChatCompactGiftCardItem.isGiftAction(.historyScreenshot))
            let other = try giftEntry(.historyScreenshot, in: context)
            XCTAssertNil(other.item)
        }
    }

    func testGiftCardAndPillCenterAcrossWideChatPane() throws {
        try withContext { context in
            let width: CGFloat = 1600
            for bubble in [true, false] {
                let item = try XCTUnwrap(try giftEntry(starGiftAction(), bubble: bubble, in: context).item)
                let card = try XCTUnwrap(item.drawnCard(width: width))
                let gift = try XCTUnwrap(card.groups.first { $0.id == ChatLoomDrawnCard.Kind.gift.rawValue })
                let pill = try XCTUnwrap(card.groups.first { $0.id == "pill" })
                XCTAssertEqual(gift.frame.midX, width / 2, accuracy: 0.5)
                XCTAssertEqual(pill.frame.midX, width / 2, accuracy: 0.5)
            }
        }
    }

    func testGiftCardSpacingMatchesRelease() throws {
        try withContext { context in
            for bubble in [true, false] {
                let row = try giftEntry(starGiftAction(), bubble: bubble, in: context)
                let item = try XCTUnwrap(row.item)
                let pill = try XCTUnwrap(item.pill).layoutSize.height
                let frame = item.cardFrame(rowWidth: 460)
                XCTAssertEqual(frame.minY, 6 + pill + (item.isBubbled ? 0 : 6), accuracy: 0.5, "bubble \(bubble)")
                XCTAssertEqual(frame.width, ChatCompactGiftCardItem.giftWidth)
                XCTAssertEqual(item.height, pill + (item.isBubbled ? 0 : 12) + item.data.height + (item.isBubbled ? 9 : 6), accuracy: 0.5, "bubble \(bubble)")
                XCTAssertEqual(ChatCompactGiftCardItem.pillWidth(rowWidth: 800), 450)
                XCTAssertEqual(ChatCompactGiftCardItem.pillWidth(rowWidth: 300), 200)
            }
        }
    }

    func testALimitedStarGiftDrawsItsRibbonOverTheCard() throws {
        try withContext { context in
            for bubble in [true, false] {
                let plain = try XCTUnwrap(try giftEntry(starGiftAction(), bubble: bubble, in: context).item)
                let limited = try XCTUnwrap(try giftEntry(starGiftAction(limited: true), bubble: bubble, in: context).item, "the ribbon no longer makes the gift fall back")
                XCTAssertNil(plain.data.ribbon)
                let ribbon = try XCTUnwrap(limited.data.ribbon)
                XCTAssertFalse(ribbon.text.isEmpty)
                func sources(_ item: ChatCompactGiftCardItem) throws -> Int {
                    try XCTUnwrap(item.drawnCard(width: 460)).groups.flatMap(\.layers).filter { if case let .imageSource(name, _) = $0 { return name.contains("ribbon") }; return false }.count
                }
                XCTAssertEqual(try sources(plain), 0)
                XCTAssertEqual(try sources(limited), 2)
                let frame = ChatLoomDrawnGiftRibbon.frame(cardWidth: ChatCompactGiftCardItem.giftWidth)
                XCTAssertEqual(frame.maxX, ChatCompactGiftCardItem.giftWidth)
                XCTAssertEqual(frame.minY, 0)
                XCTAssertEqual(limited.height, plain.height, "the ribbon takes no space")
            }
        }
    }

    private func uniqueGiftAction(withMessage: String? = nil) -> TelegramMediaActionType {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_800_010), partialReference: nil, resource: LocalFileMediaResource(fileId: 9_800_010),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: 100,
                                     attributes: [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        let attributes: [StarGift.UniqueGift.Attribute] = [
            .model(name: "Pepe", file: file, rarity: .rare, crafted: false),
            .backdrop(name: "Azure", id: 1, innerColor: 0x2d8bd4, outerColor: 0x1b4f80, patternColor: 0x3fa0f0, textColor: 0xffffff, rarity: .uncommon),
            .pattern(name: "Stars", file: file, rarity: .permille(20))
        ]
        let gift = StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: attributes, availability: .init(issued: 10, total: 100),
                                       giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                       themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        return .starGiftUnique(gift: .unique(gift), isUpgrade: false, isTransferred: false, savedToProfile: false, canExportDate: nil, transferStars: nil, isRefunded: false,
                               isPrepaidUpgrade: false, peerId: nil, senderId: nil, savedId: nil, resaleAmount: nil, canTransferDate: nil, canResaleDate: nil,
                               dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: false, text: withMessage, entities: nil, nameHidden: false)
    }

    func testAUniqueGiftDrawsItsBackdropPatternAndAttributesTable() throws {
        applyMacEnglishStrings()
        try withContext { context in
            for bubble in [true, false] {
                let row = try giftEntry(uniqueGiftAction(), bubble: bubble, in: context)
                let item = try XCTUnwrap(row.item, "a unique gift is a card")
                let attributes = try XCTUnwrap(item.data.uniqueAttributes)
                XCTAssertEqual(attributes.attributes.count, 3)
                XCTAssertEqual(item.height, item.cardTop + item.data.height + (item.isBubbled ? 3 : 6), accuracy: 0.5)
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                let layers = card.groups.flatMap(\.layers)
                XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, _) = $0 { return name.contains("gift:") }; return false }), "the backdrop and pattern image")
                var texts = 0
                for layer in layers { if case .text = layer { texts += 1 } }
                XCTAssertGreaterThanOrEqual(texts, 1 + 1 + 6 + 1, "header, attributes title, six cells, button")
                XCTAssertNotNil(item.data.ribbon)
                var color: NSColor?
                item.buttonText.attributedString.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: item.buttonText.attributedString.length), options: []) { value, _, _ in
                    color = value as? NSColor
                }
                XCTAssertEqual(color, NSColor.white, "the label is white on the dark backdrop whatever the chat background")
            }
        }
    }

    func testAGiftWithAMessageDrawsTheSenderAvatarAndTheMessageBubble() throws {
        applyMacEnglishStrings()
        try withContext { context in
            for bubble in [true, false] {
                let plain = try XCTUnwrap(try giftEntry(uniqueGiftAction(), bubble: bubble, in: context).item)
                let item = try XCTUnwrap(try giftEntry(uniqueGiftAction(withMessage: "Happy birthday"), bubble: bubble, in: context).item, "a gift with a message is a card")
                let message = try XCTUnwrap(item.data.giftMessage)
                XCTAssertEqual(item.data.uniqueAttributes?.attributes.count, 0, "the message replaces the table")
                XCTAssertEqual(item.height, item.cardTop + item.data.height + (item.isBubbled ? 3 : 6), accuracy: 0.5)
                XCTAssertGreaterThan(item.data.height, plain.data.height - 3 * 30)
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                let layers = card.groups.flatMap(\.layers)
                let texts = layers.compactMap { layer -> String? in if case let .text(layout, _) = layer { return layout.attributedString.string }; return nil }
                XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, _) = $0 { return name == ChatLoomDrawnGiftBubble.name }; return false }), "the bubble with its tail")
                XCTAssertTrue(texts.contains("Happy birthday"))
                XCTAssertGreaterThanOrEqual(message.size.width, GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing)
                XCTAssertTrue(layers.contains(where: { if case let .imageSource(name, frame) = $0 { return frame.size == CGSize(width: 20, height: 20) && !name.contains("gift:") }; return false }) || message.peer == nil, "the sender avatar")
            }
        }
    }

    func testTheGiftMessageBubbleKeepsItsTailWhenStretched() throws {
        let source = messageBubbleImageModern(incoming: true, fillColor: .white, strokeColor: .clear, neighbors: .none)
        for size in [CGSize(width: 90, height: 32), CGSize(width: 160, height: 56)] {
            let image = try XCTUnwrap(ChatLoomDrawnGiftBubble.stretched(source: source.0, insets: source.1, size: size, scale: 2))
            XCTAssertEqual(image.width, Int(size.width * 2))
            XCTAssertEqual(image.height, Int(size.height * 2))
            let data = try XCTUnwrap(image.dataProvider?.data as Data?)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * image.bytesPerRow + x * 4 + 3] }
            XCTAssertEqual(alpha(1, 1), 0, "the rounded corner is transparent")
            XCTAssertEqual(alpha(image.width / 2, image.height / 2), 255, "the middle is filled")
            XCTAssertEqual(alpha(image.width - 2, image.height / 2), 255, "the right edge is round but filled at mid height")
            XCTAssertLessThan(alpha(2, image.height - 3), 255, "the tail corner at the bottom left is cut")
        }
    }
}
