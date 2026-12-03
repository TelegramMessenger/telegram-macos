import Cocoa
import Foundation
import TelegramMedia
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
import LocalAnimations
import CurrencyFormat
import SceneEffects
import InAppPurchaseManager
import InlineStickers
import ObjcUtils

public struct PremiumPeriod : Equatable {
    public enum Period : Int32 {
        case month = 1
        case sixMonth = 6
        case year = 12
        case twoYears = 24
    }
    public var period: Period
    public var options: [PremiumPromoConfiguration.PremiumProductOption]
    public var storeProducts: [InAppPurchaseManager.Product]
    public var storeProduct: InAppPurchaseManager.Product?
    public var option: PremiumPromoConfiguration.PremiumProductOption
    
    public static func ==(lhs: PremiumPeriod, rhs: PremiumPeriod) -> Bool {
        return lhs.period == rhs.period
    }
    
    public var titleString: String {
        switch period {
        case .month:
            return L.premium.periodMonthly
        case .year:
            return L.premium.periodAnnual
        case .sixMonth:
            return L.premium.periodSixMonth
        case .twoYears:
            return L.premium.periodTwoYears
        }
    }
    public var priceString: String {
        switch period {
        case .month:
            return L.premium.periodPrice(amountString)
        case .sixMonth:
            return L.premium.periodPrice(amountString)
        case .year:
            return L.premium.periodPriceYear(fullAmount)
        case .twoYears:
            return L.premium.periodPriceTwoYear(fullAmount)
        }
    }
    public var buyString: String {
        switch period {
        case .month:
            return L.premium.boardingSubscribeMonth(fullAmount)
        case .sixMonth:
            return L.premium.boardingSubscribeSixMonth(fullAmount)
        case .year:
            return L.premium.boardingSubscribeYear(fullAmount)
        case .twoYears:
            return L.premium.boardingSubscribeTwoYears(fullAmount)
        }
    }
    public var renewString: String {
        switch period {
        case .month:
            return L.premium.boardingRenewMonth(fullAmount)
        case .sixMonth:
            return L.premium.boardingRenewSixMonth(fullAmount)
        case .year:
            return L.premium.boardingRenewYear(fullAmount)
        case .twoYears:
            return L.premium.boardingRenewTwoYears(fullAmount)
        }
    }
    
    
    public var fullAmount: String {
        let price: String
        if let storeProduct = storeProduct {
            price = formatCurrencyAmount(storeProduct.priceCurrencyAndAmount.amount, currency: storeProduct.priceCurrencyAndAmount.currency)
        } else {
            price = formatCurrencyAmount(option.amount, currency: option.currency)
        }
        return price
    }
    public var amountString: String {
        let price: String
        if let storeProduct = storeProduct {
            price = formatCurrencyAmount(storeProduct.priceCurrencyAndAmount.amount / Int64(self.option.months), currency: storeProduct.priceCurrencyAndAmount.currency)
        } else {
            price = formatCurrencyAmount(option.amount / Int64(self.option.months), currency: option.currency)
        }
        return price
    }
    public var discountString: Int {
        
        let amount = storeProduct?.priceCurrencyAndAmount.amount ?? option.amount
        
        let amountValue: CGFloat = CGFloat(amount)
        let monthsValue: CGFloat = CGFloat(option.months)
        let optionMonthly: Int64 = Int64(amountValue / monthsValue)
        
        let highestOptionMonthly:Int64 = options.map { option in
            let store = self.storeProducts.first(where: { $0.id == option.storeProductId })
            return Int64((CGFloat(store?.priceCurrencyAndAmount.amount ?? option.amount) / CGFloat(option.months)))
        }.max()!
        
        
        let highestMonthlyValue: Float = Float(highestOptionMonthly)
        let optionMonthlyValue: Float = Float(optionMonthly)
        let discountFraction: Float = (highestMonthlyValue - optionMonthlyValue) / highestMonthlyValue
        let discountPercent: Int = Int(floor(discountFraction * 100.0))
        return discountPercent
    }
    
    public init(period: Period, options: [PremiumPromoConfiguration.PremiumProductOption], storeProducts: [InAppPurchaseManager.Product], storeProduct: InAppPurchaseManager.Product? = nil, option: PremiumPromoConfiguration.PremiumProductOption) {
        self.period = period
        self.options = options
        self.storeProducts = storeProducts
        self.storeProduct = storeProduct
        self.option = option
    }
}


