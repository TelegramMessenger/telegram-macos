import Cocoa
import Foundation
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import GeneralRows
import InputDataUI
import AvatarUI
import AlertsUI
import TelegramMediaUtils
import TelegramMedia
import LocalAnimations
import CurrencyFormat
import PremiumStatusUI
import SceneEffects
import DustLayer
import InAppPurchaseManager
import ObjcUtils
import PremiumUI
import CalendarUtils
import DateUtils
import LokiRng
import UniqueGiftBackground
import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer
import HiddenChats

extension StarGift {
    public var id: Int64 {
        return self.generic?.id ?? self.unique?.id ?? 0
    }
}

extension StarGift.Gift {
    public var hasResaleAvailability: Bool {
        return (self.availability?.resale ?? 0) > 0
    }
}

private let giftTileCornerRadius: CGFloat = 16

private func ribbonOutlineImage(color: NSColor) -> CGImage? {
    let image = TelegramThemeHooks.shared.image(.giftRibbon)
    return generateScaledImage(image: image._cgImage, size: CGSize(width: GiftRibbonView.cardSize.width + 8, height: GiftRibbonView.cardSize.height + 8), opaque: true, color: color)
}


public struct PremiumPaymentOption : Equatable {
    public var title: String
    public var desc: String
    public var total: String
    public var discount: String?
    public var months: Int32
    
    public var product: PremiumGiftProduct
    public var starProduct: PremiumGiftProduct?
    
    public var media: LocalAnimatedSticker {
        switch months {
        case 12:
            return LocalAnimatedSticker.premium_gift_12
        case 6:
            return LocalAnimatedSticker.premium_gift_6
        case 3:
            return LocalAnimatedSticker.premium_gift_3
        default:
            return LocalAnimatedSticker.premium_gift_3
        }
    }
    
    public var text: NSAttributedString {
        let attr = NSMutableAttributedString()
        attr.append(string: self.title, color: theme.colors.text, font: .medium(.text))
        attr.append(string: "\n")
        attr.append(string: strings().stickersPremium, color: theme.colors.text, font: .normal(.text))
        return attr
    }
    public init(title: String, desc: String, total: String, discount: String? = nil, months: Int32, product: PremiumGiftProduct, starProduct: PremiumGiftProduct? = nil) {
        self.title = title
        self.desc = desc
        self.total = total
        self.discount = discount
        self.months = months
        self.product = product
        self.starProduct = starProduct
    }
}

public struct PeerStarGift : Equatable {
    public let media: TelegramMediaFile
    public let stars: Int64
    public let limited: Bool
    public let native: StarGift
    
    public func totalStars(_ includeUpgrade: Bool, sendMessage: StarsAmount? = nil, count: Int32 = 1) -> Int64 {
        if includeUpgrade {
            switch native {
            case let .generic(gift):
                if let upgradeStars = gift.upgradeStars {
                    return (stars + upgradeStars + (sendMessage?.value ?? 0)) * Int64(count)
                }
            default:
                return (stars + (sendMessage?.value ?? 0)) * Int64(count)
            }
        }
        return (stars + (sendMessage?.value ?? 0)) * Int64(count)
    }
    public init(media: TelegramMediaFile, stars: Int64, limited: Bool, native: StarGift) {
        self.media = media
        self.stars = stars
        self.limited = limited
        self.native = native
    }
}

private extension TelegramMediaFile {
    var accessibilityEmoji: String? {
        for attribute in attributes {
            switch attribute {
            case let .Sticker(displayText, _, _) where !displayText.isEmpty:
                return displayText
            case let .CustomEmoji(_, _, alt, _) where !alt.isEmpty:
                return alt
            default:
                continue
            }
        }
        return nil
    }
}

extension GiftOptionsRowItem.Option {
    fileprivate var accessibilityTitle: String {
        if let gift = self.gift {
            switch gift {
            case let .generic(gift):
                if let title = gift.title, !title.isEmpty {
                    return title
                }
                if let emoji = gift.file.accessibilityEmoji {
                    return "\(strings().voiceOverCommonGift), \(emoji)"
                }
                return strings().voiceOverCommonGift
            case let .unique(gift):
                return "\(gift.title) #\(gift.number)"
            }
        }
        if let text = self.text?.string, !text.isEmpty {
            return text.replacingOccurrences(of: "\n", with: " ")
        }
        return strings().voiceOverCommonGift
    }

