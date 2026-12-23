import Foundation
import Strings
import SwiftSignalKit
import TelegramCore
import CurrencyFormat

public final class InAppPurchaseProduct: ValueEquatable {
    private lazy var numberFormatter: NumberFormatter = {
        let numberFormatter = NumberFormatter()
        numberFormatter.numberStyle = .currency
        numberFormatter.locale = self.priceLocale
        return numberFormatter
    }()

    public let id: String
    public let isSubscription: Bool
    public let priceValue: NSDecimalNumber
    public let priceLocale: Locale
    public let storeProduct: AnyObject

    public init(id: String, isSubscription: Bool, price: NSDecimalNumber, priceLocale: Locale, storeProduct: AnyObject) {
        self.id = id
        self.isSubscription = isSubscription
        self.priceValue = price
        self.priceLocale = priceLocale
        self.storeProduct = storeProduct
    }

    public var price: String {
        return self.numberFormatter.string(from: self.priceValue) ?? ""
    }
    
    public func multipliedPrice(count: Int) -> String {
        let price = self.priceValue
            .multiplying(by: NSDecimalNumber(value: count))
            .rounding(accordingToBehavior:
                NSDecimalNumberHandler(
                    roundingMode: .down,
                    scale: 2,
                    raiseOnExactness: false,
                    raiseOnOverflow: false,
                    raiseOnUnderflow: false,
                    raiseOnDivideByZero: false
                )
            )
        let prettierPrice = price
            .multiplying(by: NSDecimalNumber(value: 2))
            .rounding(accordingToBehavior:
                NSDecimalNumberHandler(
                    roundingMode: .up,
                    scale: Int16(0),
                    raiseOnExactness: false,
                    raiseOnOverflow: false,
                    raiseOnUnderflow: false,
                    raiseOnDivideByZero: false
                )
            )
            .dividing(by: NSDecimalNumber(value: 2))
            .subtracting(NSDecimalNumber(value: 0.01))
        return self.numberFormatter.string(from: prettierPrice) ?? ""
    }
    
    public var priceCurrencyAndAmount: (currency: String, amount: Int64) {
        if let currencyCode = self.numberFormatter.currencyCode,
            let amount = fractionalToCurrencyAmount(value: self.priceValue.doubleValue, currency: currencyCode) {
            return (currencyCode, amount)
        } else {
            return ("", 0)
        }
    }
    
    public func isValueEqual(to rhs: InAppPurchaseProduct) -> Bool {
        return self.id == rhs.id && self.isSubscription == rhs.isSubscription && self.priceValue == rhs.priceValue
    }
}

public enum InAppPurchaseState {
    case purchased(transactionId: String)
}

public enum InAppPurchaseError {
    case generic
    case cancelled
    case network
    case notAllowed
    case cantMakePayments
    case assignFailed
}

public enum InAppPurchaseRestoreState {
    case succeed(Bool)
    case failed
}

public protocol InAppPurchaseManagerProtocol: AnyObject {
    var canMakePayments: Bool { get }
    var availableProducts: Signal<[InAppPurchaseProduct], NoError> { get }
    func restorePurchases(completion: @escaping (InAppPurchaseRestoreState) -> Void)
    func finishAllTransactions()
    func buyProduct(_ product: InAppPurchaseProduct, quantity: Int32, purpose: AppStoreTransactionPurpose) -> Signal<InAppPurchaseState, InAppPurchaseError>
}

extension InAppPurchaseManagerProtocol {
    public func buyProduct(_ product: InAppPurchaseProduct, purpose: AppStoreTransactionPurpose) -> Signal<InAppPurchaseState, InAppPurchaseError> {
        return buyProduct(product, quantity: 1, purpose: purpose)
    }
}

public struct PremiumGiftProduct: Equatable {
    public init(giftOption: PremiumGiftCodeOption, storeProduct: InAppPurchaseProduct?) {
        self.giftOption = giftOption
        self.storeProduct = storeProduct
    }

    public let giftOption: PremiumGiftCodeOption
    public let storeProduct: InAppPurchaseProduct?
    
    public var months: Int32 {
        return self.giftOption.months
    }
    
    public var price: String {
        let (currency, amount) = priceCurrencyAndAmount
        return formatCurrencyAmount(amount, currency: currency)
    }
    
    public var priceCurrencyAndAmount:(currency: String, amount: Int64) {
        if let storeProduct = storeProduct {
            return storeProduct.priceCurrencyAndAmount
        } else {
            return (currency: giftOption.currency, amount: giftOption.amount)
        }
    }
    
    public func multipliedPrice(count: Int) -> String {
        if let storeProduct = storeProduct {
            return storeProduct.multipliedPrice(count: count)
        } else {
            return formatCurrencyAmount(giftOption.amount * Int64(count), currency: giftOption.currency)
        }
    }
}
