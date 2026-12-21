import Cocoa
import ChatCore
import ChatDrawnRows
import ChatHistoryModel
import InlineStickerLayer
import InputTextView
import LocalAnimations
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import LoomAppKit; import FoundationUtils
import InputView
import UniqueGiftBackground
import ChatModeTypes

public class ChatCompactPillCardItem: ChatCompactServiceCardItem {
    public private(set) var pill: ChatServicePayloads.TextBlock?
    private let pillText: ChatTextSpans?
    private var pillWidth: CGFloat

    public static func pillWidth(rowWidth: CGFloat) -> CGFloat {
        max(1, min(450, rowWidth - 100))
    }

    public init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
         pillText: ChatTextSpans?, channelCommentButton: Bool?) {
        let width = Self.pillWidth(rowWidth: size.width)
        self.pillWidth = width
        self.pillText = pillText
        self.pill = pillText.map {
            Self.makePill($0, width: width, interactions: LinkHooks.shared.globalLinkExecutor(), presentation: presentation)
        }
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, header: nil, channelCommentButton: channelCommentButton)
    }

    private static func makePill(_ text: ChatTextSpans, width: CGFloat, interactions: TextViewInteractions, presentation: TelegramPresentationTheme,
                                 replacing previous: TelegramTextLayout? = nil) -> ChatServicePayloads.TextBlock {
        let layout = text.paragraph.layout(width: width, alignment: .center).selectable(interactions: interactions, alwaysStaticItems: true, replacing: previous)
        return ChatServicePayloads.TextBlock(layout, color: presentation.chatServiceItemColor)
    }

    public var pillHeight: CGFloat { pill?.size.height ?? 0 }

    public override var cardTop: CGFloat { 6 + pillHeight + (isBubbled ? 0 : 6) }
    public override var height: CGFloat { cardTop + cardHeight + (isBubbled ? 3 : 6) }

    public override func makeSize(_ width: CGFloat, oldWidth: CGFloat) -> Bool {
        let result = super.makeSize(width, oldWidth: oldWidth)
        let next = Self.pillWidth(rowWidth: width)
        if next != pillWidth, let label = pill?.label, let pillText {
            pillWidth = next
            pill = Self.makePill(pillText, width: next, interactions: label.interactions, presentation: presentation, replacing: label)
        }
        return result
    }

    public func openCard(_ card: inout ChatLoomDrawnCard, kind: ChatLoomDrawnCard.Kind, width: CGFloat, radius: CGFloat, background: Bool = true) -> CGRect? {
        card.open("row", frame: CGRect(x: 0, y: 0, width: width, height: height))
        let frame = cardFrame(rowWidth: width)
        guard ChatLoomDrawnRecord.validRect(frame) else { return nil }
        if let pill {
            guard ChatLoomDrawnRecord.measured(pill.label) != nil else { return nil }
            let pillFrame = CGRect(origin: CGPoint(x: ChatLoomDrawnCard.centeredX(pill.size.width, in: width) + verticalOffset, y: 6), size: pill.size)
            guard ChatLoomDrawnRecord.validRect(pillFrame) else { return nil }
            card.open("pill", frame: pillFrame)
            card.addTextBlock(pill, at: .zero)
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

public final class ChatCompactGiftCardItem: ChatCompactPillCardItem, ChatLoomGiftStickerSource {
    public static let giftWidth: CGFloat = 220
    public static let buttonHeight: CGFloat = 34
    public static let openRegion = "open"
    public static let authorRegion = "author"
    private static let infoCodeRegion = "infoCode:"
    private static let messageCodeRegion = "messageCode:"

    public let data: ChatServicePayloads.GiftData
    public let buttonText: ChatHostSelectableText?
    public private(set) var stickerFile: TelegramMediaFile?
    private let stickerDisposable = MetaDisposable()

    public static func isGiftAction(_ action: TelegramMediaActionType) -> Bool {
        switch action {
        case .giftPremium, .giftStars, .giftTon, .starGift, .starGiftUnique:
            return true
        default:
            return false
        }
    }

    public static func makeGift(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme,
                         channelCommentButton: Bool? = nil) -> ChatCompactGiftCardItem? {
        guard case let .MessageEntry(message, _, _, _, _, _, _) = entry, message.media.count == 1,
              let media = message.media.first as? TelegramMediaAction, isGiftAction(media.action),
              ChatCompactRowHelpers.admitsServiceCard(message),
              !interaction.isLogInteraction, interaction.mode.customChatContents == nil else { return nil }
        let text = ChatTextComposer()
        guard let content = ChatCompactRowsHooks.shared.makeServiceContent(message, media, interaction, interaction.interactionContext,
                                                    entry, presentation, text),
              let data = content.giftData, supports(data) else { return nil }
        ChatCompactRowsHooks.shared.applyBoldMarkup(text)
        return ChatCompactGiftCardItem(size, entry: entry, interaction: interaction, presentation: presentation, message: message, data: data,
                                       pillText: text.length > 0 ? text.spans(color: presentation.chatServiceItemTextColor) : nil, channelCommentButton: channelCommentButton)
    }

    public static func supports(_ data: ChatServicePayloads.GiftData) -> Bool {
        if case .boughtOnchainGift = data.source { return false }
        return data.source.uniqueGift == nil || data.uniqueAttributes != nil
    }

    private init(_ size: NSSize, entry: ChatHistoryEntry, interaction: ChatInteraction, presentation: TelegramPresentationTheme, message: Message,
                 data: ChatServicePayloads.GiftData, pillText: ChatTextSpans?, channelCommentButton: Bool?) {
        self.data = data
        let title: String
        if data.isPrepaidUpgrade, data.to == interaction.interactionContext.peerId {
            title = L.chat.starsGiftButtonUnpack
        } else {
            title = L.chat.serviceGiftView
        }
        let color = data.source.uniqueGift != nil ? .white : presentation.chatServiceItemTextColor
        self.buttonText = ChatHostSelectableText(ChatTextSpans(title, color: color, font: .medium(.text)), width: .greatestFiniteMagnitude, lines: 1,
                                                 alignment: .center, mode: .textView, mayItems: true)
        super.init(size, entry: entry, interaction: interaction, presentation: presentation, message: message, pillText: pillText, channelCommentButton: channelCommentButton)
        loadSticker()
    }

    deinit {
        stickerDisposable.dispose()
    }

    public override var cardWidth: CGFloat { Self.giftWidth }
    public override var cardHeight: CGFloat { data.height }
    public override var accessibilityLabel: String? {
        [pill?.label.value.string, data.text.value.string, data.info?.value.string].compactMap { $0 }.joined(separator: ", ")
    }

    public var stickerSize: NSSize { data.stickerSize }

    private func loadSticker() {
        let context = self.context
        let signal: Signal<TelegramMediaFile, NoError>
        switch data.source {
        case .premium:
            let alt = data.alt
            signal = context.engine.stickers.loadedStickerPack(reference: .premiumGifts, forceActualized: false)
            |> map { pack -> TelegramMediaFile? in
                guard case let .result(_, items, _) = pack else { return nil }
                let files = items.map { $0.file._parse() }
                return files.first(where: { $0.stickerText?.fixed == alt }) ?? files.first
            }
            |> mapToSignal { file in file.map { .single($0) } ?? .complete() }
            |> take(1)
        case let .stars(amount, _, _, _):
            signal = .single(LocalAnimatedSticker.bestForStarsGift(abs(amount)).file)
        case let .ton(amount, _, _, _):
            signal = .single(LocalAnimatedSticker.bestForTonGift(abs(amount)).file)
        case let .starGift(_, _, _, _, details):
            let file = details.gift.generic?.file ?? details.gift.unique?.file
            signal = file.map { .single($0) } ?? .complete()
        case .boughtOnchainGift:
            return
        }
        stickerDisposable.set((signal |> deliverOnMainQueue).start(next: { [weak self] file in
            guard let self, self.stickerFile?.fileId != file.fileId else { return }
            self.stickerFile = file
            ChatLoomDrawnRichTextRefresh.invalidate(self)
        }))
    }

    public func perform(_ region: String) -> Bool {
        switch region {
        case Self.openRegion: return open()
        case Self.authorRegion:
            guard let author = data.author else { return false }
            chatInteraction.openInfo(author.id, false, nil, nil)
            return true
        default:
            if region.hasPrefix(Self.infoCodeRegion) { return copyCode(region.dropFirst(Self.infoCodeRegion.count), in: data.info) }
            if region.hasPrefix(Self.messageCodeRegion) { return copyCode(region.dropFirst(Self.messageCodeRegion.count), in: data.giftMessage?.text) }
            return false
        }
    }

    private func codeHeaders(_ text: TelegramTextLayout, at origin: CGPoint = .zero) -> [ChatLoomDrawnTextRun] {
        ChatLoomDrawnHostText.runs(part: "", layout: text, origin: origin, fold: nil).filter { $0.region == .codeCopy }
    }

    private func copyCode(_ index: Substring, in text: TelegramTextLayout?) -> Bool {
        guard let text, let index = Int(index) else { return false }
        let headers = codeHeaders(text)
        guard headers.indices.contains(index) else { return false }
        return headers[index].perform(item: self, window: context.window)
    }

    private func addCodeTaps(_ text: TelegramTextLayout?, region: String, to card: inout ChatLoomDrawnCard) {
        guard let text, let group = card.groups.last,
              let frame = card.interactiveTexts.first(where: { $0.layout === text })?.frame else { return }
        let origin = CGPoint(x: frame.minX - group.frame.minX, y: frame.minY - group.frame.minY)
        for (index, header) in codeHeaders(text, at: origin).enumerated() {
            card.tapRegion("\(region)\(index)", frame: header.frame)
        }
    }

    public func open() -> Bool {
        guard let message else { return false }
        let context = self.context
        let hooks = ChatNavigationHooks.shared
        switch data.source {
        case let .premium(months):
            hooks.showPremiumGift(context, data.from, data.to, months, nil, false)
        case let .stars(amount, date, _, from):
            hooks.showGiftTransaction(context, from, Self.transaction(amount: amount, currency: .stars, date: date, peer: .unsupported, starGift: nil), .gift, nil)
        case let .ton(amount, date, _, from):
            hooks.showGiftTransaction(context, from, Self.transaction(amount: amount, currency: .ton, date: date, peer: .unsupported, starGift: nil), .tonGift, nil)
        case let .starGift(amount, date, from, to, details):
            let transaction = Self.transaction(amount: amount, currency: .stars, date: date, peer: to.flatMap { .peer($0) } ?? .unsupported, starGift: details.gift)
            if let unique = details.gift.unique {
                hooks.showCollectibleGift(context, unique, transaction, .starGift(details), false, nil)
            } else {
                hooks.showGiftTransaction(context, from, transaction, .starGift(details), details.reference ?? .message(messageId: message.id))
            }
        case .boughtOnchainGift:
            return false
        }
        return true
    }

    public static func transaction(amount: Int64, currency: CurrencyAmount.Currency, date: Int32, peer: StarsContext.State.Transaction.Peer, starGift: StarGift?) -> StarsContext.State.Transaction {
        StarsContext.State.Transaction(flags: [], id: "", count: .init(amount: .init(value: amount, nanos: 0), currency: currency), date: date, peer: peer, title: "", description: nil,
                                       photo: nil, transactionDate: nil, transactionUrl: nil, paidMessageId: nil, giveawayMessageId: nil, media: [], subscriptionPeriod: nil,
                                       starGift: starGift, floodskipNumber: nil, starrefCommissionPermille: nil, starrefPeerId: nil, starrefAmount: nil, paidMessageCount: nil,
                                       premiumGiftMonths: nil, adsProceedsFromDate: nil, adsProceedsToDate: nil)
    }

    private func addMessage(_ message: ChatServicePayloads.GiftData.GiftMessage, top: CGFloat, width: CGFloat, to card: inout ChatLoomDrawnCard) -> Bool {
        typealias Metrics = GiftMessageLayout
        ChatLoomDrawnGiftBubble.register()
        let size = message.size
        guard let origin = ChatLoomDrawnCard.centeredFrame(size, width: width, top: top)?.origin else { return false }
        let avatar = CGRect(x: origin.x, y: origin.y + size.height - Metrics.avatarSize, width: Metrics.avatarSize, height: Metrics.avatarSize)
        if let peer = message.peer?._asPeer() {
            card.add(.imageSource(ChatLoomDrawnRichImages.avatar(peer, token: "giftMessage_\(peer.id.toInt64())", font: .avatar(6)), avatar))
        }
        let bubbleX = origin.x + Metrics.avatarSize + Metrics.avatarSpacing
        let bubble = CGRect(x: bubbleX, y: origin.y, width: size.width - Metrics.avatarSize - Metrics.avatarSpacing, height: size.height)
        card.add(.imageSource(ChatLoomDrawnGiftBubble.name, bubble))
        guard let textSize = ChatLoomDrawnRecord.measured(message.text) else { return false }
        let bodyX = bubble.minX + Metrics.tailWidth
        let textOrigin = CGPoint(x: floor(bodyX + (bubble.maxX - bodyX - textSize.width) / 2), y: floor(bubble.minY + (bubble.height - textSize.height) / 2))
        guard ChatLoomDrawnRecord.validRect(CGRect(origin: textOrigin, size: textSize)) else { return false }
        card.embedEmoji(message.text)
        card.add(.text(message.text, textOrigin))
        return true
    }

    private func addAttributes(_ attributes: ChatServicePayloads.GiftData.UniqueAttributes, top: CGFloat, width: CGFloat, to card: inout ChatLoomDrawnCard) -> Bool {
        guard let header = ChatLoomDrawnCard.centeredTextFrame(attributes.header, width: width, top: top + 5) else { return false }
        card.add(.text(attributes.header, header.origin))
        var names: [CGSize] = []
        var values: [CGSize] = []
        for attribute in attributes.attributes {
            guard let name = ChatLoomDrawnRecord.measured(attribute.name), let value = ChatLoomDrawnRecord.measured(attribute.value) else { return false }
            names.append(name)
            values.append(value)
        }
        let maxLeft = names.map(\.width).max() ?? 0
        let maxRight = values.map(\.width).max() ?? 0
        let originX = floor((width - (maxLeft + 6 + maxRight)) / 2)
        var y = header.maxY + 5
        for (index, attribute) in attributes.attributes.enumerated() {
            let nameOrigin = CGPoint(x: originX + maxLeft - names[index].width, y: y)
            let valueOrigin = CGPoint(x: originX + maxLeft + 6, y: y)
            guard ChatLoomDrawnRecord.validRect(CGRect(origin: nameOrigin, size: names[index])), ChatLoomDrawnRecord.validRect(CGRect(origin: valueOrigin, size: values[index])) else { return false }
            card.add(.text(attribute.name, nameOrigin))
            card.add(.text(attribute.value, valueOrigin))
            y += max(names[index].height, values[index].height) + 6
        }
        return true
    }

    public override func drawnCard(width: CGFloat) -> ChatLoomDrawnCard? {
        guard width.isFinite, width > 0 else { return nil }
        var card = ChatLoomDrawnCard(kind: .gift, families: .serviceCards)
        guard let frame = openCard(&card, kind: .gift, width: width, radius: 24) else { return nil }
        let sticker = CGRect(x: floor((frame.width - stickerSize.width) / 2), y: 10, width: stickerSize.width, height: stickerSize.height)
        let unique = data.source.uniqueGift
        if let gift = unique {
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
                card.add(.media("gift.sticker.\(ChatCompactRowHelpers.mediaRevision(file.fileId))", sticker))
            }
        } else {
            card.add(.shimmer(sticker, background: presentation.colors.grayForeground, radius: sticker.width / 2))
        }
        guard let textFrame = ChatLoomDrawnCard.centeredTextFrame(data.text, width: frame.width, top: sticker.maxY + 10) else { return nil }
        card.add(.text(data.text, textFrame.origin))
        var offset: CGFloat = 0
        var bottom = textFrame.maxY
        if let author = data.authorBlock {
            guard ChatLoomDrawnRecord.measured(author.label) != nil,
                  let authorFrame = ChatLoomDrawnCard.centeredFrame(author.size, width: frame.width, top: bottom + 7) else { return nil }
            card.addTextBlock(author, at: authorFrame.origin)
            card.tapRegion(Self.authorRegion, frame: authorFrame)
            offset = authorFrame.height
            bottom = authorFrame.maxY
        }
        if let info = data.info {
            guard let infoFrame = ChatLoomDrawnCard.centeredTextFrame(info, width: frame.width, top: textFrame.maxY + 4 + offset) else { return nil }
            card.embedEmoji(info)
            card.add(.text(info, infoFrame.origin))
            bottom = infoFrame.maxY
        }
        if let attributes = data.uniqueAttributes {
            let top = textFrame.maxY + 5 + offset
            guard addAttributes(attributes, top: top, width: frame.width, to: &card) else { return nil }
            bottom = top + attributes.height
        }
        if let message = data.giftMessage {
            guard addMessage(message, top: bottom + GiftMessageLayout.topSpacing, width: frame.width, to: &card) else { return nil }
        }
        let color = (presentation.colors.isDark && unique == nil ? NSColor.white : NSColor.black).withAlphaComponent(0.12)
        guard let buttonText, card.addPillButton(buttonText, in: frame.size, height: Self.buttonHeight, padding: 38,
                                 top: frame.height - 10 - Self.buttonHeight, color: color) else { return nil }
        if let ribbon = data.ribbon {
            card.add(.giftRibbon(text: ribbon.text, colors: ribbon.colors, glass: System.liquidGlass))
        }
        card.tapRegion(Self.openRegion, frame: CGRect(origin: .zero, size: frame.size))
        addCodeTaps(data.info, region: Self.infoCodeRegion, to: &card)
        addCodeTaps(data.giftMessage?.text, region: Self.messageCodeRegion, to: &card)
        return card
    }
}

extension ChatCompactServiceCardItem: ChatLoomDrawnCardStickerRow {
    public func drawnCardSticker(_ token: String) -> ChatLoomDrawnFileStickerLayer.Source? {
        guard token.hasPrefix("gift.sticker"), let file = (self as? ChatLoomGiftStickerSource)?.stickerFile else { return nil }
        return (file, chatInteraction.interactionContext)
    }
}

public enum ChatLoomDrawnGiftBubble {
    public static let name = "\(ChatLoomDrawnWebpage.imagePrefix)giftbubble"
    private static let queue = DispatchQueue(label: "org.telegram.ChatLoomDrawnGiftBubble", qos: .userInitiated)
    private static let fill = NSColor.white.withAlphaComponent(0.15)

    static func register() {
        guard ChatLoomDrawnWebpage.entry(name) == nil else { return }
        _ = ChatLoomDrawnWebpage.store(name, .custom({ size, scale, deliver in
            queue.async {
                let source = messageBubbleImageModern(incoming: true, fillColor: fill, neighbors: .none)
                deliver(stretched(source: source.0, insets: source.1, size: size, scale: scale), true)
            }
            return nil
        }))
    }

    public static func stretched(source: CGImage, insets: NSEdgeInsets, size: CGSize, scale: CGFloat) -> CGImage? {
        let sourcePoints = insets.top + insets.bottom + 1
        guard size.width > 0, size.height > 0, scale > 0, sourcePoints > 0 else { return nil }
        let k = CGFloat(source.height) / sourcePoints
        let width = Int((size.width * scale).rounded(.up)), height = Int((size.height * scale).rounded(.up))
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.interpolationQuality = .high
        func slices(_ pixels: Int, _ factor: CGFloat, _ start: CGFloat, _ end: CGFloat) -> [(offset: CGFloat, length: CGFloat)] {
            let first = start * factor
            let middle = CGFloat(pixels) - (start + end) * factor
            return [(0, first), (first, middle), (first + middle, end * factor)]
        }
        let columns = slices(width, scale, insets.left, insets.right)
        let rows = slices(height, scale, insets.top, insets.bottom)
        guard columns[1].length > 0, rows[1].length > 0 else { return nil }
        let sourceColumns = slices(source.width, k, insets.left, insets.right)
        let sourceRows = slices(source.height, k, insets.top, insets.bottom)
        for (sy, y) in zip(sourceRows, rows) {
            for (sx, x) in zip(sourceColumns, columns) {
                let crop = CGRect(x: sx.offset, y: sy.offset, width: sx.length, height: sy.length)
                let target = CGRect(x: x.offset, y: CGFloat(height) - y.offset - y.length, width: x.length, height: y.length)
                if let piece = source.cropping(to: crop) { context.draw(piece, in: target) }
            }
        }
        return context.makeImage()
    }
}
