import Cocoa
import AvatarUI
import ChatHistoryModel
import InAppSettings
import CoreText
import InlineStickerLayer
import LoomCore
import LoomUI
import MessageUtils
import Postbox
import SwiftSignalKit
import TelegramContext
import InlineStickers
import TelegramCore
import TelegramMedia
import TelegramMediaPlayer
import TelegramMediaResources
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import HostedRows
import TGUIKit

extension ChatLoomBubbleFamilies {
    public static let service = ChatLoomBubbleFamilies(rawValue: 1 << 11)
}

struct ChatLoomDrawnService {
    enum Kind: String {
        case date
        case unread
        case comments
        case replies
        case topic
        case service
        case userInfo
        case newThread
    }

    enum Region: Equatable {
        case datePill
        case text
        case photo
        case topic
        case commonGroups
        case logAvatar
        case updateApp
    }

    enum Asset: String {
        case photo
        case topicAvatar
        case topicIcon
        case logAvatar
    }

    indirect enum Layer {
        case fill(CGRect, NSColor, radius: CGFloat)
        case blur(CGRect, tint: NSColor, radius: CGFloat, material: String, mask: CGImage?, opacity: CGFloat = 1)
        case picture(CGImage, CGRect, flipped: Bool)
        case text(String, TextViewLayout, CGPoint)
        case preparedText(String, LoomHostTextLayout, CGPoint)
        case selectableText(String, ChatHostSelectableText, CGPoint)
        case asset(Asset, CGRect)
        case walletTransfer(CGRect)
        case reactions(CGRect)
        case clip(CGRect, radius: CGFloat, [Layer], press: CGFloat = 0, appear: Bool = false, key: String = "")
    }

    static let dateMotion: CGFloat = 0.25

    static func offset(_ layers: [Layer], by point: CGPoint) -> [Layer] {
        layers.map { layer in
            switch layer {
            case let .fill(rect, color, radius): return .fill(rect.offsetBy(dx: -point.x, dy: -point.y), color, radius: radius)
            case let .blur(rect, tint, radius, material, mask, opacity): return .blur(rect.offsetBy(dx: -point.x, dy: -point.y), tint: tint, radius: radius, material: material, mask: mask, opacity: opacity)
            case let .picture(image, rect, flipped): return .picture(image, rect.offsetBy(dx: -point.x, dy: -point.y), flipped: flipped)
            case let .text(suffix, layout, origin): return .text(suffix, layout, CGPoint(x: origin.x - point.x, y: origin.y - point.y))
            case let .selectableText(suffix, layout, origin): return .selectableText(suffix, layout, CGPoint(x: origin.x - point.x, y: origin.y - point.y))
            case let .preparedText(suffix, layout, origin): return .preparedText(suffix, layout, CGPoint(x: origin.x - point.x, y: origin.y - point.y))
            case let .asset(asset, rect): return .asset(asset, rect.offsetBy(dx: -point.x, dy: -point.y))
            case let .walletTransfer(rect): return .walletTransfer(rect.offsetBy(dx: -point.x, dy: -point.y))
            case let .reactions(rect): return .reactions(rect.offsetBy(dx: -point.x, dy: -point.y))
            case let .clip(rect, radius, children, press, appear, key): return .clip(rect.offsetBy(dx: -point.x, dy: -point.y), radius: radius, children, press: press, appear: appear, key: key)
            }
        }
    }

    static let sourcePrefix = "chatservice:"
    static let materialWindow = "window"

    let kind: Kind
    var layers: [Layer] = []
    var regions: [(region: Region, frame: CGRect)] = []
    var families: ChatLoomBubbleFamilies = [.service]
    var requiresEnabledFamilies = true

    static func flattened(_ layers: [Layer]) -> [Layer] {
        layers.flatMap { layer -> [Layer] in
            if case let .clip(_, _, children, _, _, _) = layer { return flattened(children) }
            return [layer]
        }
    }

    var texts: [(suffix: String, layout: TextViewLayout, origin: CGPoint)] {
        Self.flattened(layers).compactMap { layer in
            if case let .text(suffix, layout, origin) = layer { return (suffix, layout, origin) }
            return nil
        }
    }

    static func presentation(of item: HostedRowItem) -> TelegramPresentationTheme? {
        switch item {
        case let item as ChatHistoryDateSeparator: return item.presentation
        case let item as ChatHistoryTopicSeparator: return item.presentation
        case let item as ChatHistoryMessageRow: return item.presentation
        case let item as ChatCompactEventLogServiceItem: return item.presentation
        default: return nil
        }
    }

    @inline(__always)
    static func valid(_ rect: CGRect) -> Bool {
        ChatLoomDrawnRecord.validRect(rect)
    }

    @inline(__always)
    static func measured(_ layout: TextViewLayout) -> CGSize? {
        ChatLoomDrawnRecord.measured(layout, requireZeroInsets: true)
    }

    private static let layerShape = LoomShape.of(sorted: ["an", "ap", "c", "h", "k", "ls", "m", "mat", "mh", "mw", "o", "ps", "r", "s", "t", "w", "x", "y"])
    private static let rowShape = LoomShape.of(sorted: ["kind", "layers", "svc"])

    static func horizontalOffset(_ state: MonoforumUIState?) -> CGFloat {
        state == .vertical ? ChatHistoryMetrics.current.serviceVerticalTopicOffset : 0
    }

    static func centeringWidth(rowWidth: CGFloat, list: Bool) -> CGFloat {
        list ? min(ChatCompactRowGeometry.listColumnMaxWidth, rowWidth) : rowWidth
    }

    static func datePillFrame(textSize: CGSize, width rowWidth: CGFloat, height: CGFloat, vertical: Bool, list: Bool = false) -> CGRect? {
        let metrics = ChatHistoryMetrics.current
        let width = centeringWidth(rowWidth: rowWidth, list: list)
        let available = max(0, width - (vertical ? metrics.datePillVerticalTopicWidthInset : metrics.datePillMaximumWidthInset))
        let dateWidth = min(textSize.width, available)
        guard dateWidth == textSize.width else { return nil }
        let pill = NSMakeSize(dateWidth + metrics.servicePillHorizontalInset * 2, textSize.height + metrics.servicePillVerticalInset * 2)
        let rect = NSRect(x: floor((width - pill.width) / 2) + (vertical ? metrics.serviceVerticalTopicOffset : 0), y: floor((height - pill.height) / 2),
                          width: pill.width, height: pill.height)
        return valid(rect) ? rect : nil
    }

