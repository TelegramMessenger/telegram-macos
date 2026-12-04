import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import LoomCore
import LoomTelegram

public enum StarWithdrawLoomLibrary {
    private static func record(openingBalance: StarsAmount, availableBalance: StarsAmount?, minimum: Int64?, maximum: Int64?) -> Value {
        .record([
            "ready": .bool(true),
            "openingBalance": .int(Int(openingBalance.value)),
            "availableBalance": availableBalance.map { .int(Int($0.value)) } ?? .null,
            "configuredMinimum": minimum.map { .int(Int($0)) } ?? .null,
            "configuredMaximum": maximum.map { .int(Int($0)) } ?? .null,
        ])
    }

    public static func make(context: any AccountContextProtocol, balance: StarsAmount, updates: Signal<StarsRevenueStatsContextState, NoError>, withdraw: @escaping (Int64) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.starWithdraw])
        let configuration = context.appConfiguration.data
        let minimum = (configuration?["stars_revenue_withdrawal_min"] as? Double).map { Int64($0) }
        let maximum = (configuration?["stars_revenue_withdrawal_max"] as? Double).map { Int64($0) }
        var done = false

        libraries.implementSource("starWithdraw.state") { _, _, update in
            let balances = .single(nil) |> then(updates |> map { $0.stats?.balances.availableBalance.amount })
            let disposable = (balances |> distinctUntilChanged |> deliverOnMainQueue).start(next: { value in
                update(record(openingBalance: balance, availableBalance: value, minimum: minimum, maximum: maximum))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("starWithdraw.withdraw") { args, _ in
            guard !done, let amount = args.first?.asDouble.map({ Int64($0) }), amount > 0 else { return }
            done = true
            withdraw(amount)
        }
        return libraries
    }
}
