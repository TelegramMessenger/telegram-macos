import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import Localization
import TelegramContext
import InlineStickers
import TelegramUtils
import TelegramMedia
import LocalAnimations
import InputView
import InlineStickerLayer
import AvatarUI
import UniqueGiftBackground
import LoomCore
import LoomUI

public final class GiftCardsLoom {
    private struct Card {
        let file: TelegramMediaFile?
        let peer: EnginePeer?
        let badge: GiftOptionsRowItem.Option.Badge?
        let paid: Bool
        let usesGlass: Bool
        let crafting: Bool

        init(option: GiftOptionsRowItem.Option, usesGlass: Bool, crafting: Bool) {
            self.file = option.file
            self.peer = option.peer
            self.badge = option.badge
            self.paid = option.nativePayment != nil
            self.usesGlass = usesGlass
            self.crafting = crafting
        }
    }

    private struct PillText {
        let attributed: NSAttributedString
        let marker: String?
        let id: String
        let spans: Value
        let size: CGSize
    }

    private struct PillKey: Hashable {
        let card: String
        let alternate: Bool
    }

    private weak var context: (any AccountContextProtocol)?
    private var cards: [String: Card] = [:]
    public let hostTextRegistry = LoomHostText(limit: .max, costLimit: .max, keepsTextForRegistration: true)
    private var pillText: [PillKey: PillText] = [:]
    private var previousPillText: [PillKey: PillText] = [:]
    private var nextPillTextID = 0
    private let records = GiftRecordCache()
    private let fallback: LoomImageSource?
    private let backdrops: UniqueGiftLoomImages

    private static let cardRecordShape = LoomShape.of(sorted: [
        "avatar", "backdrop", "backdropCenter", "clip", "dark", "giftId", "glass", "height", "id",
        "invisible", "key", "label", "locked", "market", "patternOnly", "payment", "pinned",
        "premiumBorder", "price", "priceBadge", "ribbon", "starsLine", "sticker", "surface", "text",
        "tint", "toggle", "ton", "value",
    ])
    private static let ribbonShape = LoomShape.of(sorted: ["art", "glass", "outline", "text"])
    private static let tonShape = LoomShape.of(sorted: ["blur", "fill", "glass"])

    public init(context: any AccountContextProtocol, fallback: LoomImageSource? = nil) {
        self.context = context
        self.fallback = fallback
        self.backdrops = UniqueGiftLoomImages(context: context, fallback: fallback)
    }

    public func reset() {
        cards = [:]
        for text in previousPillText.values {
            hostTextRegistry.unregister(text.id)
        }
        previousPillText = pillText
        pillText.removeAll(keepingCapacity: true)
        records.removeAll()
    }

    public func record<Input: Equatable>(key: String, input: Input, build: () -> Value) -> Value {
        records.value(key, input: input, environment: GiftRecordCache.Environment(theme: theme, language: appCurrentLanguage, liquidGlass: System.liquidGlass), build: build)
    }

    public func keep(_ keys: Set<String>) {
        records.keep(keys)
        if cards.keys.contains(where: { !keys.contains($0) }) {
            cards = cards.filter { keys.contains($0.key) }
        }
        for key in Array(pillText.keys) where !keys.contains(key.card) {
            if let removed = pillText.removeValue(forKey: key) {
                hostTextRegistry.unregister(removed.id)
            }
        }
        for key in Array(previousPillText.keys) where !keys.contains(key.card) {
            if let removed = previousPillText.removeValue(forKey: key) {
                hostTextRegistry.unregister(removed.id)
            }
        }
    }