    static func date(_ item: ChatLoomHistoryDateItem, width: CGFloat, height: CGFloat, hidden: Bool, counter: LoomHostTextLayout?) -> Self? {
        var result = Self(kind: .date, requiresEnabledFamilies: false)
        guard !hidden, let text = item.text.service else { return result }
        let metrics = ChatHistoryMetrics.current
        let countWidth = counter.map { $0.size.width + metrics.dateCounterGap } ?? 0
        let content = CGSize(width: text.size.width + countWidth, height: text.size.height)
        guard let rect = datePillFrame(textSize: content, width: width, height: height, vertical: item.monoforumState == .vertical, list: !item.isBubbled) else { return nil }
        let textOrigin = CGPoint(x: rect.minX + metrics.servicePillHorizontalInset, y: rect.minY + metrics.servicePillVerticalInset)
        result.layers.append(.fill(rect, item.presentation.chatServiceItemColor, radius: rect.height / 2))
        result.layers.append(.preparedText("d", text, textOrigin))
        if let counter {
            let countOrigin = CGPoint(x: textOrigin.x + text.size.width + metrics.dateCounterGap, y: textOrigin.y)
            result.layers.append(.preparedText("c", counter, countOrigin))
        }
        result.regions.append((.datePill, rect))
        return result
    }

    static func unreadFrames(textSize: CGSize, width: CGFloat, height: CGFloat, offset: CGFloat) -> (background: CGRect, text: CGPoint)? {
        let metrics = ChatHistoryMetrics.current
        let background = NSMakeRect(0, 0, width, height).insetBy(dx: metrics.unreadHorizontalInset, dy: metrics.unreadVerticalInset)
        let origin = CGPoint(x: round((width - textSize.width) / 2) + offset, y: round((height - textSize.height) / 2))
        return valid(background) ? (background, origin) : nil
    }

    static func commentsFrames(textSize: CGSize, width: CGFloat, height: CGFloat) -> (box: CGRect, text: CGPoint)? {
        let metrics = ChatHistoryMetrics.current
        let box = NSMakeSize(textSize.width + metrics.servicePillHorizontalInset * 2, textSize.height + metrics.servicePillVerticalInset * 2)
        let rect = NSRect(x: round((width - box.width) / 2), y: round((height - box.height) / 2), width: box.width, height: box.height)
        guard valid(rect) else { return nil }
        return (rect, CGPoint(x: rect.minX + round((box.width - textSize.width) / 2), y: rect.minY + round((box.height - textSize.height) / 2)))
    }

    static func unread(_ item: ChatLoomUnreadRowItem, width: CGFloat, height: CGFloat) -> Self? {
        let metrics = ChatHistoryMetrics.current
        let offset = item.hasVerticalTopic ? metrics.serviceVerticalTopicOffset : 0
        guard let (background, origin) = unreadFrames(textSize: item.text.size, width: width, height: height, offset: offset) else { return nil }
        var result = Self(kind: .unread, families: [])
        result.layers.append(.fill(background, item.presentation.colors.grayBackground, radius: metrics.unreadRadius))
        result.layers.append(.preparedText("u", item.text, origin))
        return result
    }

    static func header(_ item: ChatLoomHistoryHeaderItem, width: CGFloat, height: CGFloat) -> Self {
        switch item.kind {
        case .comments:
            var result = Self(kind: .comments, families: [])
            guard let text = item.text, let frames = commentsFrames(textSize: text.size, width: width, height: height) else { return result }
            if item.shouldBlurService {
                result.layers.append(.blur(frames.box, tint: item.chatTheme.blurServiceColor, radius: frames.box.height / 2, material: materialWindow, mask: nil))
            } else {
                result.layers.append(.fill(frames.box, item.chatTheme.chatServiceItemColor, radius: frames.box.height / 2))
            }
            result.layers.append(.preparedText("c", text, frames.text))
            return result
        case .replies:
            var result = Self(kind: .replies, families: [])
            let metrics = ChatHistoryMetrics.current
            let cardWidth = item.kind.cardWidth(width, metrics: metrics)
            let card = CGRect(x: floor((width - cardWidth) / 2), y: metrics.repliesTopInset, width: cardWidth,
                              height: height - metrics.repliesTopInset - metrics.repliesBottomInset)
            guard valid(card) else { return result }
            let colors = item.chatTheme.colors
            let radius = colors.listBackground == colors.background ? 0 : metrics.repliesCornerRadius
            result.layers.append(.fill(card, colors.background, radius: radius))
            if let text = item.text {
                let origin = CGPoint(x: card.minX + round((card.width - text.size.width) / 2), y: card.minY + metrics.repliesContentVerticalInset)
                result.layers.append(.preparedText("r", text, origin))
            }
            return result
        case .newThread:
            var result = Self(kind: .newThread, families: [])
            guard let title = item.text, let info = item.detail else { return result }
            let metrics = ChatHistoryMetrics.current
            let offset = item.isVerticalTopic ? metrics.serviceVerticalTopicOffset : 0
            let card = CGRect(x: round((width - metrics.newThreadCardWidth) / 2) + offset, y: round(metrics.newThreadCardHeightInset / 2),
                              width: metrics.newThreadCardWidth, height: height - metrics.newThreadCardHeightInset)
            let ink = item.chatTheme.chatServiceItemTextColor
            guard valid(card), let photo = ChatLoomDrawnServiceImages.newThreadPhoto(color: ink) else { return result }
            let chevron = ChatLoomDrawnServiceImages.newThreadChevron(color: ink)
            if item.shouldBlurService {
                result.layers.append(.blur(card, tint: item.chatTheme.blurServiceColor, radius: metrics.newThreadRadius, material: materialWindow, mask: nil))
            }
            func center(_ size: CGSize, y: CGFloat) -> CGRect {
                CGRect(origin: CGPoint(x: card.minX + round((card.width - size.width) / 2), y: y), size: size)
            }
            let photoFrame = center(photo.backingSize, y: card.minY + metrics.newThreadPhotoTopInset)
            let titleFrame = center(title.size, y: photoFrame.maxY + metrics.newThreadItemGap)
            let infoFrame = center(info.size, y: titleFrame.maxY + metrics.newThreadItemGap)
            let chevronFrame = center(chevron.backingSize, y: infoFrame.maxY + metrics.newThreadItemGap)
            result.layers.append(.picture(photo, photoFrame, flipped: false))
            result.layers.append(.preparedText("t", title, titleFrame.origin))
            result.layers.append(.preparedText("i", info, infoFrame.origin))
            result.layers.append(.picture(chevron, chevronFrame, flipped: false))
            return result
        }
    }

