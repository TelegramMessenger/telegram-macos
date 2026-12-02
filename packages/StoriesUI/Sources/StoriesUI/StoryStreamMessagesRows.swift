import Cocoa
import CoreText
import TelegramCallsCore
import TGUIKit
import TelegramMedia
import SwiftSignalKit
import TelegramCore
import Postbox
import AvatarUI
import ChatUI
import LocalAnimations
import Localization
import ShortPeerRow
import StarsUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import EmojiReplacements
import Strings
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomUI

private let storyStreamCrownSize: CGSize = TelegramThemeHooks.shared.image(.iconLiveStreamTopCrown).precomposed(NSColor.white.withAlphaComponent(0.7)).backingSize
private let storyStreamLiveBadgeSize: CGSize = StoriesHooks.shared.generateLiveStreamBadge(7, nil).backingSize

final class StoryStreamRow {
    let id: String
    let message: GroupCallMessagesContext.Message
    let position: Int32?
    let height: CGFloat
    let isAdmin: Bool
    let copyText: NSAttributedString
    fileprivate let fields: [String: Value]
    fileprivate let hostIds: [String]
    fileprivate let stickerNames: [String]
    private var cached: (insert: StoryStreamInsertLedger.Entry, flash: Double, value: Value)?

    fileprivate init(id: String, message: GroupCallMessagesContext.Message, position: Int32?, height: CGFloat, isAdmin: Bool, copyText: NSAttributedString, fields: [String: Value], hostIds: [String], stickerNames: [String]) {
        self.id = id
        self.message = message
        self.position = position
        self.height = height
        self.isAdmin = isAdmin
        self.copyText = copyText
        self.fields = fields
        self.hostIds = hostIds
        self.stickerNames = stickerNames
    }

    func matches(_ planned: StoryStreamPlan.Row) -> Bool {
        message == planned.message && position == planned.position
    }

    func value(insert: StoryStreamInsertLedger.Entry, flash: Double) -> Value {
        if let cached, cached.insert == insert, cached.flash == flash {
            return cached.value
        }
        var record = fields
        record["ins"] = .bool(insert.animates)
        record["d"] = .double(insert.delay)
        record["t0"] = .double(insert.began)
        record["flash"] = .double(flash)
        let value: Value = .record(LoomRecord(record))
        cached = (insert, flash, value)
        return value
    }
}

final class StoryStreamFixedRow {
    let id: String
    let message: GroupCallMessagesContext.Message
    let width: CGFloat
    fileprivate let fields: [String: Value]
    fileprivate let hostIds: [String]
    private var cached: (insert: StoryStreamInsertLedger.Entry, value: Value)?

    fileprivate init(id: String, message: GroupCallMessagesContext.Message, width: CGFloat, fields: [String: Value], hostIds: [String]) {
        self.id = id
        self.message = message
        self.width = width
        self.fields = fields
        self.hostIds = hostIds
    }

    func record(insert: StoryStreamInsertLedger.Entry) -> Value {
        if let cached, cached.insert == insert {
            return cached.value
        }
        var record = fields
        record["ins"] = .bool(insert.animates)
        record["it0"] = .double(insert.began)
        let value: Value = .record(LoomRecord(record))
        cached = (insert, value)
        return value
    }

    func matches(_ candidate: GroupCallMessagesContext.Message) -> Bool {
        message == candidate
    }
}

final class StoryStreamRowFactory {
    static let bodyWidth: CGFloat = 200

    private let context: any AccountContextProtocol
    private let registry: LoomHostText
    private let images: StoryStreamImages
    private let adminCoin: () -> Bool

    init(context: any AccountContextProtocol, registry: LoomHostText, images: StoryStreamImages, adminCoin: @escaping () -> Bool) {
        self.context = context
        self.registry = registry
        self.images = images
        self.adminCoin = adminCoin
    }

