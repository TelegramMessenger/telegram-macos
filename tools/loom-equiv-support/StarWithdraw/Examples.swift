import LoomCore
import LoomTelegram
import SwiftSignalKit
@testable import StarWithdrawFixture

func starWithdrawExamples() -> [ScreenExample] {
    func example(_ name: String, balance: Int64, nanos: Int32 = 0, updates: [Int64?] = [],
                 config: [String: Any]? = nil, input: String = "") -> ScreenExample {
        let opening = StarsAmount(value: balance, nanos: nanos)
        let context = AccountContext(appConfiguration: AppConfiguration(data: config))
        let values = updates.map { value in StarsRevenueStatsContextState(balance: value.map { StarsAmount(value: $0, nanos: 0) }) }
        return ScreenExample(name: name, events: ["primary": [], "input": [.string(input)]],
                             observedSlots: ["amountText", "filled", "submitted"], makeLibrary: { log in
            let signal = values.reduce(Signal<StarsRevenueStatsContextState, NoError>.complete()) { signal, value in
                signal |> then(.single(value))
            }
            let library = StarWithdrawLoomLibrary.make(context: context, balance: opening, updates: signal, withdraw: { amount in
                log.effect("withdraw", [.int(Int(amount))])
            })
            return LoomLibraries.standard.merged(with: library)
        })
    }

    return [
        ScreenExample(name: "loading", events: ["primary": []], makeLibrary: { _ in
            let library = LoomLibraries([LoomTelegramLibraries.starWithdraw])
            library.implementSource("starWithdraw.state") { _, _, _ in {} }
            return LoomLibraries.standard.merged(with: library)
        }),
        example("zero-balance", balance: 0),
        example("one-star-and-fraction", balance: 1, nanos: 900_000_000, input: "1"),
        example("exact-default-minimum", balance: 1000, input: "999"),
        example("exact-default-maximum", balance: 10_000_000, input: "10000001"),
        example("above-default-maximum", balance: 10_000_001, input: "10000000"),
        example("below-minimum", balance: 999, input: "9999"),
        example("negative-balance", balance: -1, input: "0"),
        example("digits-and-separators", balance: 5000, input: "2,5a00"),
        example("rtl-amount", balance: 5000, input: "مبلغ ٢٥٠٠"),
        example("long-amount", balance: 5000, input: String(repeating: "9", count: 96)),
        example("missing-live-stats", balance: 4200, updates: [nil]),
        example("live-balance-rises", balance: 3500, updates: [3500, 4400, 5100], input: "5100"),
        example("live-balance-falls", balance: 3500, updates: [3500, 2900, 1200], input: "1400"),
        example("live-balance-returns-to-opening", balance: 3500, updates: [5100, nil], input: "3500"),
        example("only-minimum-configured", balance: 5, config: ["stars_revenue_withdrawal_min": 3.5], input: "4"),
        example("only-maximum-configured", balance: 5001, config: ["stars_revenue_withdrawal_max": 5000.9], input: "5000"),
        example("malformed-config", balance: 5000, config: ["stars_revenue_withdrawal_min": "1001", "stars_revenue_withdrawal_max": "4"]),
        example("zero-allowed-by-config", balance: 0, config: ["stars_revenue_withdrawal_min": 0.0]),
    ]
}