    public func record(_ option: GiftOptionsRowItem.Option, key: String, catalog: Bool = false, surface: NSColor? = nil, backdropCenter centerOverride: CGFloat? = nil) -> Value {
        let backdrop = option.gift.flatMap(UniqueGiftBackgroundContent.init(gift:))
        let solidCollectible = backdrop != nil && !option.profileGrid && !catalog
        let solidFill = solidCollectible ? option.badge.flatMap { badge in badge.colors.last?.mixedWith(badge.colors[0], alpha: 0.8) } : nil
        let surfaceColor = surface ?? theme.colors.background
        let usesGlass = System.liquidGlass && !solidCollectible
        cards[key] = Card(option: option, usesGlass: usesGlass, crafting: false)

        let priceValue = price(option, key: key, catalog: catalog, usesGlass: usesGlass, solidFill: solidFill)
        let starsLine = option.starsPrice.map { source in
            guard let layout = option.starsPriceLayout else { return Self.spans(source) }
            return priceLabel(source, marker: layout.emojis.first?.id, key: key, alternate: true, measured: layout)?.spans ?? Self.spans(source)
        } ?? .null
        let tint = backdrop?.colors.cardGlassTint
        let priceBadgeValue = option.priceBadge.map { badge -> Value in
            let label = priceLabel(badge, marker: Self.starID(.white), key: key)
            return .record([
                "glass": .bool(usesGlass && catalog),
                "spans": label?.spans ?? Self.spans(badge),
                "textWidth": label.map { .double($0.size.width) } ?? .null,
                "textHeight": label.map { .double($0.size.height) } ?? .null,
            ])
        } ?? .null
        let ribbonValue: Value = option.badge.map { badge in
            .record(LoomRecord(shape: Self.ribbonShape, values: [
                .string("giftRibbon:" + key),
                .bool(usesGlass),
                .bool(badge.outline && !usesGlass),
                .string("giftLettering:" + key),
            ]))
        } ?? .null
        let patternOnly = usesGlass && option.profileGrid
        let center = centerOverride ?? backdropCenter(option, catalog: catalog, patternOnly: patternOnly, pillHeight: priceValue.height)
        let backdropHeight = patternOnly ? option.height : option.height - 2
        let tonValue: Value
        if option.nativeProfileGift?.gift.unique?.resellForTonOnly == true || option.nativeStarUniqueGift?.resellForTonOnly == true {
            let glass = usesGlass && (catalog || option.nativeStarUniqueGift != nil)
            tonValue = .record(LoomRecord(shape: Self.tonShape, values: [.bool(!glass && solidFill == nil), .string(solidFill.map(Self.hex) ?? ""), .bool(glass)]))
        } else {
            tonValue = .null
        }
        let premiumSelection = (option.gift?.generic?.flags.contains(.requiresPremium) == true || option.gift?.generic?.isAuction == true) && option.nativeStarGift != nil && option.badge != nil && option.nativeStarGift?.native.generic?.soldOut == nil
        return .record(LoomRecord(shape: Self.cardRecordShape, values: [
            .string(option.peer != nil ? "giftAvatar:" + key : ""),
            .string(backdrop.map { backdrops.backdrop($0, style: .item(giftCenterY: center > 0 ? center : backdropHeight / 2, cornerRadius: 16, patternOnly: patternOnly)) } ?? ""),
            .double(Double(center)),
            .bool(!usesGlass && option.badge == nil),
            .bool(surface != nil ? true : theme.colors.isDark),
            .string(option.gift.map { String($0.id) } ?? key),
            .bool(usesGlass),
            .int(Int(option.height)),
            .string("gift." + key),
            .bool(option.invisible),
            .string(key),
            .string(option.accessibilityTitle),
            .bool(option.limitDatePurchase != nil),
            .bool(option.nativeStarUniqueGift != nil),
            .bool(patternOnly),
            .bool(option.nativePayment != nil),
            .bool(option.pinned),
            .string(premiumSelection ? option.badge.map { Self.hex($0.colors[0]) } ?? "" : ""),
            priceValue.record,
            priceBadgeValue,
            ribbonValue,
            starsLine,
            .string(option.file != nil ? "giftSticker:" + key : ""),
            .string(Self.hex(option.profileGrid && backdrop != nil ? theme.colors.background : surfaceColor)),
            option.text.map { Self.spans($0) } ?? .null,
            .string(Self.hex((catalog ? tint?.withAlphaComponent(0.65) : tint) ?? surfaceColor.withAlphaComponent(0.5))),
            option.toggleSelect.map { .bool($0) } ?? .null,
            tonValue,
            .string(option.accessibilityStatus(selected: false) ?? ""),
        ]))
    }

    func craftingRecord(_ gift: StarGift.UniqueGift, file: TelegramMediaFile, key: String, unlockAt: Int32?) -> Value {
        let badge = GiftOptionsRowItem.Option.Badge(text: "#\(gift.number)", colors: gift.backdrop?.last.map(GiftRibbonPalette.collectible(outer:)) ?? GiftRibbonPalette.blue(isDark: theme.colors.isDark), textColor: .white, outline: false)
        let option = GiftOptionsRowItem.Option(file: file, image: nil, colors: [], text: nil, type: .none, badge: badge, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: nil, priceBadge: nil)
        let backdrop = UniqueGiftBackgroundContent(gift: .unique(gift))
        let usesGlass = System.liquidGlass
        cards[key] = Card(option: option, usesGlass: usesGlass, crafting: true)
        return .record([
            "id": .string(key),
            "label": .string("\(gift.title) #\(gift.number)"),
            "unlockAt": .int(Int(unlockAt ?? 0)),
            "chance": .int(Int((gift.craftChancePermille ?? 0) / 10)),
            "sticker": .string("giftSticker:" + key),
            "backdrop": .string(backdrop.map { backdrops.backdrop($0, style: .item(giftCenterY: 44, cornerRadius: 10)) } ?? ""),
            "tint": .string(usesGlass ? backdrop.map { Self.hex($0.colors.cardGlassTint) } ?? "" : ""),
            "ribbonArt": .string("giftRibbon:" + key),
            "ribbonText": .string("giftLettering:" + key),
        ])
    }