    private func spans(_ id: String, _ layout: LoomHostTextLayout, hostIds: inout [String]) -> Value {
        let generation = registry.register(id, layout.withFixedColors())
        hostIds.append(id)
        let span: Value = .record(LoomRecord(["text": .string(layout.string as String), "host": .string(id), "gen": .int(Int(generation))]))
        return .list([span])
    }

    private func textItem(_ key: String, rowId: String, layout: LoomHostTextLayout?, at point: CGPoint, glow: Bool, hostIds: inout [String]) -> Value? {
        guard let layout else {
            return nil
        }
        let record: [String: Value] = [
            "id": .string(key),
            "s": spans(rowId + ":" + key, layout, hostIds: &hostIds),
            "x": .double(Double(point.x)),
            "y": .double(Double(point.y)),
            "glow": .bool(glow),
        ]
        return .record(LoomRecord(record))
    }

    private func iconItem(_ key: String, name: String, frame: CGRect) -> Value {
        let record: [String: Value] = [
            "id": .string(key),
            "n": .string(name),
            "x": .double(Double(frame.minX)),
            "y": .double(Double(frame.minY)),
            "w": .double(Double(frame.width)),
            "h": .double(Double(frame.height)),
        ]
        return .record(LoomRecord(record))
    }

    private func peerName(_ message: GroupCallMessagesContext.Message) -> String {
        message.author?._asPeer().compactDisplayTitle ?? ""
    }

    private func avatar(_ message: GroupCallMessagesContext.Message, at point: CGPoint) -> Value {
        var name = ""
        var label = ""
        if let author = message.author {
            let peer = author._asPeer()
            name = LoomPeerAvatars.name(peer.id)
            label = L.voiceOver.commonPhotoOf(peer.displayTitle)
        }
        let record: [String: Value] = [
            "n": .string(name),
            "x": .double(Double(point.x)),
            "y": .double(Double(point.y)),
            "label": .string(label),
        ]
        return .record(LoomRecord(record))
    }

    func makeRow(_ planned: StoryStreamPlan.Row, preview: Bool = false) -> StoryStreamRow {
        let message = planned.message
        let rowId = planned.id
        let position = planned.position
        let paidStars = message.paidStars
        let isAdmin = message.isFromAdmin && paidStars == nil && adminCoin()

        let entities = message.entities
        let text = message.text.isEmpty ? " " : message.text.fullTrimmed.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
        let amountText: StoryStreamStarsText? = message.text.isEmpty ? paidStars.flatMap { StoryStreamStarsText(amount: $0, style: .amount) } : nil
        let badgeText: StoryStreamStarsText? = message.text.isEmpty ? nil : paidStars.flatMap { StoryStreamStarsText(amount: $0, style: .badge) }
        let adminText: StoryStreamCaption? = isAdmin ? StoryStreamCaption(.initialize(string: L.story.liveStreamMessageAdmin, color: darkAppearance.colors.grayText, font: .normal(.small))) : nil
        let positionText: StoryStreamCaption? = position.map { StoryStreamCaption(.initialize(string: "\($0)", color: .black, font: .normal(10))) }

        let attributed = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: text, message: nil, context: context, fontSize: 13, openInfo: { _, _, _, _ in }, textColor: darkAppearance.colors.text, linkColor: darkAppearance.colors.accent, isDark: true, bubbled: false)
        let textAttr = attributed.mutableCopy() as! NSMutableAttributedString
        let noMedia: [MediaId: Media] = [:]
        InlineStickerItem.apply(to: textAttr, associatedMedia: noMedia, entities: entities, isPremium: true, playPolicy: .onceEnd)
        textAttr.fixUndefinedEmojies()

        let title = peerName(message).prefixWithDots(20, mode: .middle)
        let nameAttr = NSAttributedString.initialize(string: (position != nil ? "     " : "") + title, color: darkAppearance.colors.text, font: .medium(.text))
        let name = StoryStreamCaption(nameAttr)
        let cutout = CGSize(width: name.size.width + 5, height: 20)