    fileprivate func accessibilityStatus(selected: Bool) -> String? {
        var parts: [String] = []
        switch type {
        case let .price(string):
            if priceBadge == nil {
                parts.append(string)
            }
        case let .stars(amount, _, addPlus, _):
            if nativeStarGift?.native.generic?.isAuction == true, nativeStarGift?.native.generic?.soldOut == nil {
                parts.append(strings().starGiftOptionJoin)
            } else {
                let price = strings().starListItemCountOther(Int(amount))
                parts.append(addPlus ? strings().voiceOverGiftPriceFrom(price) : price)
            }
        case .none:
            break
        }
        if let starProduct = nativePayment?.starProduct {
            parts.append(strings().giftPremiumPayOrStars(strings().starListItemCountOther(Int(starProduct.giftOption.amount))))
        }
        if let priceBadge {
            let amount = priceBadge.attributedString.string.replacingOccurrences(of: clown, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append("\(amount) \(strings().voiceOverCommonStars)")
        }
        if let badge, !accessibilityTitle.contains(badge.text) {
            parts.append(badge.text)
        }
        if let generic = gift?.generic, generic.upgradeStars != nil {
            parts.append(strings().selectGiftsFilterUpgradable)
        }
        if let peer {
            parts.append(strings().chatServiceStarGiftFrom(peer._asPeer().displayTitle))
        }
        if pinned {
            parts.append(strings().voiceOverCommonPinned)
        }
        if invisible {
            parts.append(strings().peerInfoGiftsHidden)
        }
        if limitDatePurchase != nil {
            parts.append(strings().voiceOverCommonLocked)
        }
        if let toggleSelect {
            parts.append(toggleSelect ? strings().voiceOverCommonSelected : strings().voiceOverCommonNotSelected)
        } else if selected {
            parts.append(strings().voiceOverCommonSelected)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

public final class GiftOptionsRowItem : GeneralRowItem {
    public static let tileSpacing: CGFloat = 10
    public static let tileSurfaceInset: CGFloat = 1
    
    public struct Option : Equatable {
        
        public static func ==(lhs: Option, rhs: Option) -> Bool {
            if lhs.nativePayment != rhs.nativePayment {
                return false
            }
            if lhs.nativeProfileGift != rhs.nativeProfileGift {
                return false
            }
            if lhs.nativeStarGift != rhs.nativeStarGift {
                return false
            }
            if lhs.nativeStarUniqueGift != rhs.nativeStarUniqueGift {
                return false
            }
            if lhs.file != rhs.file {
                return false
            }
            return lhs.profileGrid == rhs.profileGrid
        }
        
        public enum TypeValue {
            case price(String)
            case stars(Int64, Bool, Bool, Bool)
            case none
        }
        public struct Badge {
            public let text: String
            public let colors: [NSColor]
            public let textColor: NSColor
            public let outline: Bool
            let direction: GradientImageDirection

            public init(text: String, colors: [NSColor], textColor: NSColor, outline: Bool, direction: GradientImageDirection = .mirroredDiagonal) {
                self.text = text
                self.colors = colors
                self.textColor = textColor
                self.outline = outline
                self.direction = direction
            }

        }
        public let file: TelegramMediaFile?
        public let image: CGImage?
        public let colors: [LottieColor]
        public let text: NSAttributedString?
        public let type: TypeValue
        public let badge: Badge?
        public let peer: EnginePeer?
        public let invisible: Bool
        public let pinned: Bool
        public let toggleSelect: Bool?
        public let limitDatePurchase: Int32?
        let profileGrid: Bool
        
        public let priceBadge: TextViewLayout?
        
        public var starsPrice: TextViewLayout?
        
        public var nativePayment: PremiumPaymentOption?
        public var nativeStarGift: PeerStarGift?
        public var nativeProfileGift: ProfileGiftsContext.State.StarGift?
        public var nativeStarUniqueGift: StarGift.UniqueGift?
        
        public var gift: StarGift? {
            return nativeStarUniqueGift.flatMap { .unique($0) } ?? nativeStarGift?.native ?? nativeProfileGift?.gift
        }
        
        public static func initialize(_ option: PremiumPaymentOption) -> Option {
            
            let starsPrice: TextViewLayout?
            if let starOption = option.starProduct {
                let price = NSMutableAttributedString()
                
                price.append(string: strings().giftPremiumPayOrStars(clown + " " + "\(starOption.giftOption.amount)"), color: GOLD, font: .normal(.small))
                price.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_mono.file, color: GOLD), for: clown)
                
                starsPrice = .init(price)
                starsPrice?.measure(width: .greatestFiniteMagnitude)
            } else {
                starsPrice = nil
            }
            
            return .init(file: option.media.file, image: nil, colors: [], text: option.text, type: .price(option.total), badge: option.discount.flatMap { .init(text: $0, colors: GiftRibbonPalette.purple, textColor: .white, outline: false )}, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: nil, priceBadge: nil, starsPrice: starsPrice, nativePayment: option)
        }
        
        
        public static func initialize(_ image: CGImage, text: NSAttributedString) -> Option {
            return .init(file: nil, image: image, colors: [], text: text, type: .none, badge: nil, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: nil, priceBadge: nil, starsPrice: nil, nativePayment: nil)
        }

        
        public static func initialize(_ option: PeerStarGift, preview: Bool = false, customText: String? = nil) -> Option {
            let badge: Badge?
            
            let isDark = theme.colors.isDark
            let blueColor = GiftRibbonPalette.blue(isDark: isDark)
            let goldColor = GiftRibbonPalette.orange
            if option.native.generic?.isAuction == true, option.native.generic?.soldOut == nil || preview {
                
                var soon: Bool = false
                if let auctonStarDate = option.native.generic?.auctionStartDate {
                    soon = auctonStarDate > Int32(Date().timeIntervalSince1970)
                }
                badge = .init(
                    text: customText ?? (soon ? strings().starGiftBadgeSoon : strings().starGiftBadgeAuction),
                    colors: customText != nil ? blueColor : goldColor,
                    textColor: .white,
                    outline: customText == nil
                )
            } else if option.native.generic?.flags.contains(.requiresPremium) == true, option.native.generic?.soldOut == nil {
                if let remains = option.native.generic?.perUserLimit?.remains {
                    badge = .init(
                        text: strings().giftingStarGiftBadgeRemainingOther(Int(remains)),
                        colors: goldColor,
                        textColor: .white,
                        outline: true
                    )
                } else {
                    badge = .init(text: strings().premiumLimitPremium, colors: goldColor, textColor: .white, outline: true)
                }
            } else if let gift = option.native.generic, gift.soldOut != nil {
                if let availability = gift.availability, availability.resale > 0 {
                    badge = .init(text: strings().giftResale, colors: GiftRibbonPalette.green, textColor: .white, outline: true)
                } else {
                    badge = .init(text: strings().giftSoldOut, colors: GiftRibbonPalette.red(isDark: isDark), textColor: .white, outline: false)
                }
            } else if option.native.generic?.availability != nil {
                badge = .init(text: strings().starGiftLimited, colors: blueColor, textColor: .white, outline: false)
            } else if let unique = option.native.unique {
                badge = .init(text: customText ?? "#\(unique.number)", colors: option.native.backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? blueColor, textColor: .white, outline: false)
            } else {
                badge = nil
            }
            
            
            let price: Int64
            let resale: Bool
            let availability = option.native.generic?.availability
            if let availability, availability.remains == 0, availability.resale > 0, let minResaleStars = availability.minResaleStars {
                price = minResaleStars
                resale = true
            } else {
                price = option.stars
                resale = false
            }
            
            return .init(file: option.media, image: nil, colors: [], text: nil, type: preview ? .none : .stars(price, false, resale, false), badge: badge, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: option.native.generic?.lockedUntilDate, priceBadge: nil, nativeStarGift: option)
        }
        
        public static func initialize(_ option: StarGift.UniqueGift, context: (any AccountContextProtocol), resale: Bool = false, showNumber: Bool = false) -> Option {
            
            let badge: Option.Badge?
            
            let blueColor = GiftRibbonPalette.blue(isDark: theme.colors.isDark)
            if showNumber {
                badge = .init(text: "#\(option.number)", colors: option.backdrop?.last.map(GiftRibbonPalette.collectible(outer:)) ?? blueColor, textColor: .white, outline: false)
            } else {
                badge = nil
            }
            
            let type: Option.TypeValue
            if showNumber && option.isListedOnchain, let price = option.resell(.ton) {
                type = .price(fragmentGiftShortPrice(price.amount.value))
            } else if showNumber, let price = option.resellStars(context) {
                type = .stars(price.amount.value, true, resale, option.resellForTonOnly)
            } else {
                type = .none
            }
            return .init(file: option.file!, image: nil, colors: [], text: nil, type: type, badge: badge, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: nil, priceBadge: nil, nativeStarUniqueGift: option)
        }
        
        
        public static func initialize(_ option: ProfileGiftsContext.State.StarGift, context: (any AccountContextProtocol), transfrarable: Bool = false, selected: Bool? = nil, profileGrid: Bool = false) -> Option {
            
            let blueColor = GiftRibbonPalette.blue(isDark: theme.colors.isDark)
            let badgeTextColor: NSColor = .white
            
            var priceBadge: TextViewLayout? = nil
            
            let badge: Badge?
            if let resellStars = option.gift.unique?.resellStars(context) {
                badge = .init(text: strings().giftSale, colors: GiftRibbonPalette.green, textColor: badgeTextColor, outline: !profileGrid)
                
                let attr = NSMutableAttributedString()
                attr.append(.initialize(string: "\(clown_space)\(resellStars.amount.value.separatedNumber)", color: .white, font: transfrarable ? .semibold(11) : .normal(.text)))
                attr.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_mono.file, color: .white), for: clown)
                
                priceBadge = .init(attr)
                priceBadge?.measure(width: .greatestFiniteMagnitude)
            } else if let availability = option.gift.generic?.availability {
                badge = .init(text: strings().starTransactionAvailabilityOf(1, Int(availability.total).prettyNumber), colors: blueColor, textColor: badgeTextColor, outline: false)
            } else if let unique = option.gift.unique {
                let colors = option.gift.backdropColor?.last.map(GiftRibbonPalette.collectible(outer:)) ?? blueColor
                badge = .init(text: "#\(unique.number)", colors: colors, textColor: badgeTextColor, outline: false)
            } else {
                badge = nil
            }
            
            let file: TelegramMediaFile
            switch option.gift {
            case .generic(let gift):
                file = gift.file
            case .unique(let uniqueGift):
                file = uniqueGift.file!
            }            
            let hiddenChats = HiddenChatsContext.context(for: context.account).current
            let fromPeer = option.fromPeer.flatMap { hiddenChats.allowsActivity(from: $0.id) ? $0 : nil }
            return .init(file: file, image: nil, colors: [], text: nil, type: transfrarable ? .price(strings().starNftTransfer) : .none, badge: badge, peer: transfrarable || selected != nil || option.pinnedToTop ? nil : fromPeer, invisible: !transfrarable && selected == nil && !option.savedToProfile, pinned: !transfrarable && selected == nil && option.pinnedToTop, toggleSelect: selected, limitDatePurchase: nil, priceBadge: selected != nil ? nil : priceBadge, nativeProfileGift: option, profileGrid: profileGrid)
        }
        
        public var height: CGFloat {
            var height: CGFloat = 0
            switch type {
            case .price:
                height = nativeProfileGift != nil ? 135 : 160
            case .stars:
                height = 135
            case .none:
                height = 130
            }
            if let starsPrice {
                height += starsPrice.layoutSize.height + 10
            }
            return height
        }
        public init(file: TelegramMediaFile?, image: CGImage?, colors: [LottieColor], text: NSAttributedString?, type: TypeValue, badge: Badge?, peer: EnginePeer?, invisible: Bool, pinned: Bool, toggleSelect: Bool?, limitDatePurchase: Int32?, priceBadge: TextViewLayout?, starsPrice: TextViewLayout? = nil, nativePayment: PremiumPaymentOption? = nil, nativeStarGift: PeerStarGift? = nil, nativeProfileGift: ProfileGiftsContext.State.StarGift? = nil, nativeStarUniqueGift: StarGift.UniqueGift? = nil, profileGrid: Bool = false) {
            self.file = file
            self.image = image
            self.colors = colors
            self.text = text
            self.type = type
            self.badge = badge
            self.peer = peer
            self.invisible = invisible
            self.pinned = pinned
            self.toggleSelect = toggleSelect
            self.limitDatePurchase = limitDatePurchase
            self.profileGrid = profileGrid
            self.priceBadge = priceBadge
            self.starsPrice = starsPrice
            self.nativePayment = nativePayment
            self.nativeStarGift = nativeStarGift
            self.nativeProfileGift = nativeProfileGift
            self.nativeStarUniqueGift = nativeStarUniqueGift
        }
    }
    
