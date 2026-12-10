import Cocoa
import Foundation
import IdentifiedEquatable
import LoomNative
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import HiddenChatHooks
import InputDataUI
import AvatarUI
import ModalAlerts
import TelegramMediaUtils
import TelegramMedia
import TelegramMediaResources
import CurrencyFormat
import SceneEffects
import InAppPurchaseManager
import ObjcUtils
import DateUtils
import UniqueGiftBackground
import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer
import LoomUI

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

func starsBundleStickerFile(_ name: String) -> TelegramMediaFile {
    let resource = LocalBundleResource(name: name, ext: "tgs")
    return TelegramMediaFile(fileId: MediaId(namespace: 0, id: MediaId.Id(resource.name.hashValue)), partialReference: nil, resource: resource, previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "application/x-tgsticker", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil), .Animated, .FileName(fileName: "telegram-animoji.tgs")], alternativeRepresentations: [])
}

func starsBestGiftStickerFile(starsAmount: Int64) -> TelegramMediaFile {
    if starsAmount < 1000 {
        return starsBundleStickerFile("premium_gift_3")
    } else if starsAmount < 2500 {
        return starsBundleStickerFile("premium_gift_6")
    } else {
        return starsBundleStickerFile("premium_gift_12")
    }
}

func starsBestGiftStickerFile(tonAmount: Int64) -> TelegramMediaFile {
    if tonAmount <= 10 * 1_000_000_000 {
        return starsBundleStickerFile("ton_gift_green")
    } else if tonAmount <= 50 * 1_000_000_000 {
        return starsBundleStickerFile("ton_gift_blue")
    } else {
        return starsBundleStickerFile("ton_gift_red")
    }
}

public struct PremiumPaymentOption : Equatable {
    public var title: String
    public var desc: String
    public var total: String
    public var discount: String?
    public var months: Int32
    
    public var product: PremiumGiftProduct
    public var starProduct: PremiumGiftProduct?
    
    var mediaFile: TelegramMediaFile {
        switch months {
        case 12:
            return starsBundleStickerFile("premium_gift_12")
        case 6:
            return starsBundleStickerFile("premium_gift_6")
        case 3:
            return starsBundleStickerFile("premium_gift_3")
        default:
            return starsBundleStickerFile("premium_gift_3")
        }
    }
    
