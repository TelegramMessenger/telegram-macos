public struct AppConfiguration {
    let data: [String: Any]?
}

protocol AccountContextProtocol: AnyObject {
    var appConfiguration: AppConfiguration { get }
}

final class PaidPriceAccount: AccountContextProtocol {
    let appConfiguration: AppConfiguration

    init(maximum: Any?) {
        appConfiguration = AppConfiguration(data: maximum.map { ["stars_paid_post_amount_max": $0] })
    }
}
