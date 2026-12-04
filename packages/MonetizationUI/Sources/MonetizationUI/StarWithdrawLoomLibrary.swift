import Cocoa
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramUtils
import LoomCore
import LoomTelegram

public enum StarWithdrawLoomLibrary {
    public static func record(balance: StarsAmount, min: Int64, max: Int64) -> Value {
        .record([
            "ready": .bool(true),
            "balance": .int(Int(balance.value)),
            "min": .int(Int(min)),
            "max": .int(Int(max)),
        ])
    }

    public static func make(context: any AccountContextProtocol, balance: StarsAmount, updates: Signal<StarsRevenueStatsContextState, NoError>, withdraw: @escaping (Int64) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.starWithdraw])
        let min = context.appConfiguration.getGeneralValue64("stars_revenue_withdrawal_min", orElse: 1000)
        let max = context.appConfiguration.getGeneralValue64("stars_revenue_withdrawal_max", orElse: 10_000_000)
        var done = false

        libraries.implementSource("starWithdraw.state") { _, _, update in
            let balances = .single(balance) |> then(updates |> map { $0.stats?.balances.availableBalance.amount ?? balance })
            let disposable = (balances |> distinctUntilChanged |> deliverOnMainQueue).start(next: { value in
                update(record(balance: value, min: min, max: max))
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