    fileprivate let options: [Option]
    fileprivate let context: (any AccountContextProtocol)
    fileprivate let perRowCount: Int
    fileprivate let isGiftingCatalog: Bool
    fileprivate let fitToSize: Bool
    fileprivate let selected: StarGift?
    fileprivate let surfaceBackgroundColor: NSColor?

    fileprivate let callback:(Option, (() -> NSView?)?)->Void
    private let _contextMenu:(Option)->[ContextMenuItem]
    public init(_ initialSize: NSSize, stableId: AnyHashable, context: (any AccountContextProtocol), options: [Option], perRowCount: Int = 3, fitToSize: Bool = false, insets: NSEdgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 20), viewType: GeneralViewType = .legacy, surfaceBackgroundColor: NSColor? = nil, isGiftingCatalog: Bool = false, callback:@escaping(Option, (() -> NSView?)?)->Void, selected: StarGift? = nil, contextMenu:@escaping(Option)->[ContextMenuItem] = { _ in return [] }) {
        self.options = options
        self.context = context
        self.callback = callback
        self.perRowCount = perRowCount
        self.isGiftingCatalog = isGiftingCatalog
        self.fitToSize = fitToSize
        self.selected = selected
        self.surfaceBackgroundColor = surfaceBackgroundColor
        self._contextMenu = contextMenu
        assert(!options.isEmpty)
        super.init(initialSize, stableId: stableId, viewType: viewType, inset: insets)
    }
    
    fileprivate func tileWidth(in contentWidth: CGFloat) -> CGFloat {
        let available = contentWidth - inset.left - inset.right
        if fitToSize, options.count == 1 {
            return max(0, available)
        }
        let count = CGFloat(fitToSize ? options.count : perRowCount)
        return max(0, floor((available - Self.tileSpacing * (count - 1)) / count))
    }

    public override func menuItems(in location: NSPoint) -> Signal<[ContextMenuItem], NoError> {
        let tileWidth = tileWidth(in: blockWidth)
        var x = floorToScreenPixels((width - blockWidth) / 2) + inset.left
        for option in options {
            if location.x > x && location.x < x + tileWidth + Self.tileSpacing {
                return .single(_contextMenu(option))
            }
            x += tileWidth + Self.tileSpacing
        }
        
        
        return .single([])
    }
    
    public override var hasBorder: Bool {
        return false
    }

    public override func viewClass() -> AnyClass {
        return GiftOptionsRowView.self
    }
    
    public override var height: CGFloat {
        if isGiftingCatalog {
            if options[0].nativePayment != nil {
                return options.contains { $0.starsPrice != nil } ? 201 : 178
            }
            return 154
        }
        return options[0].height
    }
}