    private func backdropCenter(_ option: GiftOptionsRowItem.Option, catalog: Bool, patternOnly: Bool, pillHeight: CGFloat?) -> CGFloat {
        let side: CGFloat = catalog ? 88 : 80
        let height = option.height
        let inset: CGFloat = patternOnly ? 0 : GiftOptionsRowItem.tileSurfaceInset
        let hasPrice = option.priceBadge == nil && { if case .none = option.type { return false } else { return true } }()
        let y: CGFloat
        if catalog {
            y = 16
        } else if option.nativeStarUniqueGift != nil, hasPrice, let pill = pillHeight {
            let below = option.starsPriceLayout.map { $0.size.height + 10 } ?? 0
            let top = height - pill - 10 - below
            y = floorToScreenPixels(System.backingScale, max(0, (top - side) / 2))
        } else if hasPrice || option.starsPrice != nil {
            y = 5
        } else {
            y = floorToScreenPixels(System.backingScale, (height - side) / 2)
        }
        return y + side / 2 - inset
    }

    private func priceLabel(_ source: NSAttributedString, marker: String?, key: String, alternate: Bool = false, measured: LoomHostTextLayout? = nil) -> PillText? {
        let key = PillKey(card: key, alternate: alternate)
        if let previous = pillText[key], previous.attributed.isEqual(to: source), previous.marker == marker {
            return previous
        }
        if let previous = previousPillText[key], previous.attributed.isEqual(to: source), previous.marker == marker {
            let current = pillText.updateValue(previous, forKey: key)
            previousPillText[key] = current
            return previous
        }

        guard let shaped = measured ?? Self.priceTextLayout(source, marker: marker) else { return nil }

        nextPillTextID += 1
        let id = "price.\(nextPillTextID)"
        let generation = hostTextRegistry.register(id, shaped.withFixedColors())
        let spokenText = TGUIKitAccessibility.spokenText(source)
        let spans = Value.list([.record([
            "text": .string(spokenText),
            "host": .string(id),
            "gen": .int(Int(generation)),
        ])])
        let entry = PillText(attributed: NSAttributedString(attributedString: source), marker: marker, id: id, spans: spans, size: shaped.size)
        if let old = pillText.updateValue(entry, forKey: key) {
            if let expired = previousPillText.updateValue(old, forKey: key) {
                hostTextRegistry.unregister(expired.id)
            }
        }
        return entry
    }

    static func alternateStarsLayout(_ source: NSAttributedString) -> LoomHostTextLayout? {
        priceTextLayout(source, marker: starID(GOLD))
    }

