import Foundation
import TelegramCore

public enum PaymentProvider : Equatable {
    case stripe
    case smartglocal(String?)
}


public enum BotCheckoutPaymentMethod: Equatable {
    case savedCredentials(BotPaymentSavedCredentials)
    case webToken(BotCheckoutPaymentWebToken)
    case other(BotPaymentMethod)
    
    public var title: String {
        switch self {
            case let .savedCredentials(credentials):
                switch credentials {
                    case let .card(_, title):
                        return title
                }
            case let .webToken(token):
                return token.title
            case let .other(method):
                return method.title
        }
    }
}

public func parseRequestedPaymentMethod(paymentForm: BotPaymentForm?) -> (String, PaymentsPaymentMethodAdditionalFields, PaymentProvider)? {
        
    if let paymentForm = paymentForm, let nativeProvider = paymentForm.nativeProvider, nativeProvider.name == "stripe" {
                        
        guard let paramsData = nativeProvider.params.data(using: .utf8) else {
            return nil
        }
        guard let nativeParams = (try? JSONSerialization.jsonObject(with: paramsData)) as? [String: Any] else {
            return nil
        }
        guard let publishableKey = nativeParams["publishable_key"] as? String else {
            return nil
        }
        
        var additionalFields: PaymentsPaymentMethodAdditionalFields = []
        if let needCardholderName = nativeParams["need_cardholder_name"] as? NSNumber, needCardholderName.boolValue {
            additionalFields.insert(.cardholderName)
        }
        if let needCountry = nativeParams["need_country"] as? NSNumber, needCountry.boolValue {
            additionalFields.insert(.country)
        }
        if let needZip = nativeParams["need_zip"] as? NSNumber, needZip.boolValue {
            additionalFields.insert(.zipCode)
        }
        
        return (publishableKey, additionalFields, .stripe)
    } else if let paymentForm = paymentForm, let nativeProvider = paymentForm.nativeProvider, nativeProvider.name == "smartglocal" {
        guard let paramsData = nativeProvider.params.data(using: .utf8) else {
            return nil
        }
        guard let nativeParams = (try? JSONSerialization.jsonObject(with: paramsData)) as? [String: Any] else {
            return nil
        }
        guard let publishableKey = nativeParams["public_token"] as? String else {
            return nil
        }
        
        var customTokenizeUrl: String?
        if let value = nativeParams["public_token"] as? String, let url = URL(string: value), let host = url.host {
            if url.scheme == "https" && (host == "smart-glocal.com" || host.hasSuffix(".smart-glocal.com")) {
                customTokenizeUrl = value
            }
        }
        return (publishableKey, [], .smartglocal(customTokenizeUrl))
    }
    return nil
}

public struct BotCheckoutPaymentWebToken: Equatable {
    public let title: String
    public let data: String
    public var saveOnServer: Bool
    public init(title: String, data: String, saveOnServer: Bool) {
        self.title = title
        self.data = data
        self.saveOnServer = saveOnServer
    }
}

extension TelegramMediaInvoice : Equatable {
    public static func == (lhs: TelegramMediaInvoice, rhs: TelegramMediaInvoice) -> Bool {
        return lhs.id == rhs.id
    }
}