    static func topicMaterial(dark: Bool) -> String {
        dark ? "hudWindow" : "titlebar"
    }

    struct TopicFrames: Equatable {
        let background: CGRect
        let animation: CGRect
        let text: CGPoint
        let chevron: CGRect
    }

    static func topicFrames(textSize: CGSize, chevronSize: CGSize, width: CGFloat, height: CGFloat, isTopic: Bool, vertical: Bool) -> TopicFrames? {
        let metrics = ChatHistoryMetrics.current
        let pillHeight = isTopic ? metrics.forumTopicPillHeight : metrics.peerTopicPillHeight
        let animationSize = NSMakeSize(metrics.topicIconSize, metrics.topicIconSize)
        let blockWidth = animationSize.width + textSize.width + chevronSize.width + metrics.topicTitleGap + metrics.topicChevronGap
        let containerX = round((width - blockWidth) / 2) + (vertical ? metrics.serviceVerticalTopicOffset : 0)
        let background = CGRect(x: containerX - metrics.topicChevronGap, y: (height - pillHeight) / 2,
                                width: blockWidth + metrics.topicChevronGap, height: pillHeight)
        let animation = CGRect(x: containerX + (isTopic ? metrics.topicIconOffset : 0), y: round((height - animationSize.height) / 2),
                               width: animationSize.width, height: animationSize.height)
        let text = CGPoint(x: animation.maxX + metrics.topicTitleGap, y: round((height - textSize.height) / 2))
        let chevron = CGRect(x: text.x + textSize.width + metrics.topicChevronGap,
                             y: round((height - chevronSize.height) / 2) - metrics.topicChevronRise,
                             width: chevronSize.width, height: chevronSize.height)
        guard valid(background), valid(animation), valid(chevron) else { return nil }
        return TopicFrames(background: background, animation: animation, text: text, chevron: chevron)
    }

    static func topic(_ item: ChatLoomHistoryTopicItem, width: CGFloat, height: CGFloat, hidden: Bool) -> Self {
        guard let text = item.text.service else { return Self(kind: .topic, requiresEnabledFamilies: false) }
        var result = topic(item, textSize: text.size, width: width, height: height, hidden: hidden) { .preparedText("t", text, $0) }
            ?? Self(kind: .topic)
        result.requiresEnabledFamilies = false
        return result
    }

    private static func topic(_ item: any ChatHistoryTopicSeparator, textSize: CGSize, width: CGFloat, height: CGFloat, hidden: Bool, textLayer: (CGPoint) -> Layer) -> Self? {
        guard item.context != nil, case let .topicSeparator(_, type, _, _) = item.entry else { return nil }
        var result = Self(kind: .topic)
        let presentation = item.presentation
        let isTopic: Bool
        if case .topic = type { isTopic = true } else { isTopic = false }
        let chevron = ChatLoomDrawnServiceImages.chevron(color: item.color)
        guard let frames = topicFrames(textSize: textSize, chevronSize: chevron.backingSize, width: width, height: height,
                                       isTopic: isTopic, vertical: item.entry.additionalData.monoforumState == .vertical),
              let line = ChatLoomDrawnServiceImages.dashedLine(width: width, color: presentation.chatServiceItemColor) else { return nil }
        let lineHeight = ChatHistoryMetrics.current.topicLineHeight
        result.layers.append(.picture(line, CGRect(x: 0, y: (height - lineHeight) / 2, width: width, height: lineHeight), flipped: false))
        result.regions.append((.topic, CGRect(x: 0, y: 0, width: width, height: height)))
        guard !hidden else { return result }

        let background = frames.background
        if item.shouldBlurService {
            result.layers.append(.blur(background, tint: presentation.chatServiceItemColor, radius: background.height / 2,
                                       material: topicMaterial(dark: presentation.colors.isDark), mask: nil))
        } else {
            result.layers.append(.fill(background, presentation.chatServiceItemColor, radius: background.height / 2))
        }
        result.layers.append(textLayer(frames.text))
        result.layers.append(.picture(chevron, frames.chevron, flipped: false))
        result.layers.append(.asset(isTopic ? .topicIcon : .topicAvatar, frames.animation))
        return result
    }

    static func serviceTextFrame(size: CGSize, width: CGFloat, entry: ChatHistoryEntry) -> CGRect {
        CGRect(x: round((width - size.width) / 2) + horizontalOffset(entry.additionalData.monoforumState),
               y: 6, width: size.width, height: size.height)
    }

    static func service(_ item: any ChatHistoryServiceRow, width: CGFloat) -> Self? {
        let text = item.serviceText
        let frame = serviceTextFrame(size: text.layoutSize, width: width, entry: item.entry)
        guard valid(frame) else { return nil }
        var result = Self(kind: .service)
        appendServiceBlock(item.serviceBlockImage, origin: .zero, frame: frame, blur: item.shouldBlurService,
                           tint: item.presentation.blurServiceColor, into: &result)
        result.layers.append(.selectableText("s", text, frame.origin))
        if interactiveText(item) {
            result.layers = [.clip(frame, radius: 0, Self.offset(result.layers, by: frame.origin), press: 1.03, key: "text")]
        }
        result.regions.append((.text, frame))
        if let item = item as? ChatLoomHistoryServiceItem, let data = item.walletTransferData {
            let center = width / 2
            let offset = horizontalOffset(item.entry.additionalData.monoforumState)
            let x = round(center - data.width / 2) + offset
            let y = frame.maxY + item.walletTransferSpacing
            result.layers.append(.walletTransfer(CGRect(x: x, y: y, width: data.width, height: data.height)))
            if let size = item.reactionsLayout?.size, size.width > 0, size.height > 0 {
                let origin = CGPoint(x: round(center - size.width / 2) + offset, y: item.height - size.height)
                result.layers.append(.reactions(CGRect(origin: origin, size: size)))
                result.families.insert(.reactions)
            }
        }
        return result
    }