    private static func priceTextLayout(_ source: NSAttributedString, marker: String?) -> LoomHostTextLayout? {
        let text = NSMutableAttributedString(attributedString: source)
        let range = (text.string as NSString).range(of: clown)
        if marker != nil, range.location != NSNotFound {
            text.removeAttribute(TextInputAttributes.embedded, range: range)
            text.removeAttribute(TGUIKitAccessibility.spokenTextAttribute, range: range)
            text.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        }
        guard let layout = TextSystem.shapeAttributedText(text, maxWidth: .greatestFiniteMagnitude, alignment: .natural) else { return nil }
        let emojis: [(range: NSRange, id: String, rect: CGRect)]
        if let marker, let rect = layout.embeddedRect(for: range), rect.width > 10 {
            emojis = [(range, marker, rect)]
        } else {
            emojis = []
        }
        return LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                  string: text, paletteIdentity: 0, supported: true, emojis: emojis)
    }

    private static func starID(_ ink: NSColor) -> String {
        starPrefix + hexDigitsString(rgba(ink))
    }

    private func price(_ option: GiftOptionsRowItem.Option, key: String, catalog: Bool, usesGlass: Bool, solidFill: NSColor?) -> (record: Value, height: CGFloat?) {
        guard option.priceBadge == nil else { return (.null, nil) }
        let font: NSFont = catalog ? .semibold(11) : .medium(.text)
        let text: NSAttributedString
        let color: NSColor
        let fill: NSColor
        let tint: Value
        let glass: Bool
        let effect: String
        let dark: Bool
        let marker: String?
        let relief: Bool
        switch option.type {
        case let .price(label):
            color = option.gift?.unique != nil ? .white : theme.colors.accent
            fill = solidFill ?? color.withAlphaComponent(0.2)
            glass = usesGlass && (catalog || option.nativeStarUniqueGift?.isListedOnchain == true)
            text = .initialize(string: label, color: color, font: font)
            tint = .null
            effect = ""
            dark = true
            marker = nil
            relief = glass
        case let .stars(amount, plain, addPlus, _):
            let catalogStars = catalog && !plain
            color = plain ? .white : GOLD
            let iconColor = catalogStars ? theme.contentFilter.apply(NSColor(0xFFBE27)) : color
            fill = solidFill ?? (catalogStars
                ? theme.contentFilter.apply(NSColor(0xFFC83D)).withAlphaComponent(theme.colors.isDark ? 0.10 : 0.20)
                : color.withAlphaComponent(0.20))
            glass = usesGlass && (catalog || (plain && option.nativeStarUniqueGift != nil))
            if catalogStars, let color = fill.usingColorSpace(.sRGB) {
                tint = .list([color.redComponent, color.greenComponent, color.blueComponent, color.alphaComponent].map { .double(Double($0)) })
            } else {
                tint = .null
            }
            effect = plain ? "" : "giftEffect:" + key
            dark = catalogStars ? theme.colors.isDark : true
            relief = glass && !catalogStars
            if option.nativeStarGift?.native.generic?.isAuction == true, option.nativeStarGift?.native.generic?.soldOut == nil {
                text = .initialize(string: L.starGift.optionJoin, color: color, font: font)
                marker = nil
            } else {
                let label = Self.separatedNumber(amount) + (addPlus ? "+" : "")
                let attributed = NSMutableAttributedString(attributedString: .initialize(string: clown_space + label, color: color, font: font))
                attributed.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_mono.file, color: iconColor), for: clown)
                text = attributed
                marker = Self.starID(iconColor)
            }
        case .none:
            return (.null, nil)
        }
        let label = priceLabel(text, marker: marker, key: key)
        let size = label?.size ?? .zero
        let height = max(catalog ? 30 : 0, size.height + 10)
        return (.record([
            "dark": .bool(dark),
            "effect": .string(effect),
            "fill": .string(Self.hex(fill)),
            "glass": .bool(glass),
            "height": .double(height),
            "ink": .string(Self.hex(color)),
            "relief": .bool(relief),
            "spans": label?.spans ?? Self.spans(text),
            "textWidth": label.map { .double($0.size.width) } ?? .null,
            "textHeight": label.map { .double($0.size.height) } ?? .null,
            "tint": tint,
            "width": .double(size.width + 16),
        ]), height)
    }

    public var layers: LoomHostedLayerFactory {
        return { [weak self] element in
            guard let self, let context = self.context else { return nil }
            let name = element.style.image
            guard let colon = name.firstIndex(of: ":") else { return nil }
            let kind = name[..<colon]
            let key = String(name[name.index(after: colon)...])
            switch kind {
            case "giftSticker":
                guard let card = self.cards[key], let file = card.file else { return nil }
                let playPolicy: LottiePlayPolicy = card.crafting ? .loop : (card.paid && file.isAnimatedSticker ? .toEnd(from: .max) : .framesCount(2))
                return GiftStickerHost(account: context.account, file: file, playPolicy: playPolicy)
            case "giftEffect":
                return GiftEffectHost()
            case "giftAvatar":
                guard let peer = self.cards[key]?.peer else { return nil }
                return GiftAvatarHost(account: context.account, peer: peer._asPeer())
            default:
                return nil
            }
        }
    }

    public var images: LoomImageSource {
        GiftLoomImages(owner: self, fallback: backdrops, handles: { $0.handles($1) },
                       load: { $0.image($1, size: $2, update: $3) },
                       inlineMedia: { $0.inlineMarker($1, size: $2) })
    }

    private func inlineMarker(_ id: String, size: CGSize) -> LoomInlineMedia? {
        guard id.hasPrefix(Self.starPrefix), size.width > 10, let context,
              let rgba = UInt32(id.dropFirst(Self.starPrefix.count), radix: 16) else { return nil }
        let color = NSColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255,
                            blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
        let file = LocalAnimatedSticker.star_currency_mono.file
        let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                                             emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: color),
                                             size: size, playPolicy: .loop, textColor: color)
        return GiftInlineSticker(sticker, context: context)
    }

    fileprivate func image(_ name: String, size: CGSize, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let colon = name.firstIndex(of: ":") else { return nil }
        let kind = name[..<colon]
        let key = String(name[name.index(after: colon)...])
        switch kind {
        case "giftRibbon":
            guard let card = cards[key], let badge = card.badge else { update(nil, false); return nil }
            update(GiftRibbonView.artwork(colors: badge.colors, direction: badge.direction, glass: card.usesGlass), false)
            return nil
        case "giftLettering":
            guard let badge = cards[key]?.badge else { update(nil, false); return nil }
            update(GiftRibbonView.letteringImage(text: badge.text, textColor: badge.textColor), false)
            return nil
        case "giftRibbonOutline":
            update(Self.ribbonOutline, false)
            return nil
        case "emoji":
            guard key.hasPrefix(GiftCardsLoom.starPrefix), let context, let rgba = UInt32(key.dropFirst(GiftCardsLoom.starPrefix.count), radix: 16) else { return nil }
            let color = NSColor(srgbRed: CGFloat(rgba >> 24) / 255, green: CGFloat((rgba >> 16) & 0xff) / 255, blue: CGFloat((rgba >> 8) & 0xff) / 255, alpha: CGFloat(rgba & 0xff) / 255)
            let file = LocalAnimatedSticker.star_currency_mono.file
            var holder: InlineStickerItemLayer?
            holder = InlineStickerItemLayer(account: context.account, inlinePacksContext: nil, emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: color), size: size, playPolicy: .loop, textColor: color, contentDidUpdate: { image in
            update(image, false)
            })
            holder?.isPlayable = true
            return LoomImageRequest {
                holder = nil
            }
        default:
            return nil
        }
    }

    fileprivate func handles(_ name: String) -> Bool {
        name.hasPrefix("giftRibbon:") || name.hasPrefix("giftLettering:") || name.hasPrefix("giftRibbonOutline:") || name.hasPrefix("emoji:" + GiftCardsLoom.starPrefix)
    }

    private static let starPrefix = "giftStar."

    private static var ribbonOutline: CGImage? {
        let image = TelegramThemeHooks.shared.image(.giftRibbon)
        return generateScaledImage(image: image._cgImage, size: CGSize(width: GiftRibbonView.cardSize.width + 8, height: GiftRibbonView.cardSize.height + 8), opaque: true, color: theme.colors.listBackground)
    }

    private static let hexLookup: [UInt8] = Array("0123456789abcdef".utf8)

    static func rgba(_ color: NSColor) -> UInt32 {
        let c = color.usingColorSpace(.sRGB) ?? color
        func b(_ v: CGFloat) -> UInt32 { UInt32(max(0, min(255, (v * 255).rounded()))) }
        return b(c.redComponent) << 24 | b(c.greenComponent) << 16 | b(c.blueComponent) << 8 | b(c.alphaComponent)
    }

    private static func hexDigitsString(_ v: UInt32) -> String {
        let d = hexLookup
        let r = Int((v >> 24) & 0xff), g = Int((v >> 16) & 0xff), b = Int((v >> 8) & 0xff), a = Int(v & 0xff)
        return String(decoding: [d[r >> 4], d[r & 15], d[g >> 4], d[g & 15], d[b >> 4], d[b & 15], d[a >> 4], d[a & 15]], as: UTF8.self)
    }

    static func hex(_ color: NSColor) -> String {
        let v = rgba(color)
        let d = hexLookup
        let r = Int((v >> 24) & 0xff), g = Int((v >> 16) & 0xff), b = Int((v >> 8) & 0xff), a = Int(v & 0xff)
        return String(decoding: [0x23, d[r >> 4], d[r & 15], d[g >> 4], d[g & 15], d[b >> 4], d[b & 15], d[a >> 4], d[a & 15]], as: UTF8.self)
    }

    static func separatedNumber(_ value: Int64) -> String {
        if value < 1000 { return String(value) }
        var bytes: [UInt8] = []
        bytes.reserveCapacity(26)
        var v = value
        var count = 0
        while v > 0 {
            if count == 3 {
                bytes.append(0x20)
                count = 0
            }
            bytes.append(UInt8(48 + v % 10))
            v /= 10
            count += 1
        }
        bytes.reverse()
        return String(decoding: bytes, as: UTF8.self)
    }

    private static let fontSemibold11: NSFont = .semibold(11)
    private static let fontMediumText: NSFont = .medium(.text)
    private static let fontNormalText: NSFont = .normal(.text)
    private static let fontRegularSmall: NSFont = .normal(.small)

    private static func weight(_ font: NSFont) -> String {
        if font === fontNormalText || font === fontRegularSmall { return "regular" }
        if font === fontMediumText { return "medium" }
        if font === fontSemibold11 { return "semibold" }
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    private static func spans(_ text: NSAttributedString) -> Value {
        let raw = text.string
        let length = raw.utf16.count
        guard length > 0 else { return .spans(.empty) }
        var ns: NSString?
        var out = ""
        var runs: [LoomRun] = []
        var location = 0
        text.enumerateAttributes(in: NSRange(location: 0, length: length)) { attrs, range, stop in
            if runs.count >= LoomSpans.maxSpans {
                stop.pointee = true
                return
            }
            let font = attrs[.font] as? NSFont ?? fontNormalText
            let color = attrs[.foregroundColor] as? NSColor ?? theme.colors.text
            let fontSize = Swift.max(1.0, Swift.min(200.0, Double(font.pointSize)))
            let fontWeight = weight(font)
            if let item = attrs[TextInputAttributes.embedded] as? InlineStickerItem {
                var ink = color
                if case let .attribute(emoji) = item.source, let tint = emoji.color { ink = tint }
                let n = clown.utf16.count
                let inkRGBA = rgba(ink)
                var run = LoomRun(location: location, length: n)
                run.size = fontSize
                run.weight = fontWeight
                run.emoji = starPrefix + hexDigitsString(inkRGBA)
                run.color = .rgba(inkRGBA)
                if location == 0 { out = clown } else { out += clown }
                location += n
                runs.append(run)
            } else {
                let piece: String
                if range.location == 0 && range.length == length {
                    piece = raw
                } else {
                    let s = ns ?? {
                        let bridged = raw as NSString
                        ns = bridged
                        return bridged
                    }()
                    piece = s.substring(with: range)
                }
                let n = piece.utf16.count
                guard n > 0 else { return }
                var run = LoomRun(location: location, length: n)
                run.size = fontSize
                run.weight = fontWeight
                run.color = .rgba(rgba(color))
                if location == 0 { out = piece } else { out += piece }
                location += n
                runs.append(run)
            }
        }
        return runs.isEmpty ? .spans(.empty) : .spans(LoomParsedSpans(LoomRichText(string: out, runs: runs)))
    }
}

