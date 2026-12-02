import Cocoa
import ChatHistoryModel
import HostedRows
import LocalAnimations
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import UniqueGiftBackground

class ChatCompactPillCardItem: ChatCompactServiceCardItem {
    let pill: TextViewLayout?
    private var pillWidth: CGFloat

    static func pillWidth(rowWidth: CGFloat) -> CGFloat {
        max(1, min(450, rowWidth - 100))
    }

    init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
         pillText: NSAttributedString?, channelCommentButton: Bool?) {
        let width = Self.pillWidth(rowWidth: size.width)
        self.pillWidth = width
        if let pillText {
            let layout = TextViewLayout(pillText, alignment: .center, alwaysStaticItems: true)
            layout.interactions = LinkHooks.shared.globalLinkExecutor()
            layout.measure(width: width)
            layout.generateAutoBlock(backgroundColor: presentation.chatServiceItemColor)
            self.pill = layout
        } else {
            self.pill = nil
        }
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, header: nil, channelCommentButton: channelCommentButton)
    }

    var pillHeight: CGFloat { pill?.layoutSize.height ?? 0 }

    override var cardTop: CGFloat { 6 + pillHeight + (isBubbled ? 0 : 6) }
    override var height: CGFloat { cardTop + cardHeight + (isBubbled ? 3 : 6) }

    override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let next = Self.pillWidth(rowWidth: width)
        if next != pillWidth, let pill {
            pillWidth = next
            pill.measure(width: next)
            pill.generateAutoBlock(backgroundColor: presentation.chatServiceItemColor)
        }
        return result
    }

    func openCard(_ card: inout ChatLoomDrawnCard, kind: ChatLoomDrawnCard.Kind, width: CGFloat, radius: CGFloat, background: Bool = true) -> CGRect? {
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnCard.valid(frame) else { return nil }
        if let pill {
            guard let pillSize = ChatLoomDrawnCard.measured(pill) else { return nil }
            let center = ChatLoomDrawnService.centeringWidth(rowWidth: width, list: renderType == .list)
            let origin = CGPoint(x: ChatLoomDrawnCard.centeredX(pillSize.width, in: center) + verticalOffset, y: 6)
            guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: pillSize)) else { return nil }
            card.open("pill", frame: CGRect(origin: origin, size: pillSize))
            let block = pill.autoBlockImage
            if let image = block.image {
                let size = image.backingSize
                card.add(.picture(image, CGRect(x: block.origin.x, y: block.origin.y, width: size.width, height: size.height), flipped: true))
            }
            card.add(.text(pill, .zero))
        }
        card.open(kind.rawValue, frame: frame, radius: radius, clips: true, appears: false)
        if background {
            ChatLoomDrawnCard.cardBackground(blur: shouldBlurService, presentation: presentation, size: frame.size, radius: radius, into: &card)
        }
        return frame
    }
}

protocol ChatLoomGiftStickerSource: AnyObject {
    var stickerFile: TelegramMediaFile? { get }
}

final class ChatCompactGiftCardItem: ChatCompactPillCardItem, ChatLoomGiftStickerSource {
    static let giftWidth: CGFloat = 220
    static let buttonHeight: CGFloat = 34
    static let openRegion = "open"
    static let authorRegion = "author"

    let data: ChatServicePayloads.GiftData
    let buttonText: TextViewLayout
    private(set) var stickerFile: TelegramMediaFile?
    private let stickerDisposable = MetaDisposable()

    static func isGiftAction(_ action: TelegramMediaActionType) -> Bool {
        switch action {
        case .giftPremium, .giftStars, .giftTon, .starGift, .starGiftUnique:
            return true
        default:
            return false
        }
    }