    static func userInfo(_ item: ChatLoomHistoryUserInfoItem, width: CGFloat, height: CGFloat) -> Self {
        var result = Self(kind: .userInfo, requiresEnabledFamilies: false)
        let layout = item.layout
        let metrics = ChatHistoryMetrics.current
        let cardWidth = metrics.userInfoCardWidth
        let card = CGRect(x: round((width - cardWidth) / 2), y: round(metrics.userInfoCardHeightInset / 2),
                          width: cardWidth, height: height - metrics.userInfoCardHeightInset)
        guard valid(card) else { return result }
        let radius = metrics.userInfoRadius
        let presentation = item.presentationTheme
        if item.shouldBlurService {
            result.layers.append(.blur(card, tint: presentation.blurServiceColor, radius: radius, material: materialWindow, mask: nil))
        } else {
            result.layers.append(.fill(card, presentation.chatServiceItemColor, radius: radius))
        }

        let inset = metrics.userInfoSectionInset
        let titleY = card.minY + inset * 2
        if let title = layout.title {
            let origin = CGPoint(x: card.minX + round((cardWidth - title.size.width) / 2), y: titleY)
            result.layers.append(.preparedText("h", title, origin))
        }
        let maxLeft = layout.attributes.compactMap { $0.name?.size.width }.max() ?? 0
        let maxRight = layout.attributes.compactMap { $0.value?.size.width }.max() ?? 0
        let gap = metrics.userInfoAttributeSpacing
        let columnX = card.minX + (cardWidth - (maxLeft + gap + maxRight)) / 2
        var y = titleY + (layout.title?.size.height ?? 0) + inset
        for (index, attribute) in layout.attributes.enumerated() {
            if let name = attribute.name {
                result.layers.append(.preparedText("l\(index)", name, CGPoint(x: columnX + maxLeft - name.size.width, y: y)))
            }
            if let value = attribute.value {
                result.layers.append(.preparedText("r\(index)", value, CGPoint(x: columnX + maxLeft + gap, y: y)))
            }
            y += max(attribute.name?.size.height ?? 0, attribute.value?.size.height ?? 0) + gap
        }
        if let footer = layout.footer {
            let origin = CGPoint(x: card.minX + round((cardWidth - footer.size.width) / 2), y: card.minY + item.attributesHeight)
            result.layers.append(.preparedText("g", footer, origin))
        }
        result.layers = [.clip(card, radius: radius, offset(result.layers, by: card.origin), press: item.groupsCount > 0 ? 1.03 : 0, key: "userInfo")]
        if item.groupsCount > 0 {
            result.regions.append((.commonGroups, card))
        }
        return result
    }

    static func interactiveText(_ item: any ChatHistoryMessageRow) -> Bool {
        guard let action = item.message?.extendedMedia as? TelegramMediaAction,
              case let .messageAutoremoveTimeoutUpdated(timeout, _) = action.action, let peer = item.chatInteraction.peer else { return false }
        return peer.canManageDestructTimer && timeout > 0
    }

    static let vouchedKeys: Set<String> = ChatLoomTextBubble.AttributeKeys.links
        .union(ChatLoomTextBubble.AttributeKeys.entities)
        .union([TextInputAttributes.embedded.rawValue])

    static func hostLayout(_ layout: TextViewLayout, paletteIdentity: Int, links: [(range: NSRange, target: String)]) -> LoomHostTextLayout? {
        guard layout.maskBlockImage.1 == nil, layout.blockQuotes.isEmpty, !layout.isBigEmoji, layout.cutout == nil,
              layout.maxGlyphDrawCount == nil, layout.selectedRange.range.location == NSNotFound,
              layout.additionalSelections.isEmpty, !layout.lines.isEmpty, !layout.hasHexColorMarks, !layout.hasSpoilerRanges,
              let size = measured(layout) else { return nil }
        let allowed = ChatLoomTextBubble.AttributeKeys.base.union(vouchedKeys)
        var supported = true
        let string = layout.attributedString
        string.enumerateAttributes(in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { attributes, _, stop in
            if attributes.keys.contains(where: { !allowed.contains($0.rawValue) }) {
                supported = false
                stop.pointee = true
            }
        }
        guard supported, let lineHeight = layout.lines.first?.frame.height, lineHeight.isFinite, lineHeight > 0 else { return nil }
        let origins = layout.lines.map { line in
            let pen = layout.penFlush == 0.5 && line.penFlush != 0.5
                ? 0 : CGFloat(CTLineGetPenOffsetForFlush(line.line, line.penFlush, Double(size.width)))
            return CGPoint(x: pen + line.frame.minX, y: line.frame.minY)
        }
        guard origins.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return nil }
        var fills: [(rect: CGRect, color: CGColor)] = []
        for (line, origin) in zip(layout.lines, origins) {
            for strike in line.strikethroughFills {
                fills.append((CGRect(x: origin.x + strike.frame.minX, y: line.frame.minY - strike.frame.height / 2,
                                     width: strike.frame.width, height: .borderSize), strike.color.cgColor))
            }
            for underline in line.underlineFills {
                fills.append((CGRect(x: origin.x + underline.frame.minX, y: line.frame.minY + 1,
                                     width: underline.frame.width, height: .borderSize), underline.color.cgColor))
            }
        }
        let backgroundFills = layout.linkStrokeFills.map { (rect: $0.frame, color: $0.color.cgColor) }
        return LoomHostTextLayout(lines: layout.lines.map(\.line), origins: origins, size: size, lineHeight: lineHeight,
                                  string: layout.attributedString, paletteIdentity: paletteIdentity, supported: true,
                                  links: links, fills: fills, backgroundFills: backgroundFills, vouchedKeys: vouchedKeys)
    }

    static func selectableHostLayout(_ host: LoomHostTextLayout, string: NSAttributedString, links: [(range: NSRange, target: String)], palette: Int) -> LoomHostTextLayout? {
        var coveredEmbeddings = true
        string.enumerateAttribute(TextInputAttributes.embedded, in: NSRange(location: 0, length: string.length), options: .longestEffectiveRangeNotRequired) { value, range, stop in
            guard value != nil, !(value is InlineStickerItem), !host.emojis.contains(where: { NSIntersectionRange($0.range, range).length == range.length }) else { return }
            coveredEmbeddings = false
            stop.pointee = true
        }
        guard coveredEmbeddings else { return nil }
        guard !links.isEmpty else { return host.withPaletteIdentity(palette) }
        return LoomHostTextLayout(lines: host.lines, origins: host.origins, size: host.size, lineHeight: host.lineHeight, string: string, paletteIdentity: palette,
                                  supported: true, links: links, vouchedKeys: ChatLoomTextBubble.AttributeKeys.links.union([TextInputAttributes.embedded.rawValue]),
                                  emojis: host.emojis)
    }