        var stickerNames: [String] = []
        let images = self.images
        let body = StoryStreamBodyText(text: textAttr, width: Self.bodyWidth, cutout: isAdmin ? nil : cutout, emojiIdentifier: { index, item, color in
            guard case let .attribute(emoji) = item.source else {
                return nil
            }
            let identifier = images.putSticker("\(rowId):\(index):\(emoji.fileId):\(StoryStreamHex.argb(color))", item: item, color: color)
            stickerNames.append(identifier)
            return identifier
        })

        let amountChipInset = StoryStreamStarsText.Style.amount.inset
        var input = StoryStreamBubbleMetrics.Input(body: body?.layout.size ?? .zero, bodyLineCount: body?.layout.lines.count ?? 0, name: name.size, isAdmin: isAdmin, live: nil, adminText: nil, amount: nil, badge: nil, position: nil)
        if isAdmin {
            input.live = storyStreamLiveBadgeSize
            input.adminText = adminText?.size
        }
        if let amountText {
            input.amount = CGSize(width: amountText.layout.size.width + amountChipInset.width * 2, height: amountText.layout.size.height + amountChipInset.height * 2)
        }
        input.badge = badgeText?.layout.size
        input.position = positionText == nil ? nil : storyStreamCrownSize
        let metrics = StoryStreamBubbleMetrics(input)

        var hostIds: [String] = []
        let glow = !isAdmin && paidStars == nil
        var texts: [Value] = []
        if let item = textItem("name", rowId: rowId, layout: name.layout, at: metrics.name, glow: glow, hostIds: &hostIds) {
            texts.append(item)
        }
        if let body, let item = textItem("body", rowId: rowId, layout: body.layout, at: metrics.body, glow: glow, hostIds: &hostIds) {
            texts.append(item)
        }

        var chips: [Value] = []
        var icons: [Value] = []
        var labels: [Value] = []
        if let amountText, let origin = metrics.amount {
            let size = input.amount ?? .zero
            let chip: [String: Value] = [
                "id": .string("amount"),
                "x": .double(Double(origin.x)), "y": .double(Double(origin.y)),
                "w": .double(Double(size.width)), "h": .double(Double(size.height)),
                "r": .double(Double(size.height / 2)),
            ]
            chips.append(.record(LoomRecord(chip)))
            let labelOrigin = CGPoint(x: origin.x + amountChipInset.width, y: origin.y + amountChipInset.height)
            if let item = textItem("amount", rowId: rowId, layout: amountText.layout, at: labelOrigin, glow: false, hostIds: &hostIds) {
                labels.append(item)
            }
            icons.append(iconItem("amountStar", name: StoryStreamImages.starName(amountText.style.color), frame: amountText.iconFrame.offsetBy(dx: labelOrigin.x, dy: labelOrigin.y)))
        }
        if let badgeText, let origin = metrics.badge {
            if let item = textItem("badge", rowId: rowId, layout: badgeText.layout, at: origin, glow: false, hostIds: &hostIds) {
                labels.append(item)
            }
            icons.append(iconItem("badgeStar", name: StoryStreamImages.starName(badgeText.style.color), frame: badgeText.iconFrame.offsetBy(dx: origin.x, dy: origin.y)))
        }
        if let live = metrics.live {
            icons.append(iconItem("live", name: StoryStreamImages.liveName, frame: CGRect(origin: live, size: storyStreamLiveBadgeSize)))
        }
        if let adminText, let origin = metrics.adminText, let item = textItem("admin", rowId: rowId, layout: adminText.layout, at: origin, glow: false, hostIds: &hostIds) {
            labels.append(item)
        }
        if let positionText, let origin = metrics.position {
            icons.append(iconItem("crown", name: StoryStreamImages.crownName, frame: CGRect(origin: origin, size: storyStreamCrownSize)))
            let labelOrigin = CGPoint(x: origin.x + ((storyStreamCrownSize.width - positionText.size.width) / 2).rounded(), y: origin.y + ((storyStreamCrownSize.height - positionText.size.height) / 2).rounded())
            if let item = textItem("position", rowId: rowId, layout: positionText.layout, at: labelOrigin, glow: false, hostIds: &hostIds) {
                labels.append(item)
            }
        }

