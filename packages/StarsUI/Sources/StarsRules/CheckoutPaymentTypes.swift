import Foundation

public enum PaymentProvider : Equatable {
    case stripe
    case smartglocal(String?)
}

package typealias CardRequirements = (cardholderName: Bool, country: Bool, zipCode: Bool)

package func requestedPaymentMethod(provider: String, params: String) -> (String, CardRequirements, PaymentProvider)? {
    guard provider == "stripe" || provider == "smartglocal",
          let nativeParams = (try? JSONSerialization.jsonObject(with: Data(params.utf8))) as? [String: Any] else { return nil }

    if provider == "stripe" {
        guard let publishableKey = nativeParams["publishable_key"] as? String else { return nil }
        let fields: CardRequirements = (
            cardholderName: (nativeParams["need_cardholder_name"] as? NSNumber)?.boolValue == true,
            country: (nativeParams["need_country"] as? NSNumber)?.boolValue == true,
            zipCode: (nativeParams["need_zip"] as? NSNumber)?.boolValue == true
        )
        return (publishableKey, fields, .stripe)
    } else {
        guard let publishableKey = nativeParams["public_token"] as? String else { return nil }
        
        var customTokenizeUrl: String?
        if let url = URL(string: publishableKey), url.scheme?.lowercased() == "https",
           let host = url.host?.lowercased(), host == "smart-glocal.com" || host.hasSuffix(".smart-glocal.com") {
            customTokenizeUrl = publishableKey
        }
        return (publishableKey, (false, false, false), .smartglocal(customTokenizeUrl))
    }
}