    func admit(key: Int, revision: Int, prefix: String, palette: Int, owner: ChatLoomDrawnRows,
               remainingEntries: Int, remainingCost: Int) -> ChatLoomTextBubble.Admission {
        let registry = owner.registry
        var links: [String: ChatLoomTextBubble.Link] = [:]
        var batch: [(id: String, layout: LoomHostTextLayout)] = []
        for layer in Self.flattened(layers) {
            switch layer {
            case let .text(suffix, text, _):
                let id = "\(prefix).\(suffix)"
                let table = ChatLoomTextBubble.links(text, prefix: id)
                guard let layout = Self.hostLayout(text, paletteIdentity: palette, links: table.ranges) else { return .unsupported }
                links.merge(table.values) { current, _ in current }
                batch.append((id, layout))
            case let .selectableText(suffix, text, _):
                let id = "\(prefix).\(suffix)"
                let table = ChatLoomTextBubble.links(text, prefix: id)
                let host = text.host
                guard let layout = Self.selectableHostLayout(host, string: text.attributedString, links: table.ranges, palette: palette) else { return .unsupported }
                links.merge(table.values) { current, _ in current }
                batch.append((id, layout))
            case let .preparedText(suffix, layout, _):
                batch.append(("\(prefix).\(suffix)", layout.withPaletteIdentity(palette)))
            default:
                break
            }
        }
        let admitted: ChatLoomAdmittedTexts
        switch ChatLoomAdmittedTexts.admit(batch, in: registry, remainingEntries: remainingEntries, remainingCost: remainingCost) {
        case let .success(result): admitted = result
        case let .failure(failure): return failure.admission
        }
        var committed = false
        defer {
            if !committed { admitted.unregister(from: registry) }
        }
        let cost = admitted.cost

        let store = Self.state(for: owner).images
        store.sweep { owner.presentation(key: $0, revision: $1) != .null }
        guard let spans = admitted.makeSpans() else { return .generationRejected }
        var counters: [String: Int] = [:]
        func layer(_ type: String, _ rect: CGRect, color: Value = .null, radius: CGFloat = 0, source: Value = .null,
                   mask: Value = .null, maskSize: CGSize = .zero, material: Value = .null, opacity: CGFloat = 1, children: Value = .null,
                   press: CGFloat = 0, appear: Bool = false, key: String? = nil) -> Value {
            let k = key ?? "\(type).\(counters[type, default: 0])"
            counters[type, default: 0] += 1
            return .record(LoomRecord(shape: Self.layerShape, values: [
                ChatLoomDrawnRecord.number(kind == .date ? ChatLoomDrawnService.dateMotion : 0), .bool(appear), color,
                ChatLoomDrawnRecord.number(rect.height), .string(k), children, mask, material,
                ChatLoomDrawnRecord.number(maskSize.height), ChatLoomDrawnRecord.number(maskSize.width),
                ChatLoomDrawnRecord.number(opacity), ChatLoomDrawnRecord.number(press), ChatLoomDrawnRecord.number(radius),
                source, .string(type), ChatLoomDrawnRecord.number(rect.width),
                ChatLoomDrawnRecord.number(rect.minX), ChatLoomDrawnRecord.number(rect.minY)
            ]))
        }
        var textIndex = 0
        func convert(_ layers: [Layer]) -> [Value]? {
            var values: [Value] = []
            for item in layers {
                switch item {
                case let .fill(rect, color, radius):
                    values.append(layer("fill", rect, color: .string(ChatLoomTextBubble.color(color)), radius: radius))
                case let .blur(rect, tint, radius, material, mask, opacity):
                    if let mask {
                        guard let name = store.admit(mask, key: key, revision: revision) else { return nil }
                        values.append(layer("blurMask", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius,
                                            mask: .string(name), maskSize: mask.backingSize, material: .string(material), opacity: opacity))
                    } else {
                        values.append(layer("blur", rect, color: .string(ChatLoomTextBubble.color(tint)), radius: radius, material: .string(material), opacity: opacity))
                    }
                case let .picture(image, rect, flipped):
                    guard let name = store.admit(image, key: key, revision: revision) else { return nil }
                    values.append(layer(flipped ? "flip" : "img", rect, source: .string(name)))
                case let .text(suffix, _, origin), let .preparedText(suffix, _, origin), let .selectableText(suffix, _, origin):
                    guard textIndex < spans.count else { return nil }
                    values.append(layer("text", CGRect(origin: origin, size: .zero), source: spans[textIndex], key: "text.\(suffix)"))
                    textIndex += 1
                case let .asset(asset, rect):
                    let item = owner.rowItem?(key)
                    let id = "asset.\(asset.rawValue)"
                    if asset == .topicIcon, let fileId = ChatLoomDrawnServiceAssets.topic(item)?.info.icon,
                       owner.serviceState.assets?.isAnimated(fileId) == true {
                        values.append(layer("media", rect, source: .string("\(Self.sourcePrefix)\(key):\(fileId)"), key: id))
                    } else {
                        let name = ChatLoomDrawnServiceAssets.name(asset, key: key, item: item)
                        values.append(layer("asset", rect, radius: asset == .photo ? rect.width / 2 : 0, source: .string(name), key: id))
                    }
                case let .walletTransfer(rect):
                    values.append(layer("walletTransfer", rect, source: .string("\(Self.sourcePrefix)\(key):walletTransfer")))
                case .reactions:
                    break
                case let .clip(rect, radius, children, press, appear, clipKey):
                    guard let nested = convert(children) else { return nil }
                    values.append(layer("clip", rect, radius: radius, children: .list(nested), press: press, appear: appear, key: clipKey.isEmpty ? nil : "clip.\(clipKey)"))
                }
            }
            return values
        }
        guard let values = convert(layers) else { return .imagesRejected }
        let value = Value.record(LoomRecord(shape: Self.rowShape, values: [.string(kind.rawValue), .list(values), .bool(true)]))
        let registrations = admitted.registrations
        committed = true
        var registered = ChatLoomTextBubble.Registered(verificationSnapshot: nil, value: value, registrations: registrations,
                                                       cost: cost, links: links, regions: layers.compactMap {
                                                           guard case let .reactions(rect) = $0 else { return nil }
                                                           return (.reactions, rect)
                                                       }, families: families)
        registered.texts = drawnTexts
        ChatLoomDrawnRowActionsState.state(for: owner).serviceRegions[key] = regions
        return .registered(registered)
    }