final class GiftInlineSticker: LoomInlineMedia {
    private let sticker: InlineStickerItemLayer
    private weak var context: (any AccountContextProtocol)?
    var layer: CALayer { sticker }

    init(_ sticker: InlineStickerItemLayer, context: any AccountContextProtocol) {
        self.sticker = sticker
        self.context = context
        sticker.isPlayable = false
    }

    func hosted(in view: NSView?) {
        sticker.superview = view
    }

    func setPlayable(_ playable: Bool) {
        sticker.isPlayable = playable && context?.isLite(.emoji) == false
    }
}

final class GiftLoomImages<Owner: AnyObject>: LoomImageSource {
    private weak var owner: Owner?
    private let fallback: LoomImageSource?
    private let handlesImage: (Owner, String) -> Bool
    private let loadImage: (Owner, String, CGSize, @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest?
    private let makeInlineMedia: (Owner, String, CGSize) -> LoomInlineMedia?

    init(owner: Owner, fallback: LoomImageSource?, handles: @escaping (Owner, String) -> Bool, load: @escaping (Owner, String, CGSize, @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest?,
         inlineMedia: @escaping (Owner, String, CGSize) -> LoomInlineMedia? = { _, _, _ in nil }) {
        self.owner = owner
        self.fallback = fallback
        self.handlesImage = handles
        self.loadImage = load
        self.makeInlineMedia = inlineMedia
    }

    private func handlesLocalImage(_ name: String) -> Bool {
        guard let owner else { return false }
        return handlesImage(owner, name)
    }

    func handles(_ name: String) -> Bool {
        handlesLocalImage(name) || fallback?.handles(name) == true
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        if let owner, let media = makeInlineMedia(owner, id, size) { return media }
        return fallback?.inlineMedia(id, size: size, tint: tint)
    }

    func appliesTransforms(_ name: String) -> Bool {
        !handlesLocalImage(name) && fallback?.appliesTransforms(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        if let owner, handlesImage(owner, name) {
            var delivered: CGImage?
            let request = loadImage(owner, name, .zero) { image, _ in
                delivered = image
            }
            request?.cancel()
            guard request == nil, let image = delivered else { return nil }
            let factor = max(1, scale)
            return CGSize(width: CGFloat(image.width) / factor, height: CGFloat(image.height) / factor)
        }
        return fallback?.imageSize(name, scale: scale)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let owner, handlesImage(owner, name) { return loadImage(owner, name, size, update) }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if let owner, handlesImage(owner, name) { return loadImage(owner, name, size, update) }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }
}

public final class GiftStickerHost: LoomHostedLayer {
    public let layer = CALayer()
    private let account: Account
    private var file: TelegramMediaFile?
    private let playPolicy: LottiePlayPolicy
    private var sticker: InlineStickerItemLayer?
    private var placeholder: CALayer?
    private var placeholderKey: PlaceholderKey?
    private weak var view: NSView?
    private var didReportReady = false
    public var onReady: (() -> Void)?

    private struct PlaceholderKey: Hashable {
        let file: MediaId
        let width: CGFloat
        let height: CGFloat
        let scale: CGFloat
    }

    private static let placeholderLock = NSLock()
    private static var placeholderShapes: [PlaceholderKey: (image: CGImage?, users: Int)] = [:]

    private static func acquireShape(_ key: PlaceholderKey, data: Data?, size: CGSize) -> CGImage? {
        placeholderLock.lock()
        if let entry = placeholderShapes[key] {
            placeholderShapes[key] = (entry.image, entry.users + 1)
            placeholderLock.unlock()
            return entry.image
        }
        placeholderLock.unlock()
        let image = placeholderShape(data: data, size: size)
        placeholderLock.lock()
        defer { placeholderLock.unlock() }
        if let entry = placeholderShapes[key] {
            placeholderShapes[key] = (entry.image, entry.users + 1)
            return entry.image
        }
        placeholderShapes[key] = (image, 1)
        return image
    }

    private static func releaseShape(_ key: PlaceholderKey) {
        placeholderLock.lock()
        defer { placeholderLock.unlock() }
        guard let entry = placeholderShapes[key] else { return }
        if entry.users <= 1 {
            placeholderShapes[key] = nil
        } else {
            placeholderShapes[key] = (entry.image, entry.users - 1)
        }
    }

    deinit {
        if let placeholderKey { GiftStickerHost.releaseShape(placeholderKey) }
    }

    public func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    public init(account: Account, file: TelegramMediaFile?, playPolicy: LottiePlayPolicy) {
        self.account = account
        self.file = file
        self.playPolicy = playPolicy
    }

    public func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        updateFile(file, size: size)
    }

    public func updateFile(_ file: TelegramMediaFile?, size: CGSize) {
        let sameFile = self.file?.fileId == file?.fileId
        self.file = file
        guard let file, size.width > 0, size.height > 0 else {
            if !sameFile || file == nil {
                sticker?.removeFromSuperlayer()
                sticker = nil
                removePlaceholder()
            }
            return
        }
        guard !sameFile || sticker?.frame.size != size else { return }
        sticker?.removeFromSuperlayer()
        let current = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: playPolicy, shimmerColor: .init(color: .clear, circle: false))
        current.superview = view
        didReportReady = false
        current.triggerNextState = { [weak current, weak self] state in
            current?.ignorePreview = true
            if state == .playing {
                self?.removePlaceholder()
                if let current, self?.sticker === current { self?.reportReady() }
            }
        }
        current.frame = CGRect(origin: .zero, size: size)
        current.isPlayable = true
        layer.addSublayer(current)
        sticker = current
        let arguments = TransformImageArguments(corners: ImageCorners(), imageSize: file.dimensions?.size.aspectFitted(size) ?? size, boundingSize: size, intrinsicInsets: NSEdgeInsets())
        var cached: TransformImageResult?
        _ = cachedMedia(media: file, arguments: arguments, scale: System.backingScale).start(next: { cached = $0 })
        if cached?.image == nil && current.playerState != .playing {
            showPlaceholder(file: file, size: size)
            current.contentDidUpdate = { [weak self, weak current] image in
                guard let self, self.placeholder != nil, GiftStickerHost.drawsSomething(image) else { return }
                self.removePlaceholder()
                current?.contentDidUpdate = nil
                if let current, self.sticker === current { self.reportReady() }
            }
        } else {
            removePlaceholder()
            reportReady()
        }
    }

    private func reportReady() {
        guard !didReportReady else { return }
        didReportReady = true
        onReady?()
    }

    private func showPlaceholder(file: TelegramMediaFile, size: CGSize) {
        let current = placeholder ?? CALayer()
        current.frame = CGRect(origin: .zero, size: size)
        current.backgroundColor = NSColor(rgb: 0x748391, alpha: 0.2).cgColor
        let mask = (current.mask ?? CALayer())
        mask.frame = current.bounds
        let key = PlaceholderKey(file: file.fileId, width: size.width, height: size.height, scale: System.backingScale)
        if key != placeholderKey || mask.contents == nil {
            let previous = placeholderKey
            mask.contents = GiftStickerHost.acquireShape(key, data: file.immediateThumbnailData, size: size)
            placeholderKey = key
            if let previous { GiftStickerHost.releaseShape(previous) }
        }
        current.mask = mask
        GiftStickerHost.sweep(in: current, size: size)
        if current.superlayer !== layer { layer.insertSublayer(current, at: 0) }
        placeholder = current
    }

    private static let sweepBand: CGFloat = 250
    private static let sweepKey = "shimmer"

    private static let sweepImage: CGImage? = generateImage(CGSize(width: 16, height: sweepBand), opaque: false, scale: 1.0, rotatedContext: { size, context in
        let rect = CGRect(origin: .zero, size: size)
        let shine = NSColor(rgb: 0x748391, alpha: 0.35)
        context.clear(rect)
        context.setFillColor(NSColor.clear.cgColor)
        context.fill(rect)
        context.clip(to: rect)
        var locations: [CGFloat] = [0, 0.5, 1]
        let colors = [shine.withAlphaComponent(0).cgColor, shine.cgColor, shine.withAlphaComponent(0).cgColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: deviceColorSpace, colors: colors, locations: &locations) else { return }
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
    })

    static func sweep(in host: CALayer, size: CGSize) {
        let band = host.sublayers?.first ?? CALayer()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        band.contents = sweepImage
        band.contentsGravity = .resize
        band.masksToBounds = true
        band.frame = CGRect(x: 0, y: -sweepBand, width: size.width, height: sweepBand)
        if band.superlayer !== host { host.addSublayer(band) }
        CATransaction.commit()
        let travel = size.height + sweepBand
        if let running = band.animation(forKey: sweepKey) as? CABasicAnimation, (running.toValue as? NSNumber)?.doubleValue == Double(travel) { return }
        let animation = CABasicAnimation(keyPath: "position.y")
        animation.fromValue = 0
        animation.toValue = travel
        animation.duration = 1.5
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        animation.isAdditive = true
        animation.fillMode = .forwards
        animation.repeatCount = .infinity
        animation.beginTime = 1.0
        band.add(animation, forKey: sweepKey)
    }

    static func placeholderShape(data: Data?, size: CGSize) -> CGImage? {
        if let data {
            return generateStickerPlaceholderImage(data: data, size: size, scale: System.backingScale, imageSize: CGSize(width: 512, height: 512), backgroundColor: nil, foregroundColor: .black)
        }
        return generateImage(size, scale: System.backingScale, rotatedContext: { size, context in
            context.clear(CGRect(origin: .zero, size: size))
            context.setFillColor(NSColor.black.cgColor)
            let path = CGMutablePath()
            path.addRoundedRect(in: CGRect(origin: .zero, size: size), cornerWidth: min(min(10, size.height / 2), size.width / 2), cornerHeight: min(min(size.height / 2, 10), size.height / 2))
            context.addPath(path)
            context.fillPath()
        })
    }

    static func drawsSomething(_ image: CGImage) -> Bool {
        let side = 16
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        guard let ctx = CGContext(data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return true }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        return stride(from: 3, to: pixels.count, by: 4).contains { pixels[$0] > 0 }
    }

    private func removePlaceholder() {
        placeholder?.removeFromSuperlayer()
        placeholder = nil
        if let placeholderKey {
            GiftStickerHost.releaseShape(placeholderKey)
            self.placeholderKey = nil
        }
    }
}

private final class GiftEffectHost: LoomHostedLayer {
    private let effect = StarsButtonEffectLayer()
    let layer = CALayer()

    init() {
        layer.addSublayer(effect)
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        let rect = CGRect(origin: .zero, size: size).insetBy(dx: -5, dy: -5)
        effect.frame = rect
        effect.update(size: rect.size)
    }
}

private final class GiftAvatarHost: LoomHostedLayer {
    private let avatar = AvatarImageLayer(font: .avatar(8))
    var layer: CALayer { avatar }
    private let account: Account
    private let peer: Peer
    private var size: CGSize = .zero

    init(account: Account, peer: Peer) {
        self.account = account
        self.peer = peer
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size != self.size else { return }
        self.size = size
        avatar.setPeer(account: account, peer: peer, size: size)
    }
}