    static func makeGift(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                         channelCommentButton: Bool? = nil) -> ChatCompactGiftCardItem? {
        guard case let .MessageEntry(message, _, _, renderType, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, isGiftAction(media.action),
              renderType == .bubble || renderType == .list,
              message.forwardInfo == nil, message.adAttribute == nil, message.htmlBubbleState == nil,
              !message.flags.contains(.Unsent), !message.flags.contains(.Failed),
              message.activeEphemeralReplacementMessage == nil, message.scheduleRepeatPeriod == nil,
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = NSMutableAttributedString()
        guard let content = ChatServiceContent.make(message: message, media: media, interaction: interaction, context: interaction.interactionContext,
                                                    entry: entry, theme: presentation, text: text),
              let data = content.giftData, supports(data) else { return nil }
        ChatServiceContent.applyBoldMarkup(to: text)
        return ChatCompactGiftCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, data: data,
                                       pillText: text.length > 0 ? NSAttributedString(attributedString: text) : nil, channelCommentButton: channelCommentButton)
    }

    static func supports(_ data: ChatServicePayloads.GiftData) -> Bool {
        if case .boughtOnchainGift = data.source { return false }
        return data.source.uniqueGift == nil || data.uniqueAttributes != nil
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 data: ChatServicePayloads.GiftData, pillText: NSAttributedString?, channelCommentButton: Bool?) {
        self.data = data
        let title: String
        if data.isPrepaidUpgrade, data.to == interaction.interactionContext.peerId {
            title = L.chat.starsGiftButtonUnpack
        } else {
            title = L.chat.serviceGiftView
        }
        let button = TextViewLayout(.initialize(string: title, color: data.source.uniqueGift != nil ? .white : presentation.chatServiceItemTextColor, font: .medium(.text)), maximumNumberOfLines: 1, alignment: .center)
        button.measure(width: .greatestFiniteMagnitude)
        self.buttonText = button
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
        loadSticker()
    }

    deinit {
        stickerDisposable.dispose()
    }

    override var cardWidth: CGFloat { Self.giftWidth }
    override var cardHeight: CGFloat { data.height }
    override var accessibilityLabel: String? {
        [pill?.attributedString.string, data.text.attributedString.string, data.info?.attributedString.string].compactMap { $0 }.joined(separator: ", ")
    }

    var stickerSize: NSSize { data.stickerSize }