    enum TextRole {
        case body
        case other
    }

    var interactiveTexts: [(frame: CGRect, layout: ChatDrawnSelectableText, role: TextRole, selectable: Bool)] {
        var result: [(frame: CGRect, layout: ChatDrawnSelectableText, role: TextRole, selectable: Bool)] = []
        func collect(_ layers: [Layer], origin: CGPoint) {
            for layer in layers {
                switch layer {
                case let .text(suffix, layout, point):
                    let frame = CGRect(origin: CGPoint(x: origin.x + point.x, y: origin.y + point.y), size: layout.layoutSize)
                    result.append((frame, layout, suffix == "s" ? .body : .other, false))
                case let .selectableText(suffix, layout, point):
                    let frame = CGRect(origin: CGPoint(x: origin.x + point.x, y: origin.y + point.y), size: layout.layoutSize)
                    result.append((frame, layout, suffix == "s" ? .body : .other, false))
                case let .clip(rect, _, children, _, _, _):
                    collect(children, origin: CGPoint(x: origin.x + rect.minX, y: origin.y + rect.minY))
                default:
                    break
                }
            }
        }
        collect(layers, origin: .zero)
        return result
    }
}

final class ChatLoomDrawnServiceState {
    let images = ChatLoomDrawnServiceImages()
    var assets: ChatLoomDrawnServiceAssets?
    var floating: Set<ObjectIdentifier> = []
}

extension ChatLoomDrawnService {
    static func handles(_ item: HostedRowItem) -> Bool {
        item is ChatHistoryDateSeparator || item is ChatLoomHistoryHeaderItem || item is ChatLoomUnreadRowItem
            || item is ChatHistoryTopicSeparator || item is ChatHistoryServiceRow || item is ChatLoomHistoryUserInfoItem
            || item is ChatCompactEventLogServiceItem
    }

    static func candidate(_ row: HostedRowItem?, key: Int? = nil, owner: ChatLoomDrawnRows?, host: ChatLoomHistoryList? = nil, width: ChatLoomHistoryList.DrawnWidth?,
                          theme: (presentation: TelegramPresentationTheme, identity: Int, filterID: AnyHashable?)?,
                          palette: Int?, eligible: Bool, promoted: Bool) -> ChatLoomDrawnRows.Candidate? {
        guard let row, handles(row), let owner, owner.families.contains(.service), (eligible || row is ChatHistoryServiceRow), !promoted, let width, let theme,
              let palette, theme.identity == palette, let presentation = presentation(of: row) else { return nil }
        guard width.isSettled, row.oldWidth == width.points else { return .staleWidth }
        let filter = presentation.contentFilter
        let filterID: AnyHashable? = filter.isIdentity ? nil : AnyHashable(filter)
        guard presentation.colors == theme.presentation.colors, presentation.fontSize == theme.presentation.fontSize,
              presentation.fonts.family == theme.presentation.fonts.family, filterID == theme.filterID else { return nil }
        let hidden = state(for: owner).floating.contains(ObjectIdentifier(row))
        let made = make(row, width: width.points, hidden: hidden)
        return made.map { .service($0) }
    }

    static func make(_ row: HostedRowItem, width: CGFloat, hidden: Bool = false) -> Self? {
        guard width.isFinite, width > 0, row.oldWidth == width else { return nil }
        let height = ChatLoomHistoryList.height(row)
        switch row {
        case let item as ChatLoomHistoryHeaderItem:
            return header(item, width: width, height: height)
        case let item as ChatLoomUnreadRowItem:
            return unread(item, width: width, height: height)
        case let item as ChatLoomHistoryDateItem:
            return date(item, width: width, height: height, hidden: hidden, counter: nil)
        case let item as ChatLoomHistoryTopicItem:
            return topic(item, width: width, height: height, hidden: hidden)
        case let item as ChatHistoryServiceRow:
            return service(item, width: width)
        case let item as ChatCompactEventLogServiceItem:
            return item.drawn(width: width)
        case let item as ChatHistoryContentFallbackItem:
            return item.drawn()
        default:
            return nil
        }
    }

    @discardableResult
    static func perform(_ region: Region, item: HostedRowItem, local: CGPoint? = nil, morphSource: (() -> NSView?)? = nil) -> Bool {
        switch (region, item) {
        case let (.text, item as ChatCompactEventLogServiceItem):
            guard let local else { return false }
            return item.openLink(at: local)
        case let (.commonGroups, item as ChatLoomHistoryUserInfoItem):
            item.openCommonGroups()
        case let (.topic, item as ChatHistoryTopicSeparator):
            guard case let .topicSeparator(_, type, _, _) = item.entry else { return false }
            item.interaction?.updateChatLocationThread(type.threadId)
        case let (.datePill, item as ChatHistoryDateSeparator):
            ChatLoomDrawnRowActions.openDate(item)
        case let (.logAvatar, item as ChatCompactEventLogServiceItem):
            item.openAuthor()
        case let (.updateApp, item as ChatCompactUnsupportedItem):
            item.updateApp()
        default:
            return false
        }
        return true
    }

    static func state(for owner: ChatLoomDrawnRows) -> ChatLoomDrawnServiceState {
        owner.serviceState
    }

    static func regions(for item: HostedRowItem, width: CGFloat) -> [(region: Region, frame: CGRect)] {
        make(item, width: width)?.regions ?? []
    }

    static func mediaControl(owner: ChatLoomDrawnRows, source: String, size: NSSize) -> LoomNativeControl? {
        guard source.hasPrefix(sourcePrefix) else { return nil }
        let rest = source.dropFirst(sourcePrefix.count)
        guard let colon = rest.firstIndex(of: ":"), let key = Int(rest[..<colon]),
              owner.registration(for: key)?.families.contains(.service) == true,
              let row = owner.rowItem?(key) else { return nil }
        let token = rest[rest.index(after: colon)...]
        if token == "walletTransfer", #available(macOS 10.15, *),
           let item = row as? ChatLoomHistoryServiceItem, let data = item.walletTransferData {
            return ChatLoomWalletTransferControl(owner: owner, key: key, item: item, data: data, size: size)
        }
        guard let fileId = Int64(token), let item = row as? any ChatHistoryTopicSeparator, let context = item.context else { return nil }
        let color = item.color
        let view = InlineStickerView(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                     emoji: .init(fileId: fileId, file: nil, emoji: ""), size: size,
                                     getColors: { $0.isCustomTemplateEmoji ? [.init(keyPath: "", color: color)] : [] },
                                     playPolicy: .framesCount(1))
        return ChatLoomDrawnTopicEmojiControl(view)
    }
}

