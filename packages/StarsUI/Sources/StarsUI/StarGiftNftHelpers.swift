import Cocoa
import Foundation
import TGUIKit
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import Localization
import ColorPalette
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import AvatarUI
import ModalAlerts
import TelegramMediaUtils
import TelegramMedia
import CurrencyFormat
import InlineStickerLayer
import LoomCore
import LoomUI

extension StarGift.UniqueGift.Attribute.Rarity {
    public var badgeText: String {
        switch self {
        case let .permille(value):
            if value == 0 {
                return "<0.1%"
            }
            let percent = Double(value) / 10.0
            if percent.truncatingRemainder(dividingBy: 1) == 0 {
                return "\(Int(percent))%"
            } else {
                return String(format: "%.1f%%", percent)
            }
        case .rare:
            return L.gift.uniqueRarityRare
        case .epic:
            return L.gift.uniqueRarityEpic
        case .legendary:
            return L.gift.uniqueRarityLegendary
        case .uncommon:
            return L.gift.uniqueRarityUncommon
        }
    }

    public var badgeColor: NSColor? {
        switch self {
        case .permille:
            return nil
        case .rare:
            return NSColor(0x25A3B9)
        case .epic:
            return NSColor(0xAF52DE)
        case .legendary:
            return NSColor(0xD57E32)
        case .uncommon:
            return NSColor(0x22B447)
        }
    }
}

extension ProfileGiftsContext.State.StarGift {
    public static func placeholder(gift: StarGift.UniqueGift) -> ProfileGiftsContext.State.StarGift {
        return .init(gift: .unique(gift), reference: nil, fromPeer: nil, date: 0, text: nil, entities: nil, nameHidden: false, savedToProfile: false, pinnedToTop: false, convertStars: nil, canUpgrade: false, canExportDate: nil, upgradeStars: nil, transferStars: nil, canTransferDate: nil, canResaleDate: nil, collectionIds: nil, prepaidUpgradeHash: nil, upgradeSeparate: false, dropOriginalDetailsStars: nil, number: nil, isRefunded: false, canCraftAt: nil)
    }
}

public func makeGiftOriginalInfoString(_ gift: StarGift.UniqueGift, peerMap: [PeerId: EnginePeer], context: (any AccountContextProtocol)) -> NSAttributedString? {
    for attr in gift.attributes {
        switch attr {
        case let .originalInfo(senderPeerId, recipientPeerId, date, text, entities):
            let senderName = senderPeerId.flatMap { peerMap[$0]?._asPeer().displayTitle }
            let recipientName = peerMap[recipientPeerId]?._asPeer().displayTitle ?? ""
            let dateString = stringForMediumDate(timestamp: date)
            let string = NSMutableAttributedString()
            let originalId = UUID().uuidString
            let recipientId = UUID().uuidString
            let senderId = UUID().uuidString

            if let text {
                let attributedText = (AppActions.perform(.starsApplyMessageEntities, context, (entities ?? [], text, 13, { _, _, _, _ in }, nil, false, false)) ?? NSAttributedString()).mutableCopy() as! NSMutableAttributedString
                let format = senderName != nil ? L.gift.uniqueOriginalInfoSenderWithText(senderId, recipientId, dateString, originalId) : L.gift.uniqueOriginalInfoWithText(recipientId, dateString, originalId)
                string.append(string: format, color: theme.colors.text, font: .normal(.text))
                let range = string.string.nsstring.range(of: originalId)
                if range.location != NSNotFound {
                    string.replaceCharacters(in: range, with: attributedText)
                }
            } else {
                let format = senderName != nil ? L.gift.uniqueOriginalInfoSender(senderId, recipientId, dateString) : L.gift.uniqueOriginalInfo(recipientId, dateString)
                string.append(string: format, color: theme.colors.text, font: .normal(.text))
            }

            let recipientRange = string.string.nsstring.range(of: recipientId)
            if recipientRange.location != NSNotFound {
                string.addAttribute(.link, value: recipientPeerId, range: recipientRange)
                string.addAttribute(.foregroundColor, value: theme.colors.accent, range: recipientRange)
                string.replaceCharacters(in: recipientRange, with: recipientName)
            }

            if let senderPeerId, let senderName {
                let senderRange = string.string.nsstring.range(of: senderId)
                if senderRange.location != NSNotFound {
                    string.addAttribute(.link, value: senderPeerId, range: senderRange)
                    string.addAttribute(.foregroundColor, value: theme.colors.accent, range: senderRange)
                    string.replaceCharacters(in: senderRange, with: senderName)
                }
            }
            return string
        default:
            break
        }
    }
    return nil
}