    private func loadSticker() {
        let context = self.context
        let signal: Signal<TelegramMediaFile, NoError>
        switch data.source {
        case let .premium(months):
            let alt = data.alt
            signal = context.engine.stickers.loadedStickerPack(reference: .premiumGifts, forceActualized: false)
            |> map { pack -> TelegramMediaFile? in
                guard case let .result(_, items, _) = pack else { return nil }
                let files = items.map { $0.file._parse() }
                return files.first(where: { $0.stickerText?.fixed == alt }) ?? files.first
            }
            |> mapToSignal { file in file.map { .single($0) } ?? .complete() }
            |> take(1)
            _ = months
        case let .stars(amount, _, _, _):
            signal = .single(LocalAnimatedSticker.bestForStarsGift(abs(amount)).file)
        case let .ton(amount, _, _, _):
            signal = .single(LocalAnimatedSticker.bestForTonGift(abs(amount)).file)
        case let .starGift(_, _, _, _, details):
            if let generic = details.gift.generic {
                signal = .single(generic.file)
            } else if let file = details.gift.unique?.file {
                signal = .single(file)
            } else {
                signal = .complete()
            }
        case let .boughtOnchainGift(gift):
            signal = gift.file.map { .single($0) } ?? .complete()
        }
        stickerDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, self.stickerFile?.fileId != file.fileId else { return }
            self.stickerFile = file
            ChatLoomDrawnRichTextRefresh.invalidate(self)
        }))
    }

    func perform(_ region: String) -> Bool {
        switch region {
        case Self.openRegion: return open()
        case Self.authorRegion:
            guard let author = data.author else { return false }
            chatInteraction.openInfo(author.id, false, nil, nil)
            return true
        default: return false
        }
    }

    func open() -> Bool {
        guard let message else { return false }
        let context = self.context
        let hooks = ChatNavigationHooks.shared
        switch data.source {
        case let .premium(months):
            hooks.showPremiumGift(context, data.from, data.to, months, nil, false, nil)
        case let .stars(amount, date, _, from):
            hooks.showGiftTransaction(context, from, Self.transaction(amount: amount, currency: .stars, date: date, peer: .unsupported, starGift: nil), .gift, nil, nil)
        case let .ton(amount, date, _, from):
            hooks.showGiftTransaction(context, from, Self.transaction(amount: amount, currency: .ton, date: date, peer: .unsupported, starGift: nil), .tonGift, nil, nil)
        case let .starGift(amount, date, from, to, details):
            let transaction = Self.transaction(amount: amount, currency: .stars, date: date, peer: to.flatMap { .peer($0) } ?? .unsupported, starGift: details.gift)
            if let unique = details.gift.unique {
                hooks.showCollectibleGift(context, unique, transaction, .starGift(details), false, nil)
            } else {
                hooks.showGiftTransaction(context, from, transaction, .starGift(details), details.reference ?? .message(messageId: message.id), nil)
            }
        case let .boughtOnchainGift(gift):
            hooks.showCollectibleGift(context, gift, nil, nil, false, nil)
        }
        return true
    }

    static func transaction(amount: Int64, currency: CurrencyAmount.Currency, date: Int32, peer: StarsContext.State.Transaction.Peer, starGift: StarGift?) -> StarsContext.State.Transaction {
        StarsContext.State.Transaction(flags: [], id: "", count: .init(amount: .init(value: amount, nanos: 0), currency: currency), date: date, peer: peer, title: "", description: nil,
                                       photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil,
                                       starGift: starGift, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil,
                                       premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
    }

    private func addMessage(_ message: ChatServicePayloads.GiftData.GiftMessage, top: CGFloat, width: CGFloat, to card: inout ChatLoomDrawnCard) -> Bool {
        typealias Metrics = ChatServicePayloads.GiftData.GiftMessage
        ChatLoomDrawnGiftBubble.register()
        let size = message.size
        let origin = CGPoint(x: floor((width - size.width) / 2), y: top)
        guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: size)) else { return false }
        let avatar = CGRect(x: origin.x, y: origin.y + size.height - Metrics.avatarSize, width: Metrics.avatarSize, height: Metrics.avatarSize)
        if let peer = message.peer?._asPeer() {
            card.add(.imageSource(ChatLoomDrawnRichImages.avatar(peer, token: "giftMessage_\(peer.id.toInt64())", font: .avatar(6)), avatar))
        }
        let bubbleX = origin.x + Metrics.avatarSize + Metrics.avatarSpacing
        let bubble = CGRect(x: bubbleX, y: origin.y, width: size.width - Metrics.avatarSize - Metrics.avatarSpacing, height: size.height)
        card.add(.imageSource(ChatLoomDrawnGiftBubble.name, bubble))
        guard let textSize = ChatLoomDrawnCard.measured(message.text) else { return false }
        let bodyX = bubble.minX + Metrics.tailWidth
        let textOrigin = CGPoint(x: floor(bodyX + (bubble.maxX - bodyX - textSize.width) / 2), y: floor(bubble.minY + (bubble.height - textSize.height) / 2))
        guard ChatLoomDrawnCard.valid(CGRect(origin: textOrigin, size: textSize)) else { return false }
        card.add(.text(message.text, textOrigin))
        return true
    }

    private func addAttributes(_ attributes: ChatServicePayloads.GiftData.UniqueAttributes, top: CGFloat, width: CGFloat, to card: inout ChatLoomDrawnCard) -> Bool {
        guard let headerSize = ChatLoomDrawnCard.measured(attributes.header) else { return false }
        let header = CGPoint(x: floor((width - headerSize.width) / 2), y: top + 5)
        guard ChatLoomDrawnCard.valid(CGRect(origin: header, size: headerSize)) else { return false }
        card.add(.text(attributes.header, header))
        var names: [CGSize] = []
        var values: [CGSize] = []
        for attribute in attributes.attributes {
            guard let name = ChatLoomDrawnCard.measured(attribute.name), let value = ChatLoomDrawnCard.measured(attribute.value) else { return false }
            names.append(name)
            values.append(value)
        }
        let maxLeft = names.map(\.width).max() ?? 0
        let maxRight = values.map(\.width).max() ?? 0
        let originX = floor((width - (maxLeft + 6 + maxRight)) / 2)
        var y = header.y + headerSize.height + 5
        for (index, attribute) in attributes.attributes.enumerated() {
            let nameOrigin = CGPoint(x: originX + maxLeft - names[index].width, y: y)
            let valueOrigin = CGPoint(x: originX + maxLeft + 6, y: y)
            guard ChatLoomDrawnCard.valid(CGRect(origin: nameOrigin, size: names[index])), ChatLoomDrawnCard.valid(CGRect(origin: valueOrigin, size: values[index])) else { return false }
            card.add(.text(attribute.name, nameOrigin))
            card.add(.text(attribute.value, valueOrigin))
            y += max(names[index].height, values[index].height) + 6
        }
        return true
    }

    override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0 else { return nil }
        var card = ChatLoomDrawnCard(kind: .gift, families: .serviceCards)
        guard let frame = openCard(&card, kind: .gift, width: width, radius: 24) else { return nil }
        let sticker = CGRect(x: floor((frame.width - stickerSize.width) / 2), y: 10, width: stickerSize.width, height: stickerSize.height)
        let unique = data.source.uniqueGift != nil && data.uniqueAttributes != nil
        if unique, let gift = data.source.uniqueGift {
            let backdrop = CGRect(origin: .zero, size: frame.size).insetBy(dx: 4, dy: 4)
            let style = UniqueGiftBackgroundStyle.message(patternCenterY: sticker.midY - backdrop.minY + 32, cornerRadius: 20)
            if let name = ChatLoomDrawnWebpageMedia.giftName(gift, style: style, context: context) {
                card.add(.imageSource(name, backdrop))
            }
        }
        if let file = stickerFile {
            if file.isChatStaticSticker, !file.isAnimatedSticker, !file.isVideoSticker, !file.isWebm,
               let name = ChatLoomDrawnWebpage.staticSticker(file, id: "", frame: sticker, account: context.account, small: false).name {
                card.add(.imageSource(name, sticker))
            } else {
                card.add(.media("gift.sticker.\(ChatLoomDrawnEmptyPeerMedia.revision(file.fileId))", sticker))
            }
        } else {
            card.add(.shimmer(sticker, background: presentation.colors.grayForeground, radius: sticker.width / 2))
        }
        guard let textSize = ChatLoomDrawnCard.measured(data.text) else { return nil }
        let textOrigin = CGPoint(x: floor((frame.width - textSize.width) / 2), y: sticker.maxY + 10)
        guard ChatLoomDrawnCard.valid(CGRect(origin: textOrigin, size: textSize)) else { return nil }
        card.add(.text(data.text, textOrigin))
        var offset: CGFloat = 0
        var bottom = textOrigin.y + textSize.height
        if let author = data.authorLayout {
            guard let authorSize = ChatLoomDrawnCard.measured(author) else { return nil }
            let origin = CGPoint(x: floor((frame.width - authorSize.width) / 2), y: bottom + 7)
            guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: authorSize)) else { return nil }
            let block = author.autoBlockImage
            if let image = block.image {
                let size = image.backingSize
                card.add(.picture(image, CGRect(x: origin.x + block.origin.x, y: origin.y + block.origin.y, width: size.width, height: size.height), flipped: true))
            }
            card.add(.text(author, origin))
            card.add(.tap(CGRect(origin: origin, size: authorSize), Self.authorRegion))
            card.region(Self.authorRegion, CGRect(origin: origin, size: authorSize))
            offset = authorSize.height
            bottom = origin.y + authorSize.height
        }
        if let info = data.info {
            guard let infoSize = ChatLoomDrawnCard.measured(info) else { return nil }
            let origin = CGPoint(x: floor((frame.width - infoSize.width) / 2), y: textOrigin.y + textSize.height + 4 + offset)
            guard ChatLoomDrawnCard.valid(CGRect(origin: origin, size: infoSize)) else { return nil }
            card.add(.text(info, origin))
            bottom = origin.y + infoSize.height
        }
        if let attributes = data.uniqueAttributes {
            let top = textOrigin.y + textSize.height + 5 + offset
            guard addAttributes(attributes, top: top, width: frame.width, to: &card) else { return nil }
            bottom = top + attributes.height
        }
        if let message = data.giftMessage {
            guard addMessage(message, top: bottom + ChatServicePayloads.GiftData.GiftMessage.topSpacing, width: frame.width, to: &card) else { return nil }
        }
        guard let labelSize = ChatLoomDrawnCard.measured(buttonText) else { return nil }
        let button = CGSize(width: ceil(labelSize.width) + 38, height: Self.buttonHeight)
        let buttonFrame = CGRect(x: floor((frame.width - button.width) / 2), y: frame.height - 10 - button.height, width: button.width, height: button.height)
        guard ChatLoomDrawnCard.valid(buttonFrame) else { return nil }
        card.add(.fill(buttonFrame, presentation.colors.isDark && !unique ? NSColor.white.withAlphaComponent(0.12) : NSColor.black.withAlphaComponent(0.12), radius: button.height / 2))
        card.add(.text(buttonText, CGPoint(x: buttonFrame.minX + floor((button.width - labelSize.width) / 2), y: buttonFrame.minY + floor((button.height - labelSize.height) / 2))))
        if let ribbon = data.ribbon {
            ChatLoomDrawnGiftRibbon.add(ribbon, cardWidth: frame.width, glass: System.liquidGlass, to: &card)
        }
        let area = CGRect(origin: .zero, size: frame.size)
        card.add(.tap(area, Self.openRegion))
        card.region(Self.openRegion, area)
        return card
    }
}