    public var text: NSAttributedString {
        let attr = NSMutableAttributedString()
        attr.append(string: self.title, color: theme.colors.text, font: .medium(.text))
        attr.append(string: "\n")
        attr.append(string: L.stickers.premium, color: theme.colors.text, font: .normal(.text))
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
    var accessibilityTitle: String {
        if let gift = self.gift {
            switch gift {
            case let .generic(gift):
                if let title = gift.title, !title.isEmpty {
                    return title
                }
                if let emoji = gift.file.accessibilityEmoji {
                    return "\(L.voiceOver.commonGift), \(emoji)"
                }
                return L.voiceOver.commonGift
            case let .unique(gift):
                return "\(gift.title) #\(gift.number)"
            }
        }
        if let text = self.text?.string, !text.isEmpty {
            return text.replacingOccurrences(of: "\n", with: " ")
        }
        return L.voiceOver.commonGift
    }

    func accessibilityStatus(selected: Bool, displayedPrice: String? = nil) -> String? {
        var parts: [String] = []
        switch type {
        case let .price(string):
            if priceBadge == nil {
                parts.append(displayedPrice ?? string)
            }
        case let .stars(amount, _, addPlus, _):
            if nativeStarGift?.native.generic?.isAuction == true, nativeStarGift?.native.generic?.soldOut == nil {
                parts.append(L.starGift.optionJoin)
            } else {
                let price = L.star.listItemCount(Int(amount))
                parts.append(addPlus ? L.voiceOver.giftPriceFrom(price) : price)
            }
        case .none:
            break
        }
        if let starProduct = nativePayment?.starProduct {
            parts.append(L.gift.premiumPayOrStars(L.star.listItemCount(Int(starProduct.giftOption.amount))))
        }
        if let priceBadge {
            let amount = priceBadge.string.replacingOccurrences(of: clown, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            parts.append("\(amount) \(L.voiceOver.commonStars)")
        }
        if let badge, !accessibilityTitle.contains(badge.text) {
            parts.append(badge.text)
        }
        if let generic = gift?.generic, generic.upgradeStars != nil {
            parts.append(L.selectGifts.filterUpgradable)
        }
        if let peer {
            parts.append(L.chat.serviceStarGiftFrom(peer._asPeer().displayTitle))
        }
        if pinned {
            parts.append(L.voiceOver.commonPinned)
        }
        if invisible {
            parts.append(L.peerInfo.giftsHidden)
        }
        if limitDatePurchase != nil {
            parts.append(L.voiceOver.commonLocked)
        }
        if let toggleSelect {
            parts.append(toggleSelect ? L.voiceOver.commonSelected : L.voiceOver.commonNotSelected)
        } else if selected {
            parts.append(L.voiceOver.commonSelected)
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }
}

public enum GiftOptionsRowItem {
    public static let tileSpacing: CGFloat = 10
    public static let tileSurfaceInset: CGFloat = 1
    
    public struct Option : ValueEquatable {
        
        public func isValueEqual(to other: Option) -> Bool {
            let lhs = self
            let rhs = other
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
        
        public let priceBadge: NSAttributedString?
        
        public let starsPrice: NSAttributedString?
        let starsPriceLayout: LoomHostTextLayout?
        
        public var nativePayment: PremiumPaymentOption?
        public var nativeStarGift: PeerStarGift?
        public var nativeProfileGift: ProfileGiftsContext.State.StarGift?
        public var nativeStarUniqueGift: StarGift.UniqueGift?
        
        public var gift: StarGift? {
            return nativeStarUniqueGift.flatMap { .unique($0) } ?? nativeStarGift?.native ?? nativeProfileGift?.gift
        }
        
        public static func initialize(_ option: PremiumPaymentOption) -> Option {
            
            let starsPrice: NSAttributedString?
            if let starOption = option.starProduct {
                let price = NSMutableAttributedString()
                
                price.append(string: L.gift.premiumPayOrStars(clown + " " + "\(starOption.giftOption.amount)"), color: GOLD, font: .normal(.small))
                price.insertEmbedded(.embeddedAnimated(starsBundleStickerFile("star_currency_mono"), color: GOLD), for: clown)
                
                starsPrice = price
            } else {
                starsPrice = nil
            }
            
            return .init(file: option.mediaFile, image: nil, colors: [], text: option.text, type: .price(option.total), badge: option.discount.flatMap { .init(text: $0, colors: GiftRibbonPalette.purple, textColor: .white, outline: false )}, peer: nil, invisible: false, pinned: false, toggleSelect: nil, limitDatePurchase: nil, priceBadge: nil, starsPrice: starsPrice, nativePayment: option)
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
                    text: customText ?? (soon ? L.starGift.badgeSoon : L.starGift.badgeAuction),
                    colors: customText != nil ? blueColor : goldColor,
                    textColor: .white,
                    outline: customText == nil
                )
            } else if option.native.generic?.flags.contains(.requiresPremium) == true, option.native.generic?.soldOut == nil {
                if let remains = option.native.generic?.perUserLimit?.remains {
                    badge = .init(
                        text: L.gifting.starGiftBadgeRemaining(Int(remains)),
                        colors: goldColor,
                        textColor: .white,
                        outline: true
                    )
                } else {
                    badge = .init(text: L.premium.limitPremium, colors: goldColor, textColor: .white, outline: true)
                }
            } else if let gift = option.native.generic, gift.soldOut != nil {
                if let availability = gift.availability, availability.resale > 0 {
                    badge = .init(text: L.gift.resale, colors: GiftRibbonPalette.green, textColor: .white, outline: true)
                } else {
                    badge = .init(text: L.gift.soldOut, colors: GiftRibbonPalette.red(isDark: isDark), textColor: .white, outline: false)
                }
            } else if option.native.generic?.availability != nil {
                badge = .init(text: L.star.giftLimited, colors: blueColor, textColor: .white, outline: false)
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
            
            var priceBadge: NSAttributedString? = nil
            
            let badge: Badge?
            if let resellStars = option.gift.unique?.resellStars(context) {
                badge = .init(text: L.gift.sale, colors: GiftRibbonPalette.green, textColor: badgeTextColor, outline: !profileGrid)
                
                let attr = NSMutableAttributedString()
                attr.append(.initialize(string: "\(clown_space)\(resellStars.amount.value.separatedNumber)", color: .white, font: transfrarable ? .semibold(11) : .normal(.text)))
                attr.insertEmbedded(.embeddedAnimated(starsBundleStickerFile("star_currency_mono"), color: .white), for: clown)
                
                priceBadge = NSAttributedString(attributedString: attr)
            } else if let availability = option.gift.generic?.availability {
                badge = .init(text: L.star.transactionAvailabilityOf(1, Int(availability.total).prettyNumber), colors: blueColor, textColor: badgeTextColor, outline: false)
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
            let hiddenChats = FeatureHiddenChatsHooks.context(for: context.account).current
            let fromPeer = option.fromPeer.flatMap { hiddenChats.allowsActivity(from: $0.id) ? $0 : nil }
            return .init(file: file, image: nil, colors: [], text: nil, type: transfrarable ? .price(L.star.nftTransfer) : .none, badge: badge, peer: transfrarable || selected != nil || option.pinnedToTop ? nil : fromPeer, invisible: !transfrarable && selected == nil && !option.savedToProfile, pinned: !transfrarable && selected == nil && option.pinnedToTop, toggleSelect: selected, limitDatePurchase: nil, priceBadge: selected != nil ? nil : priceBadge, nativeProfileGift: option, profileGrid: profileGrid)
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
            if let starsPriceLayout {
                height += starsPriceLayout.size.height + 10
            }
            return height
        }
        public init(file: TelegramMediaFile?, image: CGImage?, colors: [LottieColor], text: NSAttributedString?, type: TypeValue, badge: Badge?, peer: EnginePeer?, invisible: Bool, pinned: Bool, toggleSelect: Bool?, limitDatePurchase: Int32?, priceBadge: NSAttributedString?, starsPrice: NSAttributedString? = nil, nativePayment: PremiumPaymentOption? = nil, nativeStarGift: PeerStarGift? = nil, nativeProfileGift: ProfileGiftsContext.State.StarGift? = nil, nativeStarUniqueGift: StarGift.UniqueGift? = nil, profileGrid: Bool = false) {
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
            self.starsPrice = starsPrice.map(NSAttributedString.init(attributedString:))
            self.starsPriceLayout = starsPrice.flatMap(GiftCardsLoom.alternateStarsLayout)
            self.nativePayment = nativePayment
            self.nativeStarGift = nativeStarGift
            self.nativeProfileGift = nativeProfileGift
            self.nativeStarUniqueGift = nativeStarUniqueGift
        }
    }
}
