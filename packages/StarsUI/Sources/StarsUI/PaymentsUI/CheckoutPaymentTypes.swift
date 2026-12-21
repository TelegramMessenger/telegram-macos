import Foundation
import TelegramCore

public enum PaymentProvider : Equatable {
    case stripe
    case smartglocal(String?)
}

func parseRequestedPaymentMethod(paymentForm: BotPaymentForm?) -> (String, PaymentsPaymentMethodAdditionalFields, PaymentProvider)? {
    guard let nativeProvider = paymentForm?.nativeProvider,
          nativeProvider.name == "stripe" || nativeProvider.name == "smartglocal",
          let paramsData = nativeProvider.params.data(using: .utf8),
          let nativeParams = (try? JSONSerialization.jsonObject(with: paramsData)) as? [String: Any] else {
        return nil
    }

    if nativeProvider.name == "stripe" {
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
    } else {
        guard let publishableKey = nativeParams["public_token"] as? String else {
            return nil
        }
        
        var customTokenizeUrl: String?
        if let url = URL(string: publishableKey), let host = url.host {
            if url.scheme == "https" && (host == "smart-glocal.com" || host.hasSuffix(".smart-glocal.com")) {
                customTokenizeUrl = publishableKey
            }
        }
        return (publishableKey, [], .smartglocal(customTokenizeUrl))
    }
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