extension StarGift.UniqueGift {
    public func resellStars(_ context: (any AccountContextProtocol)) -> CurrencyAmount? {
        if let value = self.resellAmounts?.first(where: { $0.currency == .stars }) {
            return value
        } else if let ton = self.resellAmounts?.first(where: { $0.currency == .ton }) {
            let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
            let tons = Double(ton.amount.value) / 1_000_000_000
            let usdAmount = tons * usdRate
            return .init(amount: .init(value: Int64(usdAmount / 0.013), nanos: 0), currency: .stars)
        } else {
            return nil
        }
    }

    public var resell: CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == (resellForTonOnly ? .ton : .stars) })
    }

    public func resell(_ currency: CurrencyAmount.Currency) -> CurrencyAmount? {
        return self.resellAmounts?.first(where: { $0.currency == currency })
    }
}

public func makeStarGiftAttributesFooter(gift: StarGift.UniqueGift, includeValue: Bool = true) -> ModalAlertData.Footer {
    StarGiftAttributesFooter.footer(gift: gift, includeValue: includeValue)
}

func transferAttributeRows(gift unique: StarGift.UniqueGift, includeValue: Bool) -> [ModalAlertData.TableRow] {
    var rows: [ModalAlertData.TableRow] = unique.attributes.compactMap { attribute -> ModalAlertData.TableRow? in
        switch attribute {
        case .model(let name, _, let rarity, _):
            return .init(title: L.gift.uniqueModel, value: name, badge: .init(text: rarity.badgeText, color: rarity.badgeColor))
        case .pattern(let name, _, let rarity):
            return .init(title: L.gift.uniqueSymbol, value: name, badge: .init(text: rarity.badgeText, color: rarity.badgeColor))
        case .backdrop(let name, _, _, _, _, _, let rarity):
            return .init(title: L.gift.uniqueBackdrop, value: name, badge: .init(text: rarity.badgeText, color: rarity.badgeColor))
        default:
            return nil
        }
    }

    if let valueAmount = unique.valueAmount, let currency = unique.valueCurrency, includeValue {
        rows.append(.init(title: L.starGift.valueRowLabel, value: formatCurrencyAmount(valueAmount, currency: currency)))
    }
    return rows
}

public enum StarGiftNftSource: Equatable {
    case preview(EnginePeer, StarGiftUpgradePreview)
    case previewWear(EnginePeer, StarGift.UniqueGift)
    case upgrade(EnginePeer, StarGiftUpgradePreview, StarGiftReference)
    case giftUpgrade(EnginePeer, StarGiftUpgradePreview, prepaidUpgradeHash: String)
    case quickLook(EnginePeer?, StarGift.UniqueGift)
    case craftSuccess(StarGift.UniqueGift)
    case aboutCraft(StarGift.UniqueGift, fromManualShow: Bool)
    case crafting(StarGift.UniqueGift)

    public var attributes: [StarGift.UniqueGift.Attribute] {
        switch self {
        case let .preview(_, attributes):
            return attributes.attributes
        case let .upgrade(_, attributes, _):
            return attributes.attributes
        case let .giftUpgrade(_, attributes, _):
            return attributes.attributes
        case let .quickLook(_, gift):
            return gift.attributes
        case let .craftSuccess(gift):
            return gift.attributes
        case let .previewWear(_, gift):
            return gift.attributes
        case let .aboutCraft(gift, _):
            return gift.attributes
        case let .crafting(gift):
            return gift.attributes
        }
    }

    public var isQuickLook: Bool {
        switch self {
        case .quickLook, .craftSuccess:
            return true
        default:
            return false
        }
    }

    public var isCrafting: Bool {
        switch self {
        case .aboutCraft, .crafting:
            return true
        default:
            return false
        }
    }

    public var craftGift: StarGift.UniqueGift? {
        switch self {
        case let .aboutCraft(gift, _):
            return gift
        case let .crafting(gift):
            return gift
        default:
            return nil
        }
    }

    public var peer: EnginePeer? {
        switch self {
        case .preview(let enginePeer, _):
            return enginePeer
        case .previewWear(let enginePeer, _):
            return enginePeer
        case .upgrade(let enginePeer, _, _):
            return enginePeer
        case .giftUpgrade(let enginePeer, _, _):
            return enginePeer
        case .quickLook(let enginePeer, _):
            return enginePeer
        case .aboutCraft, .crafting, .craftSuccess:
            return nil
        }
    }

    public var isWearing: Bool {
        switch self {
        case .previewWear:
            return true
        default:
            return false
        }
    }
}

public struct GiftPinnedInfo: Equatable {
    public var pinnedInfo: Bool
    public var reference: StarGiftReference
    public init(pinnedInfo: Bool, reference: StarGiftReference) {
        self.pinnedInfo = pinnedInfo
        self.reference = reference
    }
}
