import AppKit
import ChatHistoryModel
import InlineStickerLayer
import InputDataUI
import InputView
import LoomUI
import Postbox
import TelegramCore
import TelegramTheme
import LoomAppKit; import Colors; import FoundationUtils
import UniqueGiftBackground
import XCTest
@testable import ChatCompactRows
@testable import ChatDrawnRows
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func giftEntry(_ action: TelegramMediaActionType, incoming: Bool = true, bubble: Bool = true, protected: Bool = false, in context: MediaModeTestContext)
        throws -> (item: ChatCompactGiftCardItem?, entry: ChatHistoryEntry, interaction: ChatInteraction, message: Message) {
        let peer = user(PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(2)), name: "Alice")
        let author: Peer = incoming ? peer : user(context.peerId, name: "Me")
        var flags: MessageFlags = incoming ? [.Incoming] : []
        if protected { flags.insert(.CopyProtected) }
        var peers: [PeerId: Peer] = [peer.id: peer]; peers[author.id] = author
        let msg = makeChatTestMessage(stableId: 1, id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 1), timestamp: 1_800_000_000,
                                      flags: flags, author: author, media: [TelegramMediaAction(action: action)], peers: SimpleDictionary(peers))
        let entry = ChatHistoryEntry.MessageEntry(msg, msg.index, true, bubble ? .bubble : .list, .Full(rank: nil, rankType: .none, header: .normal), nil, .init())
        let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, mode: .history)
        let item = ChatCompactGiftCardItem.makeGift(CGSize(width: 460, height: 0), entry: entry, interaction: interaction, presentation: theme)
        _ = item?.makeSize(460, oldWidth: 0)
        return (item, entry, interaction, msg)
    }

    private func starGiftAction(animated: Bool = false, limited: Bool = false, text: String? = nil, entities: [MessageTextEntity]? = nil) -> TelegramMediaActionType {
        var attrs: [TelegramMediaFileAttribute] = [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)]
        if animated { attrs.append(.Video(duration: 2, size: PixelDimensions(width: 512, height: 512), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)) }
        let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_800_001), resource: LocalFileMediaResource(fileId: 9_800_001),
                                         mimeType: animated ? "video/webm" : "image/webp", size: 100, attributes: attrs)
        let gift = StarGift.Gift(id: 9_800_001, title: "Cupcake", file: file, price: 100, convertStars: 50,
                                 availability: limited ? .init(remains: 3, total: 100, resale: 0, minResaleStars: nil) : nil, soldOut: nil, flags: [], upgradeStars: nil,
                                 releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil,
                                 upgradeVariantsCount: nil, background: nil)
        return .starGift(gift: .generic(gift), convertStars: 50, text: text, entities: entities, nameHidden: false, savedToProfile: false, converted: false, upgraded: false,
                         canUpgrade: false, upgradeStars: nil, isRefunded: false, isPrepaidUpgrade: false, upgradeMessageId: nil, peerId: nil, senderId: nil, savedId: nil,
                         prepaidUpgradeHash: nil, giftMessageId: nil, upgradeSeparate: false, isAuctionAcquired: false, toPeerId: nil, number: nil)
    }

    private func uniqueGiftAction(withMessage: String? = nil, entities: [MessageTextEntity]? = nil) -> TelegramMediaActionType {
        let file = makeChatTestMediaFile(fileId: MediaId(namespace: Namespaces.Media.CloudFile, id: 9_800_010), resource: LocalFileMediaResource(fileId: 9_800_010),
                                         mimeType: "application/x-tgsticker", size: 100, attributes: [.Sticker(displayText: "\u{1F381}", packReference: nil, maskData: nil)])
        let gift = StarGift.UniqueGift(id: 2, giftId: 1, title: "Plush Pepe", number: 1234, slug: "pepe-1234", owner: nil, attributes: [
            .model(name: "Pepe", file: file, rarity: .rare, crafted: false),
            .backdrop(name: "Azure", id: 1, innerColor: 0x2d8bd4, outerColor: 0x1b4f80, patternColor: 0x3fa0f0, textColor: 0xffffff, rarity: .uncommon),
            .pattern(name: "Stars", file: file, rarity: .permille(20))
        ], availability: .init(issued: 10, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil,
           valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        return .starGiftUnique(gift: .unique(gift), isUpgrade: false, isTransferred: false, savedToProfile: false, canExportDate: nil, transferStars: nil, isRefunded: false,
                               isPrepaidUpgrade: false, peerId: nil, senderId: nil, savedId: nil, resaleAmount: nil, canTransferDate: nil, canResaleDate: nil,
                               dropOriginalDetailsStars: nil, assigned: false, fromOffer: false, canCraftAt: nil, isCrafted: false, text: withMessage, entities: entities, nameHidden: false)
    }

    private func admittedTexts(_ item: ChatCompactGiftCardItem) throws -> [LoomHostTextLayout] {
        let card = try XCTUnwrap(item.drawnCard(width: 460))
        let scope = ChatLoomDrawnRows(textOffset: 0, options: .init(measures: true, families: .all))
        scope.rowItem = { $0 == 1 ? item : nil }
        let token = NSObject()
        scope.begin(token, key: 1, revision: 1, palette: LoomTheme.light.identity, candidate: .card(card))
        defer { scope.end(token) }
        return try XCTUnwrap(scope.registration(for: 1), scope.report).registrations.compactMap { scope.registry.layout($0.id) }
    }

    private func giftRichText(_ item: ChatCompactGiftCardItem) throws -> (layout: TelegramTextLayout, frame: CGRect, area: CGRect) {
        let card = try XCTUnwrap(item.drawnCard(width: 460))
        let label = try XCTUnwrap(item.data.giftMessage?.text ?? item.data.info)
        return (label, try XCTUnwrap(card.interactiveTexts.first { $0.layout === label }).frame, try XCTUnwrap(card.groups.first { $0.id == ChatLoomDrawnCard.Kind.gift.rawValue }).frame)
    }

    private final class MountedGift {
        let window: NSWindow
        let list: ChatLoomHistoryList
        let root: LoomView
        let row: CGRect

        init(_ item: ChatCompactServiceCardItem, context: MediaModeTestContext) throws {
            let frame = CGRect(x: 0, y: 0, width: 460, height: ceil(item.height) + 24)
            window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            let content = try XCTUnwrap(window.contentView)
            content.wantsLayer = true
            var options = ChatLoomDrawnRows.Options()
            options.families = .all
            list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame, bubbleShape: .direct, drawnOptions: options))
            content.addSubview(list.view)
            list.set(newestFirst: [item], animated: false, drawnWidth: .init(points: frame.width, epoch: 1, isSettled: true))
            content.layoutSubtreeIfNeeded()
            root = try XCTUnwrap(list.loomView)
            row = try XCTUnwrap(list.drawnRowRect(key: list.key(for: item)))
            for _ in 0 ..< 10 { RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.03)); CATransaction.flush() }
        }

        func click(_ local: CGPoint) throws {
            let loc = root.convert(CGPoint(x: row.minX + local.x, y: row.minY + local.y), to: nil)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let ev = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: loc, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0))
                if list.handleNative(ev) { continue }
                if type == .leftMouseDown { root.mouseDown(with: ev) } else { root.mouseUp(with: ev) }
            }
        }

        func close() { window.close() }
    }

    func testStarUniqueAndLimitedGiftCardsDrawCorrectLayersAndCenter() throws {
        applyMacEnglishStrings()
        try withContext { context in
            XCTAssertTrue(ChatCompactGiftCardItem.isGiftAction(starGiftAction()))
            XCTAssertFalse(ChatCompactGiftCardItem.isGiftAction(.historyScreenshot))
            XCTAssertNil(try giftEntry(.historyScreenshot, in: context).item)
            XCTAssertEqual(ChatCompactGiftCardItem.pillWidth(rowWidth: 800), 450)
            XCTAssertEqual(ChatCompactGiftCardItem.pillWidth(rowWidth: 300), 200)

            for (bubble, animated) in [(true, false), (false, false), (true, true)] {
                let item = try XCTUnwrap(try giftEntry(starGiftAction(animated: animated), bubble: bubble, in: context).item)
                let card = try XCTUnwrap(item.drawnCard(width: 460))
                XCTAssertEqual(card.kind, .gift)
                XCTAssertEqual(try XCTUnwrap(card.regions.first { $0.name == ChatCompactGiftCardItem.openRegion }).frame.size, CGSize(width: ChatCompactGiftCardItem.giftWidth, height: item.cardHeight))
                let loaded = expectation(description: "sticker")
                DispatchQueue.main.async { loaded.fulfill() }
                wait(for: [loaded], timeout: 2)
                let drawn = try XCTUnwrap(item.drawnCard(width: 460))
                if animated {
                    XCTAssertEqual(drawn.media.first?.frame.size, item.stickerSize)
                    XCTAssertTrue(drawn.media.first?.token.hasPrefix("gift.sticker.") == true)
                } else {
                    XCTAssertTrue(drawn.groups.flatMap(\.layers).contains { if case .imageSource = $0 { return true }; return false })
                }
                let wide = try XCTUnwrap(item.drawnCard(width: 1600))
                XCTAssertEqual(try XCTUnwrap(wide.groups.first { $0.id == ChatLoomDrawnCard.Kind.gift.rawValue }).frame.midX, 800, accuracy: 0.5)
                XCTAssertEqual(try XCTUnwrap(wide.groups.first { $0.id == "pill" }).frame.midX, 800, accuracy: 0.5)
            }

            let plain = try XCTUnwrap(try giftEntry(starGiftAction(), in: context).item)
            let limited = try XCTUnwrap(try giftEntry(starGiftAction(limited: true), in: context).item)
            let ribbon = try XCTUnwrap(limited.data.ribbon)
            let limLayers = try XCTUnwrap(limited.drawnCard(width: 460)?.groups.first { $0.id == "gift" }).layers
            guard case let .giftRibbon(text, colors, glass) = limLayers.first(where: { if case .giftRibbon = $0 { return true }; return false }) else { return XCTFail("missing ribbon") }
            XCTAssertEqual(text, ribbon.text)
            XCTAssertEqual(colors, ribbon.colors)
            XCTAssertEqual(glass, System.liquidGlass)
            XCTAssertEqual(limited.height, plain.height)

            let unique = try XCTUnwrap(try giftEntry(uniqueGiftAction(), in: context).item)
            XCTAssertEqual(unique.data.uniqueAttributes?.attributes.count, 3)
            let uLayers = try XCTUnwrap(unique.drawnCard(width: 460)).groups.flatMap(\.layers)
            XCTAssertTrue(uLayers.contains { if case let .imageSource(n, _) = $0 { return n.contains("gift:") }; return false })
            XCTAssertEqual(try XCTUnwrap(unique.buttonText).attributedString.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, NSColor.white)

            let withMsg = try XCTUnwrap(try giftEntry(uniqueGiftAction(withMessage: "Happy birthday"), in: context).item)
            XCTAssertEqual(withMsg.data.uniqueAttributes?.attributes.count, 0)
            let mLayers = try XCTUnwrap(withMsg.drawnCard(width: 460)).groups.flatMap(\.layers)
            XCTAssertTrue(mLayers.contains { if case let .imageSource(n, _) = $0 { return n == ChatLoomDrawnGiftBubble.name }; return false })
            XCTAssertTrue(mLayers.contains { if case let .text(l, _) = $0 { return l.attributedString.string == "Happy birthday" }; return false })
            XCTAssertGreaterThanOrEqual(try XCTUnwrap(withMsg.data.giftMessage).size.width, GiftMessageLayout.avatarSize + GiftMessageLayout.avatarSpacing)
        }
    }

    func testCopyProtectedGiftAndSuggestedPostFallbackMountRoutes() throws {
        applyMacEnglishStrings()
        installChatCompactRowsHooksIfNeeded()
        try cardContext { context, peer, interaction in
            func mountFallback(_ item: ChatCompactServiceCardItem) throws -> (ChatLoomHistoryList, LoomView, () -> Void) {
                let frame = CGRect(x: 0, y: 0, width: 460, height: ceil(item.height) + 24)
                let list = try XCTUnwrap(ChatLoomHistoryList(context: context, environment: LoomUIEnvironment { LoomUIContext(theme: .light, localize: { $0 }) }, frame: frame))
                let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                window.contentView?.addSubview(list.view)
                list.set(newestFirst: [item], animated: false)
                let root = try XCTUnwrap(list.loomView)
                root.updateNow()
                let mounted = try XCTUnwrap(root.nativeView(for: try XCTUnwrap(root.element(id: "m\(list.key(for: item))"))) as? LoomView)
                mounted.updateNow()
                return (list, mounted, { window.close() })
            }

            let giftRow = try giftEntry(starGiftAction(), protected: true, in: context)
            let gift = try XCTUnwrap(giftRow.item)
            let giftMsg = try XCTUnwrap(gift.message)
            XCTAssertTrue(gift.supportsLoomFallback && giftMsg.isCopyProtected(cachedData: nil))
            let (gList, gMounted, gClose) = try mountFallback(gift)
            defer { gClose() }
            let gCard = try XCTUnwrap(gMounted.element(id: "service-card-fallback"))
            XCTAssertEqual(gMounted.rect(of: gCard).size, CGSize(width: 460, height: ChatLoomHistoryList.height(gift)))
            XCTAssertNil(gList.rowView(for: gift))
            XCTAssertNil(gMounted.element(id: "service-ink"))

            let richPage = InstantPage(blocks: [.paragraph(.plain("Sample"))], media: [:], isComplete: true, rtl: false, url: "", views: nil)
            let richCard = ChatCompactServiceCardItem(CGSize(width: 460, height: 0), entry: giftRow.entry, interaction: giftRow.interaction, presentation: theme,
                                                      message: giftRow.message.withUpdatedAttributes([RichTextMessageAttribute(instantPage: richPage, fullInstantPage: nil)]), header: nil, channelCommentButton: nil)
            XCTAssertFalse(richCard.supportsLoomFallback)

            let action = TelegramMediaAction(action: .customText(text: "post_suggest:0:0:XTR", entities: [], additionalAttributes: nil))
            let message = cardMessage(id: 21, chat: peer, media: [action])
            let size = CGSize(width: 460, height: 0)
            let original = try XCTUnwrap(ChatCompactServiceCardItem.make(size, entry: cardEntry(message), interaction: interaction, presentation: theme))
            let url = "https://example.com/suggested-post"
            func page(_ instant: InstantPage? = nil) -> TelegramMediaWebpage {
                TelegramMediaWebpage(webpageId: MediaId(namespace: Namespaces.Media.CloudWebpage, id: 1), content: .Loaded(.init(url: url, displayUrl: url, hash: 1, type: nil, websiteName: "Example", title: "Ordinary", text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: instant)))
            }
            func makeFallback(_ media: [Media]) -> ChatCompactServiceCardItem {
                let mixed = message.withUpdatedMedia([action as Media] + media)
                return ChatCompactServiceCardItem(size, entry: cardEntry(mixed), interaction: interaction, presentation: theme, message: mixed, header: original.header, channelCommentButton: nil)
            }
            let ordinary = page()
            let item = makeFallback([ordinary])
            XCTAssertNil(ChatCompactServiceCardItem.make(size, entry: item.entry, interaction: interaction, presentation: theme))
            XCTAssertTrue(item.supportsLoomFallback && makeFallback([TelegramMediaWebpage(webpageId: ordinary.webpageId, content: .Pending(0, url))]).supportsLoomFallback)
            let reserved = makeFallback([ordinary, page(InstantPage(blocks: [.paragraph(.plain("IV"))], media: [:], isComplete: true, rtl: false, url: url, views: nil))])
            XCTAssertFalse(reserved.supportsLoomFallback)
            XCTAssertNil(ChatLoomHistoryServiceMount.row(reserved))
            _ = item.makeSize(460, oldWidth: 0)
            XCTAssertEqual(item.height, original.height)
            XCTAssertEqual(try XCTUnwrap(item.drawnCard(width: 460)).kind, .suggestPostHeader)
            let (sList, sMounted, sClose) = try mountFallback(item)
            defer { sClose() }
            let sBlank = try XCTUnwrap(sMounted.element(id: "service-card-fallback"))
            XCTAssertEqual(sMounted.rect(of: sBlank).size, CGSize(width: 460, height: ChatLoomHistoryList.height(item)))
            XCTAssertEqual(sBlank.style.accessibilityRole, "staticText")
            XCTAssertEqual(sBlank.style.accessibilityLabel, try XCTUnwrap(item.accessibilitySpokenLabel))
            XCTAssertNil(sBlank.style.onTap)
            XCTAssertNotNil(sMounted.element(id: "service-row")?.style.onMenu)
            XCTAssertNil(sList.rowView(for: item))
        }
    }

    func testGiftRichTextsInteractionsPillHitTestingAndBubbleTail() throws {
        applyMacEnglishStrings()
        try withContext { context in
            func rng(_ part: String, in text: String) -> Range<Int> { let r = (text as NSString).range(of: part); return r.location ..< NSMaxRange(r) }
            let quote = "Happy birthday!\nThe best gifts are the ones we share with the people we love\nSee you soon"
            let code = "Run this:\nlet gift = 42\nprint(gift)\nand enjoy"
            let mix = "\u{1F600} bold secret link \u{1F389} and more"
            let hebrew = "\u{1F600} \u{5DE}\u{5D6}\u{5DC} \u{5D8}\u{5D5}\u{5D1}"
            let richSamples: [(String, String, [MessageTextEntity], String, Int)] = [
                ("quote", quote, [.init(range: rng("The best gifts are the ones we share with the people we love", in: quote), type: .BlockQuote(isCollapsed: false))], quote, 1),
                ("code", code, [.init(range: rng("let gift = 42\nprint(gift)", in: code), type: .Pre(language: "swift"))], code, 1),
                ("mix", mix, [.init(range: rng("\u{1F600}", in: mix), type: .CustomEmoji(stickerPack: nil, fileId: 77)), .init(range: rng("bold", in: mix), type: .Bold),
                              .init(range: rng("secret", in: mix), type: .Spoiler), .init(range: rng("link", in: mix), type: .TextUrl(url: "https://telegram.org")),
                              .init(range: rng("\u{1F389}", in: mix), type: .CustomEmoji(stickerPack: nil, fileId: 78))],
                 mix.replacingOccurrences(of: "\u{1F600}", with: "\u{1F921}").replacingOccurrences(of: "\u{1F389}", with: "\u{1F921}"), 0),
                ("rtl", hebrew, [.init(range: rng("\u{1F600}", in: hebrew), type: .CustomEmoji(stickerPack: nil, fileId: 77))], hebrew.replacingOccurrences(of: "\u{1F600}", with: "\u{1F921}"), 0),
                ("spoiler", "A secret gift", [.init(range: 2 ..< 8, type: .Spoiler)], "A secret gift", 0)
            ]
            for (name, text, entities, expectedDrawn, blocks) in richSamples {
                for (place, action) in [("message", uniqueGiftAction(withMessage: text, entities: entities)), ("info", starGiftAction(text: text, entities: entities))] {
                    let label = "\(name) \(place)"
                    let item = try XCTUnwrap(try giftEntry(action, in: context).item, label)
                    let drawn = try XCTUnwrap(try admittedTexts(item).first { ($0.string as String) == expectedDrawn }, label)
                    let (layout, frame, area) = try giftRichText(item)
                    XCTAssertEqual(layout.quotes.count, blocks, label)
                    XCTAssertEqual(drawn.decoration != nil, blocks > 0, label)
                    XCTAssertTrue(area.contains(frame), label)
                    for block in layout.quotes { XCTAssertTrue(area.contains(block.frame.offsetBy(dx: frame.minX, dy: frame.minY)), label) }
                    XCTAssertLessThanOrEqual(frame.maxY, try XCTUnwrap(item.drawnCard(width: 460)?.interactiveTexts.first { $0.layout === item.buttonText }).frame.minY, label)
                    if name == "spoiler" && place == "message" {
                        XCTAssertEqual(drawn.spoilers.map(\.range), [NSRange(location: 2, length: 6)])
                        XCTAssertEqual(drawn.spoilerColor, NSColor.white.withAlphaComponent(1).cgColor)
                    }
                    if name == "rtl" && place == "message" { XCTAssertEqual(drawn.emojis.map(\.range), [NSRange(location: 0, length: 2)]) }
                }
            }

            let codeItem = try XCTUnwrap(try giftEntry(uniqueGiftAction(withMessage: code, entities: [.init(range: rng("let gift = 42\nprint(gift)", in: code), type: .Pre(language: "swift"))]), in: context).item)
            let codeRegion = try XCTUnwrap(codeItem.drawnCard(width: 460)?.regions.last)
            let (codeLayout, codeFrame, _) = try giftRichText(codeItem)
            let blockRect = try XCTUnwrap(codeLayout.quotes.first).frame.offsetBy(dx: codeFrame.minX, dy: codeFrame.minY)
            XCTAssertEqual(codeRegion.frame, CGRect(x: blockRect.minX, y: blockRect.minY, width: blockRect.width, height: 22))
            var copied: String?
            codeLayout.interactions.copyToClipboard = { copied = $0 }
            context.playbackWindow = Window(contentRect: CGRect(x: 0, y: 0, width: 100, height: 100), styleMask: [.borderless], backing: .buffered, defer: true)
            defer { context.playbackWindow = nil }
            XCTAssertTrue(codeItem.perform(codeRegion.name))
            XCTAssertEqual(copied, "let gift = 42\nprint(gift)")

            let spoilerRow = try giftEntry(uniqueGiftAction(withMessage: "A secret gift", entities: [.init(range: 2 ..< 8, type: .Spoiler)]), in: context)
            let spoilerItem = try XCTUnwrap(spoilerRow.item)
            let (sLayout, sFrame, _) = try giftRichText(spoilerItem)
            let cover = try XCTUnwrap(sLayout.shape.coverRects(for: NSRange(location: 2, length: 6)).first).rect
            var opened = 0
            let prevNav = ChatNavigationHooks.shared
            var hooks = prevNav
            hooks.showCollectibleGift = { _, _, _, _, _, _ in opened += 1 }
            ChatNavigationHooks.install(hooks)
            defer { ChatNavigationHooks.install(prevNav) }
            let mSpoiler = try MountedGift(spoilerItem, context: context)
            defer { mSpoiler.close() }
            XCTAssertEqual(mSpoiler.list.isDrawn(spoilerItem), true)
            XCTAssertEqual(mSpoiler.row.height, spoilerItem.height, accuracy: 0.5)
            try mSpoiler.click(CGPoint(x: sFrame.minX + cover.midX, y: sFrame.minY + cover.midY))
            XCTAssertTrue(spoilerRow.interaction.presentation.interfaceState.revealedSpoilers.contains(spoilerRow.message.id))
            XCTAssertEqual(opened, 0)
            let rebuilt = try XCTUnwrap(ChatCompactGiftCardItem.makeGift(CGSize(width: 460, height: 0), entry: spoilerRow.entry, interaction: spoilerRow.interaction, presentation: theme))
            _ = rebuilt.makeSize(460, oldWidth: 0)
            XCTAssertTrue(try XCTUnwrap(try admittedTexts(rebuilt).first { ($0.string as String) == "A secret gift" }).spoilers.isEmpty)
            let mRevealed = try MountedGift(rebuilt, context: context)
            defer { mRevealed.close() }
            try mRevealed.click(CGPoint(x: sFrame.minX + cover.midX, y: sFrame.minY + cover.midY))
            XCTAssertEqual(opened, 1)

            let linkItem = try XCTUnwrap(try giftEntry(uniqueGiftAction(withMessage: "Look at telegram.org now", entities: [.init(range: 8 ..< 20, type: .Url)]), in: context).item)
            let (lLayout, lFrame, _) = try giftRichText(linkItem)
            let linkRect = try XCTUnwrap(lLayout.shape.coverRects(for: NSRange(location: 8, length: 12)).first).rect
            let mLink = try MountedGift(linkItem, context: context)
            defer { mLink.close() }
            func press(_ pt: CGPoint) throws -> (Int, NSCursor?) {
                var count = 0
                let prev = ChatDrawnRowsHooks.shared.performCardRegion
                ChatDrawnRowsHooks.shared.performCardRegion = { region, _ in if region == ChatCompactGiftCardItem.openRegion { count += 1 }; return true }
                defer { ChatDrawnRowsHooks.shared.performCardRegion = prev }
                try mLink.click(pt)
                return (count, mLink.root.pointerCursor?(CGPoint(x: mLink.row.minX + pt.x, y: mLink.row.minY + pt.y)))
            }
            let onLink = try press(CGPoint(x: lFrame.minX + linkRect.midX, y: lFrame.minY + linkRect.midY))
            XCTAssertEqual(onLink.0, 0)
            XCTAssertTrue(onLink.1 === NSCursor.pointingHand)
            let onText = try press(CGPoint(x: lFrame.minX + 6, y: lFrame.minY + linkRect.midY))
            XCTAssertEqual(onText.0, 1)
            XCTAssertFalse(onText.1 === NSCursor.pointingHand)

            let pillItem = try XCTUnwrap(try giftEntry(starGiftAction(), in: context).item)
            let pillCard = try XCTUnwrap(pillItem.drawnCard(width: 460))
            let pillLabel = try XCTUnwrap(pillItem.pill).label
            let pillText = try XCTUnwrap(pillCard.interactiveTexts.first { $0.layout === pillLabel })
            let area = pillText.hitFrame
            XCTAssertEqual(area, try XCTUnwrap(pillCard.groups.first { $0.id == "pill" }).frame)
            for rtl in [false, true] {
                let hover = pillText.hover(selecting: false, rightToLeft: rtl) { _ in 0 }
                let target = ChatLoomDrawnRowTarget(key: 1, item: pillItem, actions: pillItem.historyRowActions, row: CGRect(x: 0, y: 0, width: 460, height: pillItem.height), dx: 0, bubble: area, time: nil, texts: [hover], body: nil, selectables: [], regions: [])
                for pt in [CGPoint(x: area.minX, y: area.midY), CGPoint(x: area.maxX - 0.5, y: area.midY)] {
                    XCTAssertTrue(target.text(at: pt)?.layout === pillLabel && !target.allowsDoubleAction(at: pt, host: nil))
                }
                XCTAssertNil(target.text(at: CGPoint(x: area.minX - 0.5, y: area.midY)))
                let mid = stride(from: area.minX, to: area.maxX, by: 1).filter { ChatLoomDrawnRowInteraction.link(at: CGPoint(x: $0, y: area.midY), over: [hover]) != nil }
                XCTAssertFalse(mid.isEmpty)
                XCTAssertTrue(stride(from: area.minX, to: area.maxX, by: 1).filter { ChatLoomDrawnRowInteraction.link(at: CGPoint(x: $0, y: area.maxY + 0.5), over: [hover]) != nil }.isEmpty)
            }

            let src = messageBubbleImageModern(incoming: true, fillColor: .white, neighbors: .none)
            let img = try XCTUnwrap(ChatLoomDrawnGiftBubble.stretched(source: src.0, insets: src.1, size: CGSize(width: 160, height: 56), scale: 2))
            let data = try XCTUnwrap(img.dataProvider?.data as Data?)
            func alpha(_ x: Int, _ y: Int) -> UInt8 { data[y * img.bytesPerRow + x * 4 + 3] }
            XCTAssertEqual(alpha(1, 1), 0)
            XCTAssertEqual(alpha(img.width / 2, img.height / 2), 255)
            XCTAssertLessThan(alpha(2, img.height - 3), 255)
        }
    }
}