extension ChatLoomDrawnRows {
    func acceptsService(_ row: ChatLoomDrawnService) -> Bool {
        (!row.requiresEnabledFamilies || families.isSuperset(of: row.families)) && (!row.families.contains(.reactions) || rowItem != nil)
    }
}

extension ChatLoomHistoryList {
    func syncDrawnStickRows(floating: Set<ObjectIdentifier>) {
        guard let owner = drawnRows else { return }
        let state = ChatLoomDrawnService.state(for: owner)
        guard state.floating != floating else { return }
        let changed = state.floating.symmetricDifference(floating)
        state.floating = floating
        var keys = Set<Int>()
        for key in owner.realizedKeyView {
            if let item = item(for: key), changed.contains(ObjectIdentifier(item)) { keys.insert(key) }
        }
        if !keys.isEmpty { republishDrawn(keys: keys) }
    }

    func showsDrawnStick(_ item: HostedRowItem) -> Bool {
        guard let owner = drawnRows else { return false }
        return !ChatLoomDrawnService.state(for: owner).floating.contains(ObjectIdentifier(item))
    }
}

final class ChatLoomDrawnServiceImages {
    private struct Owner: Hashable {
        let key: Int
        let revision: Int
    }

    private struct Entry {
        let image: CGImage
        var owners: Set<Owner>
    }

    private static let stores = NSMapTable<NSString, ChatLoomDrawnServiceImages>.strongToWeakObjects()

    static func image(_ name: String) -> CGImage? {
        guard name.hasPrefix("chatservice."), let end = name.lastIndex(of: ".") else { return nil }
        return stores.object(forKey: String(name[..<end]) as NSString)?.entries[name]?.image
    }

    private let prefix = "chatservice.\(UUID().uuidString)"
    private var entries: [String: Entry] = [:]
    private var names: [ObjectIdentifier: String] = [:]
    private var next = 0
    private var threshold = 64

    init() {
        Self.stores.setObject(self, forKey: prefix as NSString)
    }

    var count: Int { entries.count }

    func admit(_ image: CGImage, key: Int, revision: Int) -> String? {
        let owner = Owner(key: key, revision: revision)
        if let name = names[ObjectIdentifier(image)], var entry = entries[name], entry.image === image {
            entry.owners.insert(owner)
            entries[name] = entry
            return name
        }
        next += 1
        let name = "\(prefix).\(next)"
        entries[name] = Entry(image: image, owners: [owner])
        names[ObjectIdentifier(image)] = name
        return name
    }

    func sweep(alive: (Int, Int) -> Bool) {
        guard entries.count > threshold else { return }
        for (name, entry) in entries {
            let owners = entry.owners.filter { alive($0.key, $0.revision) }
            if owners.isEmpty {
                entries[name] = nil
                names[ObjectIdentifier(entry.image)] = nil
            } else if owners.count != entry.owners.count {
                entries[name] = Entry(image: entry.image, owners: owners)
            }
        }
        threshold = max(64, entries.count * 2)
    }

    private struct LineKey: Hashable {
        let width: CGFloat
        let color: UInt32
        let scale: CGFloat
        let height: CGFloat
    }

    private static var lines: [LineKey: CGImage] = [:]
    private static var chevrons: [UInt32: CGImage] = [:]

    static func dashedLine(width: CGFloat, color: NSColor) -> CGImage? {
        guard width.isFinite, width > 0, width <= 8192 else { return nil }
        let height = ChatHistoryMetrics.current.topicLineHeight
        let key = LineKey(width: width, color: color.argb, scale: System.backingScale, height: height)
        if let image = lines[key] { return image }
        let image = generateImage(NSMakeSize(width, height), contextGenerator: { size, ctx in
            ctx.clear(CGRect(origin: .zero, size: size))
            ctx.setStrokeColor(color.cgColor)
            ctx.setLineWidth(1.0)
            ctx.setLineCap(.round)
            ctx.setLineDash(phase: 0, lengths: [4.0, 2.0])
            ctx.move(to: CGPoint(x: 0, y: size.height / 2))
            ctx.addLine(to: CGPoint(x: size.width, y: size.height / 2))
            ctx.strokePath()
        })
        guard let image else { return nil }
        if lines.count >= 32 { lines.removeAll() }
        lines[key] = image
        return image
    }

    private static var newThreadPhotos: [UInt32: CGImage] = [:]
    private static var newThreadChevrons: [UInt32: CGImage] = [:]

    static func newThreadPhoto(color: NSColor) -> CGImage? {
        let key = color.argb
        if let image = newThreadPhotos[key] { return image }
        let image = generateImage(NSMakeSize(80, 80), contextGenerator: { size, ctx in
            ctx.clear(size.bounds)
            let icon = TelegramThemeHooks.shared.image(.iconNewThreadLarge).precomposed(color)
            ctx.setFillColor(color.withAlphaComponent(0.1).cgColor)
            ctx.fillEllipse(in: size.bounds)
            ctx.draw(icon, in: size.bounds.focus(icon.backingSize))
        })
        guard let image else { return nil }
        if newThreadPhotos.count >= 8 { newThreadPhotos.removeAll() }
        newThreadPhotos[key] = image
        return image
    }

    static func newThreadChevron(color: NSColor) -> CGImage {
        let key = color.argb
        if let image = newThreadChevrons[key] { return image }
        let image = TelegramThemeHooks.shared.image(.iconSmallChevronDown).precomposed(color)
        if newThreadChevrons.count >= 8 { newThreadChevrons.removeAll() }
        newThreadChevrons[key] = image
        return image
    }

    static func chevron(color: NSColor) -> CGImage {
        let key = color.argb
        if let image = chevrons[key] { return image }
        let image = TelegramThemeHooks.shared.image(.iconAffiliateChevron).precomposed(color.withAlphaComponent(0.6), zoom: 0.8)
        if chevrons.count >= 16 { chevrons.removeAll() }
        chevrons[key] = image
        return image
    }
}