final class ChatLoomDrawnGiftStickerMedia: ChatLoomDrawnCardMediaContent {
    private let sticker = StickerMediaContentView(frame: .zero)

    init() {
        sticker.userInteractionEnabled = false
    }

    var view: NSView { sticker }

    func apply(_ item: HostedRowItem, size: NSSize) {
        guard let source = item as? ChatLoomGiftStickerSource, let file = source.stickerFile, let item = item as? ChatCompactServiceCardItem else { return }
        sticker.update(with: file, size: size, context: item.chatInteraction.interactionContext, parent: nil, loomHistory: item.owner as? ChatLoomHistoryModel)
    }
}

enum ChatLoomDrawnGiftMedia {
    static func content(argument: String, item: HostedRowItem, size: NSSize) -> ChatLoomDrawnCardMediaContent? {
        guard item is ChatLoomGiftStickerSource, argument.hasPrefix("sticker") else { return nil }
        return ChatLoomDrawnGiftStickerMedia()
    }
}

enum ChatLoomDrawnGiftRibbon {
    private static let queue = DispatchQueue(label: "org.telegram.ChatLoomDrawnGiftRibbon", qos: .userInitiated)

    static func artworkName(colors: [NSColor], glass: Bool) -> String {
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)ribbon:\(colors.map { String($0.argb) }.joined(separator: ",")):\(glass)"
        if ChatLoomDrawnWebpage.entry(name) != nil { return name }
        return ChatLoomDrawnWebpage.store(name, .custom({ _, _, deliver in
            queue.async { deliver(GiftRibbonView.artwork(colors: colors, direction: .mirroredDiagonal, glass: glass), true) }
            return nil
        }))
    }

    static func letteringName(_ text: String) -> String {
        let name = "\(ChatLoomDrawnWebpage.imagePrefix)ribbonText:\(text)"
        if ChatLoomDrawnWebpage.entry(name) != nil { return name }
        return ChatLoomDrawnWebpage.store(name, .custom({ _, _, deliver in
            queue.async { deliver(GiftRibbonView.letteringImage(text: text, textColor: .white), true) }
            return nil
        }))
    }

    static func frame(cardWidth: CGFloat) -> CGRect {
        let size = GiftRibbonView.naturalSize
        return CGRect(x: cardWidth - size.width, y: 0, width: size.width, height: size.height)
    }

    static func add(_ ribbon: ChatServicePayloads.GiftData.Ribbon, cardWidth: CGFloat, glass: Bool, to card: inout ChatLoomDrawnCard) {
        let frame = frame(cardWidth: cardWidth)
        guard ChatLoomDrawnCard.valid(frame) else { return }
        card.add(.imageSource(artworkName(colors: ribbon.colors, glass: glass), frame))
        card.add(.imageSource(letteringName(ribbon.text), frame))
    }
}

