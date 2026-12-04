public struct StarsAmount: Equatable {
    public let value: Int64
    public let nanos: Int32
}

public struct StarsRevenueStatsContextState {
    struct Stats {
        struct Balances {
            struct AvailableBalance {
                let amount: StarsAmount
            }

            let availableBalance: AvailableBalance
        }

        let balances: Balances
    }

    let stats: Stats?

    init(balance: StarsAmount?) {
        stats = balance.map { Stats(balances: .init(availableBalance: .init(amount: $0))) }
    }
}

public struct AppConfiguration {
    let data: [String: Any]?

    func getGeneralValue64(_ key: String, orElse defaultValue: Int64) -> Int64 {
        (data?[key] as? Double).map { Int64($0) } ?? defaultValue
    }
}

public protocol AccountContextProtocol {
    var appConfiguration: AppConfiguration { get }
}

struct AccountContext: AccountContextProtocol {
    let appConfiguration: AppConfiguration
}