private final class ChatLoomDrawnTopicEmojiControl: LoomNativeControl {
    let view: NSView

    init(_ view: InlineStickerView) {
        self.view = view
        view.isEventLess = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

final class ChatLoomDrawnServiceAssets: LoomImageSource {
    private static let prefix = "chatserviceimage:"
    private weak var owner: ChatLoomDrawnRows?
    private let fallback: LoomImageSource?
    private var animatedTopics = Set<Int64>()
    private lazy var photos = LoomMediaImages(itemForKey: { [weak self] key in
        guard let row = self?.row(key) as? ChatCompactEventLogServiceItem, let image = row.image else { return nil }
        return LoomMediaImages.Item(media: image, dimensions: nil, signal: { [weak row] scale in row?.photoSignal(scale: scale) ?? .complete() })
    })

    init(owner: ChatLoomDrawnRows, fallback: LoomImageSource?) {
        self.owner = owner
        self.fallback = fallback
    }

    func isAnimated(_ id: Int64) -> Bool { animatedTopics.contains(id) }

    static func topic(_ row: HostedRowItem?) -> (id: Int64, info: Message.AssociatedThreadInfo)? {
        guard let row = row as? any ChatHistoryTopicSeparator, case let .topicSeparator(_, .topic(id, info), _, _) = row.entry else { return nil }
        return (id, info)
    }

    private static func avatar(_ row: HostedRowItem?) -> (Peer, Account, NSFont)? {
        if let row = row as? ChatCompactEventLogServiceItem, let peer = row.block?.peer {
            return (peer, row.context.account, .avatar(.short))
        }
        if let row = row as? any ChatHistoryTopicSeparator, let context = row.context,
           case let .topicSeparator(_, .peer(peer), _, _) = row.entry {
            return (peer._asPeer(), context.account, .avatar(10))
        }
        return nil
    }

    static func name(_ asset: ChatLoomDrawnService.Asset, key: Int, item: HostedRowItem?) -> String {
        let identity: String
        switch asset {
        case .photo:
            identity = (item as? ChatCompactEventLogServiceItem)?.image?.representations.last?.resource.id.stringRepresentation ?? ""
        case .topicAvatar, .logAvatar:
            if let (peer, _, _) = avatar(item) {
                let photo = peer.smallProfileImage?.resource.id.stringRepresentation ?? ""
                identity = "\(peer.id.toInt64()):\(photo):\(String(describing: peer.namePeerColor)):\(TelegramUtilsHooks.shared.peerLetters(peer))"
            } else {
                identity = ""
            }
        case .topicIcon:
            if let topic = topic(item), let row = item as? any ChatHistoryTopicSeparator {
                identity = "\(topic.id):\(topic.info.icon ?? 0):\(topic.info.iconColor):\(topic.info.title.prefix(1)):\(row.color.argb)"
            } else {
                identity = ""
            }
        }
        return "\(prefix)\(asset.rawValue):\(key):\(identity)"
    }

    private func row(_ token: String) -> HostedRowItem? {
        guard let key = token.split(separator: ":", maxSplits: 1).first.flatMap({ Int($0) }) else { return nil }
        return owner?.rowItem?(key)
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(Self.prefix) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        if name.hasPrefix(Self.prefix) { return name.hasPrefix(Self.prefix + "photo:") }
        return fallback?.appliesTransforms(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        loadImage(name, size: size, scale: scale, options: LoomImageOptions(), update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else {
            return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update)
        }
        let token = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 1)
        guard token.count == 2, let asset = ChatLoomDrawnService.Asset(rawValue: String(token[0])),
              let row = row(String(token[1])) else { return nil }
        switch asset {
        case .photo:
            return photos.loadImage(LoomMediaImages.name(String(token[1])), size: size, scale: scale, options: options, update: update)
        case .topicAvatar, .logAvatar:
            guard let (peer, account, font) = Self.avatar(row) else { return nil }
            let load = (ChatLoomDrawnRichImages.signal(peer, account: account, size: size, scale: scale, font: font)
                |> deliverOnMainQueue).start(next: { image, animated in update(image, animated) })
            return LoomImageRequest { load.dispose() }
        case .topicIcon:
            guard let topic = Self.topic(row), let item = row as? any ChatHistoryTopicSeparator, let context = item.context else { return nil }
            let color = item.color
            if let id = topic.info.icon, id != 0 {
                let files = context.inlinePacksContext.load(fileId: id) |> filter { $0 != nil } |> take(1)
                let signal = files |> mapToSignal { [weak self, weak row] file -> Signal<CGImage?, NoError> in
                    guard let file else { return .complete() }
                    if file.isAnimatedSticker || file.isVideoSticker || file.isWebm {
                        guard let self, let row else { return .complete() }
                        if self.animatedTopics.count >= 256 { self.animatedTopics.removeAll(keepingCapacity: true) }
                        self.animatedTopics.insert(id)
                        DispatchQueue.main.async { [weak row] in
                            if let row { ChatLoomDrawnRichTextRefresh.invalidate(row) }
                        }
                        return .complete()
                    }
                    return ChatLoomDrawnWebpageMedia.emojiImage(file, account: context.account, size: size, scale: scale, textColor: color)
                }
                let load = (signal |> deliverOnMainQueue).start(next: { update($0, false) })
                return LoomImageRequest { load.dispose() }
            }
            let file = ChatInterfaceHooks.shared.makeTopicIconFile(topic.info.title, topic.info.iconColor, topic.id == 1)
            if let resource = file.resource as? LocalBundleResource {
                update(NSImage(named: resource.name)?.precomposed(resource.color, scale: scale), false)
                return nil
            }
            guard let resource = file.resource as? ForumTopicIconResource else { return nil }
            let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: size, boundingSize: size, intrinsicInsets: NSEdgeInsets(), scale: scale)
            let signal = makeTopicIcon(resource.title, bgColors: resource.bgColors, strokeColors: resource.strokeColors)
                |> map { $0.execute(arguments, $0.data)?.generateImage() }
            let load = (signal |> deliverOnMainQueue).start(next: { update($0, false) })
            return LoomImageRequest { load.dispose() }
        }
    }
}

extension ChatLoomDrawnService {
    var drawnTexts: [ChatLoomDrawnText] {
        interactiveTexts.map { text in
            ChatLoomDrawnText(frame: text.frame, layout: text.layout, role: text.role == .body ? .body : .other, selectable: text.selectable)
        }
    }
}