enum ChatLoomDrawnGiftBubble {
    static let name = "\(ChatLoomDrawnWebpage.imagePrefix)giftbubble"
    private static let queue = DispatchQueue(label: "org.telegram.ChatLoomDrawnGiftBubble", qos: .userInitiated)
    private static let fill = NSColor.white.withAlphaComponent(0.15)

    static func register() {
        guard ChatLoomDrawnWebpage.entry(name) == nil else { return }
        _ = ChatLoomDrawnWebpage.store(name, .custom({ size, scale, deliver in
            queue.async {
                let source = messageBubbleImageModern(incoming: true, fillColor: fill, strokeColor: .clear, neighbors: .none)
                deliver(stretched(source: source.0, insets: source.1, size: size, scale: scale), true)
            }
            return nil
        }))
    }

    static func stretched(source: CGImage, insets: NSEdgeInsets, size: CGSize, scale: CGFloat) -> CGImage? {
        let sourcePoints = insets.top + insets.bottom + 1
        guard size.width > 0, size.height > 0, scale > 0, sourcePoints > 0 else { return nil }
        let k = CGFloat(source.height) / sourcePoints
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        let columnsSource = [insets.left * k, source.width.cgFloat - (insets.left + insets.right) * k, insets.right * k]
        let rowsSource = [insets.top * k, source.height.cgFloat - (insets.top + insets.bottom) * k, insets.bottom * k]
        let columnsTarget = [insets.left * scale, CGFloat(width) - (insets.left + insets.right) * scale, insets.right * scale]
        let rowsTarget = [insets.top * scale, CGFloat(height) - (insets.top + insets.bottom) * scale, insets.bottom * scale]
        guard columnsTarget[1] > 0, rowsTarget[1] > 0 else { return nil }
        var sourceY: CGFloat = 0, targetTop: CGFloat = 0
        for row in 0 ..< 3 {
            var sourceX: CGFloat = 0, targetX: CGFloat = 0
            for column in 0 ..< 3 {
                let crop = CGRect(x: sourceX, y: sourceY, width: columnsSource[column], height: rowsSource[row])
                let target = CGRect(x: targetX, y: CGFloat(height) - targetTop - rowsTarget[row], width: columnsTarget[column], height: rowsTarget[row])
                if let piece = source.cropping(to: crop) { context.draw(piece, in: target) }
                sourceX += columnsSource[column]
                targetX += columnsTarget[column]
            }
            sourceY += rowsSource[row]
            targetTop += rowsTarget[row]
        }
        return context.makeImage()
    }
}

private extension Int {
    var cgFloat: CGFloat { CGFloat(self) }
}
