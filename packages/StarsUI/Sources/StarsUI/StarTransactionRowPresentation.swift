import Cocoa
import Foundation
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
import FoundationUtils
import InputView
import InputTextView
import InlineStickerLayer

extension StarsContext.State.Transaction {
    var outgoingTonTitle: String? {
        guard self.count.currency == .ton, self.count.amount < .zero, let title = self.title, !title.isEmpty else { return nil }
        return title
    }

    var outgoingTonStatus: String? {
        guard self.count.currency == .ton, self.count.amount < .zero else { return nil }
        if self.flags.contains(.isFailed) {
            return L.monetization.transactionFailed
        }
        if self.flags.contains(.isPending) {
            return L.monetization.transactionPending
        }
        return nil
    }
}

public struct StarTransactionRowPresentation {
    public let title: String
    public let date: String
    public let detail: String?

    public init(_ transaction: Star_Transaction) {
        let name: String

        switch transaction.type.source {
        case .appstore:
            name = L.star.listTransactionAppStore
        case .fragment:
            name = L.star.listTransactionFragment
        case .playmarket:
            name = L.star.listTransactionPlayMarket
        case .peer:
            if !transaction.native.media.isEmpty {
                name = L.stars.transactionMediaPurchase
            } else {
                name = transaction.peer?._asPeer().displayTitle ?? ""
            }
        case .premiumbot:
            name = L.star.listTransactionPremiumBot
        case .ads:
            name = L.star.listTransactionAds
        case .unknown:
            name = transaction.native.outgoingTonTitle ?? L.star.listTransactionUnknown
        case .apiLimitExtension:
            name = L.stars.introTransactionTelegramBotApiTitle
        }

        var date = stringForFullDate(timestamp: transaction.date)
        if transaction.native.flags.contains(.isRefund) {
            date += " — \(L.star.listRefund)"
        }
        if let status = transaction.native.outgoingTonStatus {
            date += " — \(status)"
        }

        var descString: String? = nil
        if transaction.native.flags.contains(.isStarGiftResale)  {
            descString = transaction.amount.value < 0 ? L.star.transactionGiftPurchase : L.star.transactionGiftSale
        } else if transaction.native.flags.contains(.isStarGiftAuctionBid)  {
            descString = L.stars.transactionGiftAuctionBid
        } else if let count = transaction.native.paidMessageCount {
            descString = L.star.transactionMessageFee(Int(count))
        } else if let premiumGiftMonths = transaction.native.premiumGiftMonths {
            descString = L.stars.transactionPremiumFor(Int(premiumGiftMonths))
        }  else if let commission = transaction.native.starrefCommissionPermille {
            descString = L.stars.transactionCommission("\(commission.decemial.string)%")
        } else if !transaction.native.media.isEmpty {
            switch transaction.native.peer {
            case let .peer(peer):
                descString = peer._asPeer().displayTitle
            default:
                break
            }
        } else if transaction.native.giveawayMessageId != nil {
            descString = L.stars.transactionReceivedPrize
        } else if transaction.native.starGift != nil {
            descString = L.stars.transactionGift
        } else if let floodskipNumber = transaction.native.floodskipNumber {
            descString = L.star.transactionBroadcastMessages(Int(floodskipNumber)).replacingOccurrences(of: "\(floodskipNumber)", with: floodskipNumber.formattedWithSeparator)
        } else {
            if transaction.native.flags.contains(.isGift) {
                descString = L.stars.transactionReceivedGift
            } else if transaction.native.flags.contains(.isReaction) {
                descString = L.stars.transactionPaidReaction
            } else if let period = transaction.native.subscriptionPeriod {
                if period == 30 * 24 * 60 * 60 {
                    descString = L.stars.subscriptionPeriodMonthly
                } else if period == 7 * 24 * 60 * 60 {
                    descString = L.stars.subscriptionPeriodWeekly
                } else if period == 1 * 24 * 60 * 60 {
                    descString = L.stars.subscriptionPeriodDaily
                } else {
                    descString = L.stars.subscriptionPeriodUnknown
                }
            } else {
                if let desc = transaction.native.description {
                    descString = desc
                } else {
                    if transaction.amount.value > 0 {
                        if transaction.native.flags.contains(.isRefund) {
                            descString = L.star.listRefund
                        } else {
                            descString = L.stars.transactionTopUp
                        }
                    } else {
                        descString = ""
                    }
                }
            }

        }
        self.title = name
        self.date = date
        self.detail = descString
    }
}