        var accessibilityParts: [String] = []
        if !message.text.isEmpty {
            accessibilityParts.append(message.text)
        }
        if let paidStars {
            accessibilityParts.append("\(paidStars) " + L.voiceOver.commonStars)
        }

        let background = paidStars.map { StoryStreamHex.rgba(getStarAmountColorMapping(value: $0), alpha: preview ? 1 : 0.6) } ?? ""
        let fields: [String: Value] = [
            "id": .string(rowId),
            "kind": .string("message"),
            "h": .double(Double(metrics.rowHeight)),
            "bw": .double(Double(metrics.bubble.width)),
            "bh": .double(Double(metrics.bubble.height)),
            "bg": .string(background),
            "blur": .bool(isAdmin),
            "spark": .bool(paidStars != nil),
            "av": avatar(message, at: metrics.avatar),
            "texts": .list(texts),
            "chips": .list(chips),
            "icons": .list(icons),
            "labels": .list(labels),
            "label": .string(peerName(message)),
            "value": .string(accessibilityParts.joined(separator: "\n")),
        ]
        return StoryStreamRow(id: rowId, message: message, position: position, height: metrics.rowHeight, isAdmin: isAdmin, copyText: body?.text ?? NSAttributedString(attributedString: textAttr), fields: fields, hostIds: hostIds, stickerNames: stickerNames)
    }

    func makeFixed(_ message: GroupCallMessagesContext.Message, now: Int32) -> StoryStreamFixedRow? {
        guard let paidStars = message.paidStars else {
            return nil
        }
        let rowId = StoryStreamPlan.fixedId(message)
        let title = peerName(message).prefixWithDots(30)
        let name = StoryStreamCaption(.initialize(string: title, color: darkAppearance.colors.text, font: .medium(.text)))
        let metrics = StoryStreamFixedMetrics(name: name.size)
        let color = getStarAmountColorMapping(value: paidStars)
        let progress = StoryStreamFixedMetrics.progress(date: message.date, lifetime: message.lifetime, now: now)
        let isLive = message.id.space == .remote
        let width = floorToScreenPixels(System.backingScale, metrics.containerWidth * CGFloat(progress.value))

        var hostIds: [String] = []
        var texts: [Value] = []
        if let item = textItem("name", rowId: rowId, layout: name.layout, at: metrics.name, glow: false, hostIds: &hostIds) {
            texts.append(item)
        }
        let record: [String: Value] = [
            "id": .string(rowId),
            "w": .double(Double(metrics.rowWidth)),
            "cw": .double(Double(metrics.containerWidth)),
            "pw": .double(Double(width)),
            "live": .bool(isLive),
            "t0": .double(CACurrentMediaTime()),
            "remain": .double(progress.remaining),
            "color": .string(StoryStreamHex.rgba(color, alpha: 1)),
            "tint": .string(StoryStreamHex.rgba(color, alpha: 0.2)),
            "members": .string(StoryStreamHex.rgba(GroupCallTheme.membersColor, alpha: 0.5)),
            "av": avatar(message, at: metrics.avatar),
            "texts": .list(texts),
            "label": .string(peerName(message)),
            "value": .string("\(paidStars) " + L.voiceOver.commonStars),
        ]
        return StoryStreamFixedRow(id: rowId, message: message, width: metrics.rowWidth, fields: record, hostIds: hostIds)
    }

    func release(_ row: StoryStreamRow) {
        for id in row.hostIds {
            registry.unregister(id)
        }
        images.removeStickers(row.stickerNames)
    }

    func release(_ row: StoryStreamFixedRow) {
        for id in row.hostIds {
            registry.unregister(id)
        }
    }
}