public final class GiftOptionsRowView:  GeneralContainableRowView {
    
    
    public class OptionView : Control, MorphHoldObserving {
        
        
        public final class InvisibleView : VisualEffect {
            private let imageView = ImageView()
            public override init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                addSubview(imageView)
                imageView.image = TelegramThemeHooks.shared.image(.menuEyeSlash).precomposed(NSColor.white)
                imageView.isAccessibilityDecorative = true
                imageView.sizeToFit()
                layer?.cornerRadius = frameRect.height / 2
                layer?.masksToBounds = true
                if #available(macOS 10.15, *) {
                    layer?.cornerCurve = .continuous
                }
                self.bgColor = NSColor.blackTransparent.withAlphaComponent(0.1)
            }
            
            public required convenience init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            public override func layout() {
                super.layout()
                imageView.center()
            }
        }
        
        private final class PriceBadgeView: View {
            private let textView = InteractiveTextView()
            private let fallback = VisualEffect(frame: .zero)
            private var glass: LiquidGlassView?

            required init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                isEventLess = true
                addSubview(fallback)
                addSubview(textView)
                textView.isEventLess = true
                textView.userInteractionEnabled = false
                textView.isAccessibilityDecorative = true
                fallback.bgColor = NSColor.black.withAlphaComponent(0.05)
            }
            
            public required convenience init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            func update(_ layout: TextViewLayout, context: (any AccountContextProtocol), usesGlass: Bool, minimumHeight: CGFloat) {
                textView.set(text: layout, context: context)
                setFrameSize(NSMakeSize(layout.layoutSize.width + (usesGlass ? 16 : 10), max(minimumHeight, layout.layoutSize.height + (usesGlass ? 8 : 6))))
                layer?.cornerRadius = bounds.height / 2
                layer?.masksToBounds = !usesGlass
                fallback.isHidden = usesGlass
                glass = OptionView.updateBadgeGlass(in: self, current: glass, enabled: usesGlass)
                OptionView.applyGlassContentRelief(to: textView, enabled: usesGlass)
                needsLayout = true
            }

            override func hitTest(_ point: NSPoint) -> NSView? {
                return nil
            }

            override func layout() {
                super.layout()
                fallback.frame = bounds
                textView.center()
            }
        }
        
        private let sticker = StarsHooks.shared.makeStickerView(NSMakeRect(0, 0, 80, 80))
        private var imageView: ImageView?
        private var textView: TextView?
        private var badgeView: GiftRibbonView?
        private var badgeOutlineView: ImageView?
        private var priceView: PriceView?
        private var starPriceView: StarPriceView?
        private var avatarView: AvatarControl?
        private var invisibleView: InvisibleView?
        private var uniqueBackground: UniqueGiftBackgroundView?
        private var uniqueBackgroundContent: UniqueGiftBackgroundContent?
        private var uniqueBackgroundContext: (any AccountContextProtocol)?
        private var selectionView: View?
        private var starsPrice: InteractiveTextView?
        private var pinnedView: ImageView?
        private var priceBadgeView: PriceBadgeView?
        private let surfaceView = SimpleLayer()
        private var glassView: LiquidGlassView?
        private var premiumSelectView: View?
        private var toggleSelect: SelectingControl?
        private var onlyTonView: OnlyTonView?
        private var limitDatePurchase: ImageView?

        private static func updateBadgeGlass(in view: View, current: LiquidGlassView?, enabled: Bool, appearance: LiquidGlassAppearance = .forceDark, tint: NSColor? = nil) -> LiquidGlassView? {
            guard enabled else {
                current?.removeFromSuperview()
                return nil
            }

            let radius = view.bounds.height / 2
            if let current {
                current.frame = view.bounds
                current.cornerRadius = radius
                current.forceAppearance = appearance
                current.customTint = tint
                return current
            }

            let glass = LiquidGlassView(frame: view.bounds, cornerRadius: radius, hasShadow: false, tintAlpha: 0.2, forceAppearance: appearance, customTint: tint)
            view.addSubview(glass, positioned: .below, relativeTo: nil)
            return glass
        }

        private static func applyGlassContentRelief(to view: NSView, enabled: Bool) {
            view.layer?.shadowColor = NSColor.black.cgColor
            view.layer?.shadowOffset = NSSize(width: 0, height: 0.5)
            view.layer?.shadowRadius = 0.65
            view.layer?.shadowOpacity = enabled ? 0.58 : 0
        }

        private class PriceView: View {
            private let textView = TextView()
            private var glassView: LiquidGlassView?
            public required init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                addSubview(textView)
                textView.userInteractionEnabled = false
                textView.isSelectable = false
                textView.isAccessibilityDecorative = true
            }
            
            public required convenience init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            public func update(text: TextViewLayout, fill: NSColor, usesGlass: Bool, minimumHeight: CGFloat) {
                self.textView.update(text)
                self.setFrameSize(NSMakeSize(text.layoutSize.width + 16, max(minimumHeight, text.layoutSize.height + 10)))
                self.layer?.cornerRadius = frame.height / 2
                self.backgroundColor = usesGlass ? .clear : fill
                self.layer?.masksToBounds = !usesGlass
                glassView = OptionView.updateBadgeGlass(in: self, current: glassView, enabled: usesGlass)
                OptionView.applyGlassContentRelief(to: textView, enabled: usesGlass)
                self.needsLayout = true
            }

            public override func hitTest(_ point: NSPoint) -> NSView? {
                return glassView == nil ? super.hitTest(point) : nil
            }

            public override func layout() {
                super.layout()
                self.textView.center()
            }
        }
        
        private class OnlyTonView : View {
            private static let icon = TelegramThemeHooks.shared.image(.iconTonCurrency).precomposed(.white)
            private var visual: VisualEffect?
            private let imageView = ImageView()
            private var glassView: LiquidGlassView?
            public required init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                addSubview(imageView)

                imageView.image = OnlyTonView.icon
                imageView.isAccessibilityDecorative = true
                imageView.sizeToFit()
                self.layer?.cornerRadius = 15

                needsLayout = true

            }

            public required convenience init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }


            func update(usesGlass: Bool, fill: NSColor?) {
                if !usesGlass, fill == nil {
                    if visual == nil {
                        let view = VisualEffect(frame: bounds)
                        addSubview(view, positioned: .below, relativeTo: imageView)
                        visual = view
                    }
                } else if let visual {
                    visual.removeFromSuperview()
                    self.visual = nil
                }
                self.backgroundColor = fill ?? .clear
                self.layer?.masksToBounds = !usesGlass
                glassView = OptionView.updateBadgeGlass(in: self, current: glassView, enabled: usesGlass)
                OptionView.applyGlassContentRelief(to: imageView, enabled: usesGlass)
            }

            public override func hitTest(_ point: NSPoint) -> NSView? {
                return glassView == nil ? super.hitTest(point) : nil
            }

            public override func layout() {
                super.layout()
                self.visual?.frame = bounds
                self.imageView.center()
            }

        }

        private class StarPriceView: View {
            private let textView = InteractiveTextView()
            private var glassView: LiquidGlassView?
            public let effect = StarsButtonEffectLayer()
            public required init(frame frameRect: NSRect) {
                super.init(frame: frameRect)
                addSubview(textView)
                self.layer?.addSublayer(effect)
                textView.userInteractionEnabled = false
                self.layer?.masksToBounds = false
            }
            
            public required convenience init?(coder: NSCoder) {
                fatalError("init(coder:) has not been implemented")
            }
            
            public func update(text: TextViewLayout, context: (any AccountContextProtocol), fill: NSColor, usesGlass: Bool, minimumHeight: CGFloat, catalogStars: Bool) {
                self.textView.set(text: text, context: context)
                self.setFrameSize(NSMakeSize(text.layoutSize.width + 16, max(minimumHeight, text.layoutSize.height + 10)))
                self.layer?.cornerRadius = frame.height / 2
                self.backgroundColor = usesGlass ? .clear : fill
                let appearance: LiquidGlassAppearance = catalogStars ? theme.appearance.glassAppearance : .forceDark
                glassView = OptionView.updateBadgeGlass(in: self, current: glassView, enabled: usesGlass, appearance: appearance, tint: catalogStars ? fill : nil)
                OptionView.applyGlassContentRelief(to: textView, enabled: usesGlass && !catalogStars)
                self.needsLayout = true
                
                
                let rect = self.bounds.insetBy(dx: -5, dy: -5)
                effect.frame = rect
                effect.update(size: rect.size)
            }

            public override func hitTest(_ point: NSPoint) -> NSView? {
                return glassView == nil ? super.hitTest(point) : nil
            }

            public override func layout() {
                super.layout()
                self.textView.center()
            }
        }
        
        public required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            surfaceView.anchorPoint = .zero
            surfaceView.masksToBounds = true
            if #available(macOS 10.15, *) {
                surfaceView.cornerCurve = .continuous
            }
            layer?.insertSublayer(surfaceView, at: 0)
            addSubview(sticker)
            
                        
            (sticker as? View)?.userInteractionEnabled = false

            surfaceView.cornerRadius = giftTileCornerRadius
            
            scaleOnClick = true
            set(handler: { _ in
                
            }, for: .Click)
        }
        
        public required convenience init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
        
        public var option: GiftOptionsRowItem.Option?
        private var isChosen: Bool = false
        private var isGiftingCatalog = false

        public override var accessibilityDefaultLabel: String? {
            return option?.accessibilityTitle
        }

        public override func accessibilityValue() -> Any? {
            return option?.accessibilityStatus(selected: isChosen)
        }
        
        public func morphHoldDidChange(_ isHeld: Bool) {
            (self.sticker as? StarsStickerView)?.overridePlayValue = isHeld ? true : nil
        }
        
        public func set(option: GiftOptionsRowItem.Option, context: (any AccountContextProtocol), selected: Bool, profileCardColor: NSColor? = nil, isGiftingCatalog: Bool = false, animated: Bool, callback:@escaping(GiftOptionsRowItem.Option, (() -> NSView?)?)->Void) {

            // The morph hides this cell while it stands in for the opened gift (holdSource). Table/grid
            // reuse can hand a still-hidden cell to a DIFFERENT gift on reload, which would make that gift
            // vanish; whenever the cell takes a different gift, force it visible so it never stays stuck.
            if option.gift?.id != self.option?.gift?.id {
                self.isHidden = false
            }
            self.option = option
            self.isChosen = selected
            self.isGiftingCatalog = isGiftingCatalog
            let collectibleBackdrop = option.gift.flatMap(UniqueGiftBackgroundContent.init(gift:))
            let solidCollectible = collectibleBackdrop != nil && !option.profileGrid && !isGiftingCatalog
            let solidFill = solidCollectible ? option.badge.flatMap { badge in badge.colors.last?.mixedWith(badge.colors[0], alpha: 0.8) } : nil
            let surfaceBackgroundColor = profileCardColor ?? theme.colors.background
            self.surfaceView.backgroundColor = (option.profileGrid && collectibleBackdrop != nil ? theme.colors.background : surfaceBackgroundColor).cgColor

            let usesGlass = System.liquidGlass && !solidCollectible
            self.surfaceView.isHidden = usesGlass
            self.layer?.masksToBounds = !usesGlass && option.badge == nil
            if usesGlass {
                let glassAppearance: LiquidGlassAppearance = profileCardColor != nil ? .forceDark : theme.appearance.glassAppearance
                let current: LiquidGlassView
                if let view = self.glassView {
                    current = view
                } else {
                    current = LiquidGlassView(frame: bounds, cornerRadius: giftTileCornerRadius, hasShadow: false, forceAppearance: glassAppearance, retintsInPlace: true)
                    current.isEventLess = true
                    addSubview(current, positioned: .below, relativeTo: nil)
                    self.glassView = current
                }
                if current.forceAppearance != glassAppearance {
                    current.forceAppearance = glassAppearance
                }
                let tint = collectibleBackdrop?.colors.cardGlassTint
                current.customTint = (isGiftingCatalog ? tint?.withAlphaComponent(0.65) : tint) ?? surfaceBackgroundColor.withAlphaComponent(0.5)
            } else if let view = self.glassView {
                view.removeFromSuperview()
                self.glassView = nil
            }

            self.setSingle(handler: { [weak self] _ in
                callback(option, { [weak self] in self })
            }, for: .Click)
            
            
            
            let stickerSide: CGFloat = isGiftingCatalog ? 88 : 80
            sticker.setFrameSize(NSMakeSize(stickerSide, stickerSide))
            if let file = option.file {
                let playback: StarsStickerPlayback = option.nativePayment != nil && file.isAnimatedSticker ? .lastFrame : .previewFrames
                (self.sticker as? StarsStickerView)?.updateStarsSticker(file: file, size: self.sticker.frame.size, context: context, colors: [], playback: playback, animated: false)
            }
            
            self.sticker.isHidden = option.file == nil
            
            if let image = option.image {
                let current: ImageView
                if let view = self.imageView {
                    current = view
                } else {
                    current = ImageView()
                    self.addSubview(current)
                    self.imageView = current
                    current.isEventLess = true
                    current.isAccessibilityDecorative = true
                }
                current.image = image
                current.sizeToFit()
            } else if let view = self.imageView {
                performSubviewRemoval(view, animated: false)
                self.imageView = nil
            }
            
            if let text = option.text {
                let current: TextView
                if let view = self.textView {
                    current = view
                } else {
                    current = TextView()
                    self.addSubview(current)
                    self.textView = current
                    current.userInteractionEnabled = false
                    current.isSelectable = false
                    current.isAccessibilityDecorative = true
                }
                let textLayout = TextViewLayout(text, alignment: .center)
                textLayout.measure(width: .greatestFiniteMagnitude)
                current.update(textLayout)
            } else if let view = self.textView {
                performSubviewRemoval(view, animated: false)
                self.textView = nil
            }
            
            if let peer = option.peer {
                let current: AvatarControl
                if let view = self.avatarView {
                    current = view
                } else {
                    current = AvatarControl(font: .avatar(8))
                    current.setFrameSize(20, 20)
                    self.addSubview(current)
                    self.avatarView = current
                    current.userInteractionEnabled = false
                }
                current.setPeer(account: context.account, peer: peer._asPeer())
            } else if let avatarView {
                performSubviewRemoval(avatarView, animated: false)
                self.avatarView = nil
            }
            
            switch option.priceBadge != nil ? .none : option.type {
            case .price(let string):
                
                if let view = self.starPriceView {
                    performSubviewRemoval(view, animated: false)
                    self.starPriceView = nil
                }
                
                
                let current: PriceView
                if let view = self.priceView {
                    current = view
                } else {
                    current = PriceView(frame: .zero)
                    self.addSubview(current)
                    self.priceView = current
                }
                let priceFont = isGiftingCatalog ? NSFont.semibold(11) : .medium(.text)
                let priceLayout = TextViewLayout(.initialize(string: string, color: option.gift?.unique != nil ? .white : theme.colors.accent, font: priceFont))
                priceLayout.measure(width: .greatestFiniteMagnitude)
                let fill = solidFill ?? (option.gift?.unique != nil ? NSColor.white.withAlphaComponent(0.2) : theme.colors.accent.withAlphaComponent(0.2))
                current.update(text: priceLayout, fill: fill, usesGlass: usesGlass && (isGiftingCatalog || option.nativeStarUniqueGift?.isListedOnchain == true), minimumHeight: isGiftingCatalog ? 30 : 0)
                
            case let .stars(int64, plain, addPlus, _):
                if let view = self.priceView {
                    performSubviewRemoval(view, animated: false)
                    self.priceView = nil
                }
                
                let current: StarPriceView
                if let view = self.starPriceView {
                    current = view
                } else {
                    current = StarPriceView(frame: .zero)
                    self.addSubview(current)
                    self.starPriceView = current
                }
                
                if let view = self.onlyTonView {
                    performSubviewRemoval(view, animated: false)
                    self.onlyTonView = nil
                }
                
                current.effect.isHidden = plain
                
                let attr = NSMutableAttributedString()
                let catalogStars = isGiftingCatalog && !plain
                let priceColor: NSColor = plain ? .white : GOLD
                let iconColor = catalogStars ? theme.contentFilter.apply(NSColor(0xFFBE27)) : priceColor
                let priceFont = isGiftingCatalog ? NSFont.semibold(11) : .medium(.text)
                if option.nativeStarGift?.native.generic?.isAuction == true, option.nativeStarGift?.native.generic?.soldOut == nil {
                    attr.append(
                        string: strings().starGiftOptionJoin,
                        color: priceColor,
                        font: priceFont
                    )
                } else {
                    attr.append(string: "\(clown_space)\(int64.separatedNumber)" + (addPlus ? "+" : ""), color: priceColor, font: priceFont)
                    attr.insertEmbedded(.embeddedAnimated(LocalAnimatedSticker.star_currency_mono.file, color: iconColor), for: clown)
                }
                let priceLayout = TextViewLayout(attr)
                priceLayout.measure(width: .greatestFiniteMagnitude)
                let fill = solidFill ?? (catalogStars
                    ? theme.contentFilter.apply(NSColor(0xFFC83D)).withAlphaComponent(theme.colors.isDark ? 0.10 : 0.20)
                    : priceColor.withAlphaComponent(0.20))
                current.update(text: priceLayout, context: context, fill: fill, usesGlass: usesGlass && (isGiftingCatalog || (plain && option.nativeStarUniqueGift != nil)), minimumHeight: isGiftingCatalog ? 30 : 0, catalogStars: catalogStars)
            case .none:
                if let view = self.priceView {
                    performSubviewRemoval(view, animated: false)
                    self.priceView = nil
                }
                if let view = self.starPriceView {
                    performSubviewRemoval(view, animated: false)
                    self.starPriceView = nil
                }
                if let view = self.onlyTonView {
                    performSubviewRemoval(view, animated: false)
                    self.onlyTonView = nil
                }
            }
            
            if let badge = option.badge {
                let current: GiftRibbonView
                if let view = badgeView {
                    current = view
                } else {
                    current = GiftRibbonView(frame: .zero)
                    addSubview(current, positioned: .above, relativeTo: sticker)
                    badgeView = current
                }
                current.setFrameSize(GiftRibbonView.cardSize)
                current.update(text: badge.text, colors: badge.colors, textColor: badge.textColor, direction: badge.direction, glass: usesGlass)
            } else if let view = badgeView {
                performSubviewRemoval(view, animated: false)
                badgeView = nil
            }

            if option.invisible {
                let current: InvisibleView
                if let view = self.invisibleView {
                    current = view
                } else {
                    current = InvisibleView(frame: NSMakeRect(0, 0, 30, 30))
                    addSubview(current)
                    self.invisibleView = current
                }
            } else if let view = self.invisibleView {
                performSubviewRemoval(view, animated: false)
                self.invisibleView = nil
            }
            
            
            if let content = collectibleBackdrop {
                if self.uniqueBackground == nil {
                    let current = UniqueGiftBackgroundView(frame: bounds.insetBy(dx: GiftOptionsRowItem.tileSurfaceInset, dy: GiftOptionsRowItem.tileSurfaceInset))
                    self.addSubview(current, positioned: .below, relativeTo: sticker)
                    self.uniqueBackground = current
                }
                self.uniqueBackgroundContent = content
                self.uniqueBackgroundContext = context
            } else {
                if let view = self.uniqueBackground {
                    performSubviewRemoval(view, animated: false)
                    self.uniqueBackground = nil
                }
                self.uniqueBackgroundContent = nil
                self.uniqueBackgroundContext = nil
            }
            
            if option.pinned {
                let current: ImageView
                if let view = self.pinnedView {
                    current = view
                } else {
                    current = ImageView()
                    current.isAccessibilityDecorative = true
                    self.pinnedView = current
                    addSubview(current)
                }
                current.image = TelegramThemeHooks.shared.image(.iconChatListPinned).precomposed(.white)
                current.sizeToFit()
            } else if let view = self.pinnedView {
                performSubviewRemoval(view, animated: animated)
                self.pinnedView = nil
            }
            
            
            if let starsPrice = option.starsPrice {
                let current: InteractiveTextView
                if let view = self.starsPrice {
                    current = view
                } else {
                    current = InteractiveTextView()
                    current.userInteractionEnabled = false
                    self.starsPrice = current
                    addSubview(current)
                }
                current.set(text: starsPrice, context: context)
            } else if let view = self.starsPrice {
                performSubviewRemoval(view, animated: animated)
                self.starsPrice = nil
            }
            
            if let priceBadge = option.priceBadge {
                let current: PriceBadgeView
                if let view = self.priceBadgeView {
                    current = view
                } else {
                    current = PriceBadgeView(frame: .zero)
                    self.priceBadgeView = current
                    addSubview(current)
                }
                
                current.update(priceBadge, context: context, usesGlass: usesGlass && isGiftingCatalog, minimumHeight: isGiftingCatalog ? 30 : 0)
            } else if let view = self.priceBadgeView {
                performSubviewRemoval(view, animated: animated)
                self.priceBadgeView = nil
            }
            
            if option.nativeProfileGift?.gift.unique?.resellForTonOnly == true || option.nativeStarUniqueGift?.resellForTonOnly == true {
                let current: OnlyTonView
                if let view = self.onlyTonView {
                    current = view
                } else {
                    current = OnlyTonView(frame: NSMakeRect(4, 4, 30, 30))
                    self.onlyTonView = current
                    addSubview(current)
                }
                let side: CGFloat = isGiftingCatalog ? 24 : 30
                current.setFrameSize(side, side)
                current.update(usesGlass: usesGlass && (isGiftingCatalog || option.nativeStarUniqueGift != nil), fill: solidFill)
            } else if let view = self.onlyTonView {
                performSubviewRemoval(view, animated: animated)
                self.onlyTonView = nil
            }
            
            if option.limitDatePurchase != nil {
                let current: ImageView
                if let view = self.limitDatePurchase {
                    current = view
                } else {
                    current = ImageView()
                    current.isAccessibilityDecorative = true
                    self.limitDatePurchase = current
                    addSubview(current)
                }
                current.image = TelegramThemeHooks.shared.image(.iconStarGiftLock).precomposed(theme.colors.redUI)
                current.sizeToFit()
            } else if let view = self.limitDatePurchase {
                performSubviewRemoval(view, animated: animated)
                self.limitDatePurchase = nil
            }
            
            if selected {
                let current: View
                if let view = selectionView {
                    current = view
                } else {
                    current = View()
                    addSubview(current)
                    self.selectionView = current
                    current.layer?.cornerRadius = giftTileCornerRadius - 2
                }
                current.layer?.borderColor = theme.colors.background.cgColor
                current.layer?.borderWidth = 3
                
                if animated {
                    current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                }
            } else if let selectionView {
                performSubviewRemoval(selectionView, animated: animated)
                self.selectionView = nil
            }
            
            let premiumSelection = (option.gift?.generic?.flags.contains(.requiresPremium) == true || option.gift?.generic?.isAuction == true) && option.nativeStarGift != nil && option.badge != nil && option.nativeStarGift?.native.generic?.soldOut == nil
            
            
            if premiumSelection, let badge = option.badge {
                let current: View
                if let view = premiumSelectView {
                    current = view
                } else {
                    current = View()
                    addSubview(current, positioned: .below, relativeTo: badgeView)
                    self.premiumSelectView = current
                    current.layer?.cornerRadius = giftTileCornerRadius
                }
                current.layer?.borderColor = badge.colors[0].cgColor
                current.layer?.borderWidth = 1
                
            } else if let premiumSelectView {
                performSubviewRemoval(premiumSelectView, animated: animated)
                self.premiumSelectView = nil
            }
            
            
            if let badge = option.badge, badge.outline, !usesGlass {
                let current: ImageView
                if let view = self.badgeOutlineView {
                    current = view
                } else {
                    current = ImageView()
                    current.isAccessibilityDecorative = true
                    addSubview(current, positioned: .below, relativeTo: self.badgeView)
                    self.badgeOutlineView = current
                }
                                
                let ribbon = ribbonOutlineImage(color: theme.colors.listBackground)
                
                current.image = ribbon
                
                current.sizeToFit()
            } else if let view = badgeOutlineView {
                performSubviewRemoval(view, animated: false)
                self.badgeOutlineView = nil
            }
            
            if let toggleSelect = option.toggleSelect {
                
                let unselected: CGImage = theme.icons.chatToggleUnselected
                let selected: CGImage = theme.icons.chatToggleSelected

                let current: SelectingControl
                if let view = self.toggleSelect {
                    current = view
                } else {
                    current = SelectingControl(unselectedImage: unselected, selectedImage: selected)
                    current.isAccessibilityDecorative = true
                    current.scaleOnClick = true
                    addSubview(current)
                    self.toggleSelect = current
                }
                current.update(unselectedImage: unselected, selectedImage: selected, selected: toggleSelect, animated: animated)
                current.userInteractionEnabled = false
            } else if let view = self.toggleSelect {
                performSubviewRemoval(view, animated: animated)
                self.toggleSelect = nil
            }
            
            needsLayout = true
        }
        
        public override func layout() {
            super.layout()
            let isMarketplace = option?.nativeStarUniqueGift != nil
            var offset: CGFloat = 0
            if let starsPrice {
                starsPrice.centerX(y: frame.height - starsPrice.frame.height - 10)
                offset += starsPrice.frame.height + 10
            }

            if let priceView {
                priceView.centerX(y: frame.height - priceView.frame.height - 10 - offset)
            }
            if let starPriceView {
                starPriceView.centerX(y: frame.height - starPriceView.frame.height - 10 - offset)
            }

            if isGiftingCatalog {
                sticker.centerX(y: 16)
            } else if isMarketplace, let footer = (priceView as NSView?) ?? starPriceView {
                let artworkY = floorToScreenPixels(max(0, (footer.frame.minY - sticker.frame.height) / 2))
                sticker.centerX(y: artworkY)
            } else if starsPrice != nil || starPriceView != nil || priceView != nil {
                sticker.centerX(y: 5)
            } else {
                sticker.center()
            }
            textView?.centerX(y: sticker.frame.maxY + 5)
            if let badgeView {
                badgeView.frame = GiftRibbonView.cardFrame(in: bounds.size)
            }
            
            if let toggleSelect {
                toggleSelect.setFrameOrigin(NSMakePoint(5, 5))
            }
            
            if let badgeOutlineView {
                badgeOutlineView.setFrameOrigin(frame.width - badgeOutlineView.frame.width + 6.5, -4)
            }
            
            for view in [onlyTonView as NSView?, avatarView, pinnedView, limitDatePurchase].compactMap({ $0 }) {
                view.setFrameOrigin(NSMakePoint(4, 4))
            }
            invisibleView?.center()
            let surfaceInset = GiftOptionsRowItem.tileSurfaceInset
            let surfaceFrame = bounds.insetBy(dx: surfaceInset, dy: surfaceInset)
            if let uniqueBackground, let content = uniqueBackgroundContent, let context = uniqueBackgroundContext {
                let patternOnly = glassView != nil && option?.profileGrid == true
                uniqueBackground.frame = patternOnly ? bounds : surfaceFrame
                uniqueBackground.update(context: context, content: content, style: .item(giftCenterY: sticker.frame.midY - uniqueBackground.frame.minY, cornerRadius: giftTileCornerRadius, patternOnly: patternOnly))
            }
            
            surfaceView.frame = surfaceFrame
            glassView?.frame = bounds
            
            if let selectionView {
                selectionView.frame = bounds.insetBy(dx: 3, dy: 3)
            }
            if let premiumSelectView {
                premiumSelectView.frame = bounds.insetBy(dx: 1, dy: 1)
            }
            
            if let imageView {
                imageView.centerX(y: 20)
                if let textView {
                    textView.centerX(y: frame.height - textView.frame.height - 20)
                }
            } else {
                textView?.centerX(y: sticker.frame.maxY + 5)
            }
            
            
            if let priceBadgeView {
                priceBadgeView.centerX(y: frame.height - priceBadgeView.frame.height - 10)
            }
        }
    }
    
    private let content = View()
    
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(content)
        
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func set(item: TableRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        
        
        guard let item = item as? GiftOptionsRowItem else {
            return
        }

        let allowsTileOverflow = System.liquidGlass || item.options.contains { $0.badge != nil || $0.nativeStarUniqueGift != nil }
        layer?.masksToBounds = !allowsTileOverflow
        layer?.zPosition = allowsTileOverflow ? CGFloat(item.index) : 0
        containerView.layer?.masksToBounds = !allowsTileOverflow
        content.layer?.masksToBounds = !allowsTileOverflow
        if allowsTileOverflow, item.viewType == .legacy {
            containerView.layer?.mask = nil
        }

        let itemSize = NSMakeSize(item.tileWidth(in: content.frame.width), content.frame.height)

        while self.content.subviews.count > item.options.count {
            self.content.subviews.last?.removeFromSuperview()
        }
        while self.content.subviews.count < item.options.count {
            self.content.addSubview(OptionView(frame: itemSize.bounds))
        }
        
        layout()
        
        for (i, subview) in content.subviews.enumerated() {
            let view = subview as? OptionView
            if view?.option?.gift?.id != item.options[i].gift?.id {
                if animated {
                    view?.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.35)
                }
            }
            view?.set(option: item.options[i], context: item.context, selected: item.options[i].gift == item.selected && item.selected != nil, profileCardColor: item.surfaceBackgroundColor, isGiftingCatalog: item.isGiftingCatalog, animated: animated, callback: item.callback)
        }
        
    }
    
    public override var backdorColor: NSColor {
        guard let item = item as? GiftOptionsRowItem else {
            return .clear
        }
        return item.viewType == .legacy ? .clear : super.backdorColor
    }
    
    public override func layout() {
        super.layout()
        
        guard let item = item as? GiftOptionsRowItem else {
            return
        }
        
        content.frame = containerView.bounds.insetBy(dx: 0, dy: 0)
        
        let itemSize = NSMakeSize(item.tileWidth(in: content.frame.width), content.frame.height)
        var x: CGFloat = item.inset.left

        for (_, subview) in content.subviews.enumerated() {
            let view = subview as? OptionView
            view?.setFrameSize(itemSize)
            subview.setFrameOrigin(x, 0)
            x += subview.frame.width + GiftOptionsRowItem.tileSpacing
        }
    }
}
