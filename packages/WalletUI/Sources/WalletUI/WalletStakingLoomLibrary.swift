import Cocoa
import CurrencyFormat
import TGUIKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
struct WalletStakingSource {
    let walletState: Signal<WalletContext.State, NoError>
    let stateValue: () -> WalletContext.State
    let available: Signal<Bool, NoError>
    let info: Signal<WalletStakingInfo?, NoError>
    let requests: Signal<[WalletStakingWithdrawalRequest], NoError>
    let beginUpdates: () -> Disposable
    let beginWalletUpdates: () -> Disposable
    let refreshBalance: () -> Disposable
    let refresh: () -> Void
    let authorize: (Window, @escaping () -> Void, @escaping () -> Void) -> Void
    let submit: (Bool, Int64, Bool) -> Signal<String, WalletContext.StakingOperationError>

    static func make(wallet: WalletContext, context: any AccountContextProtocol, environment: WalletUIEnvironment) -> Self {
        let available = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App())
        |> map { WalletConfiguration.with(appConfiguration: $0).isStakingAvailable }
        return Self(
            walletState: wallet.state, stateValue: { wallet.stateValue }, available: available,
            info: wallet.staking.info, requests: wallet.staking.requests,
            beginUpdates: wallet.staking.beginUpdates, beginWalletUpdates: wallet.beginWalletScreenUpdates,
            refreshBalance: { wallet.refreshBalance() }, refresh: wallet.staking.refresh,
            authorize: { window, cancel, next in
                walletEnsureSigningAccess(context: context, environment: environment, walletContext: wallet, window: window, cancelled: cancel, next: next)
            },
            submit: { unstake, amount, all in Self.submit(wallet: wallet, unstake: unstake, amount: amount, all: all) }
        )
    }

    private static func submit(wallet: WalletContext, unstake: Bool, amount: Int64, all: Bool) -> Signal<String, WalletContext.StakingOperationError> {
        let prepared = unstake ? wallet.prepareUnstake(amount: amount, withdrawAll: all) : wallet.prepareStake(amount: amount, stakeAll: all)
        return prepared
        |> mapToSignal { prepared in
            wallet.submitTransfer(prepared)
            |> mapError { WalletContext.StakingOperationError.wallet($0) }
        }
        |> deliverOnMainQueue
        |> map { pending in
            wallet.staking.operationSent(pending)
            return "pending:\(pending.id)"
        }
    }

}

@available(macOS 10.15, *)
final class WalletStakingSession {
    let source: WalletStakingSource

    init(source: WalletStakingSource) {
        self.source = source
    }

    static var timestamp: Int32 {
        Int32(clamping: Int64(Date().timeIntervalSince1970))
    }

    func implement(_ libraries: LoomLibraries, visibility: Signal<Bool, NoError> = .single(true), includesHistory: Bool = false) {
        libraries.implementSource("walletStaking.state") { [source] _, _, update in
            let lifetime = DisposableSet()
            let configuration = source.available |> distinctUntilChanged |> deliverOnMainQueue
            let demand = MetaDisposable()
            lifetime.add(demand)
            lifetime.add((combineLatest(configuration, visibility) |> map { $0 && $1 } |> distinctUntilChanged).start(next: { active in
                demand.set(active ? source.beginUpdates() : nil)
            }))
            let requests = includesHistory ? source.requests : Signal<[WalletStakingWithdrawalRequest], NoError>.single([])
            let records = configuration
            |> mapToSignal { available -> Signal<Value, NoError> in
                guard available else { return .single(.record(["available": .bool(false)])) }
                return combineLatest(queue: .mainQueue(), source.walletState, source.info, requests)
                |> map { state, info, requests in
                    Self.record(state: state, info: info, requests: requests, includesHistory: includesHistory, now: Self.timestamp)
                }
                |> distinctUntilChanged
            }
            lifetime.add(records.start(next: update))
            return { lifetime.dispose() }
        }
        libraries.implementAction("walletStaking.refresh") { [source] _, _ in source.refresh() }
        Self.implementFormatting(libraries)
    }

    static func implementFormatting(_ libraries: LoomLibraries) {
        libraries.implement("walletStaking.formatAmount") { args in
            guard args.count == 2, let amount = args[0].asInt, let digits = args[1].asInt else { return .string("") }
            return .string(formatTonAmountText(Int64(amount), maxDecimalPositions: min(9, max(0, digits))))
        }
        libraries.implement("walletStaking.formatFiat") { args in
            guard args.count == 3, let amount = args[0].asInt, let rate = args[1].asDouble, rate.isFinite, rate > 0 else { return .null }
            return .string(formatTonFiatValue(Int64(amount), rate: rate, currencySymbol: args[2].text))
        }
        libraries.implement("walletStaking.formatFeeFiat") { args in
            guard args.count == 3, let amount = args[0].asInt, let rate = args[1].asDouble, rate.isFinite, rate > 0 else { return .null }
            return .string(formatTonFiatValuePrecise(Int64(amount), rate: rate, currencySymbol: args[2].text))
        }
    }

    static func record(state: WalletContext.State, info: WalletStakingInfo?, requests: [WalletStakingWithdrawalRequest], includesHistory: Bool, now: Int32) -> Value {
        var result: LoomRecord = [
            "available": .bool(true),
            "balance": state.balance.currentValue.map { .int(Int($0)) } ?? .null,
            "fiatRate": state.fiat.selectedRate.flatMap { $0.unitsPerGram.isFinite && $0.unitsPerGram > 0 ? .double($0.unitsPerGram) : nil } ?? .null,
            "fiatCurrency": .string(state.fiat.selectedCurrency.symbol),
            "separator": .string(walletDecimalSeparator),
            "depositReserve": .int(Int(WalletContext.stakingDepositReserve)),
            "info": info.map { info in
                .record([
                    "halted": .bool(info.isHalted),
                    "depositsClosed": .bool(info.depositsClosed),
                    "apr": info.apr.isFinite ? .double(info.apr) : .null,
                    "staked": .int(Int(info.staked)),
                    "available": .int(Int(info.available)),
                    "pending": .int(Int(info.pending)),
                    "closesAt": .int(Int(info.roundClosesAt))
                ])
            } ?? .null
        ]
        if includesHistory {
            let rows = WalletContext.pendingStakingWithdrawals(transactions: state.transactions.items, info: info, requests: requests, now: now)
            result["withdrawals"] = .record(LoomRecord(rows.mapValues(Self.withdrawalRecord)))
            result["withdrawalAmounts"] = .list(rows.values.map { $0.amount.map { .int(Int($0)) } ?? .null })
            result["historyAt"] = .int(Int(now))
        }
        return .record(result)
    }

    private static func withdrawalRecord(_ withdrawal: WalletContext.PendingStakingWithdrawal) -> Value {
        .record(["amount": withdrawal.amount.map { .int(Int($0)) } ?? .null, "closesAt": .int(Int(withdrawal.closesAt))])
    }

    static func operationError(_ error: WalletContext.StakingOperationError) -> (String, Value) {
        switch error {
        case .wallet(.authorizationCancelled): return ("cancelled", .null)
        case let .wallet(.insufficientBalance(required)): return ("insufficient", .int(Int(required)))
        case .wallet(.walletKeyMismatch): return ("keyMismatch", .null)
        case .wallet: return ("transfer", .null)
        case .staking(.amountTooSmall): return ("small", .null)
        case .staking(.depositsClosed): return ("closed", .null)
        case .staking(.halted), .staking(.disabled), .staking(.unavailable): return ("halted", .null)
        case .staking(.nothingStaked): return ("empty", .null)
        case .staking(.unreachable): return ("unreachable", .null)
        case .staking(.network), .staking(.generic): return ("network", .null)
        }
    }

    func showSheet(context: any AccountContextProtocol, mode: String, amount: Value = .null, closesAt: Value = .null, morphSource: (() -> NSView?)? = nil, onResult: ((String) -> Void)? = nil) {
        if let sheet = makeWalletStakingSheet(context: context, staking: self, mode: mode, amount: amount, closesAt: closesAt, onResult: onResult) {
            showModal(with: sheet, for: context.window, morphSource: morphSource)
        }
    }
}

func walletStakingEarningsGlyph() -> NSImage? {
    guard let url = Bundle.module.url(forResource: "WalletStakingEarnings", withExtension: "pdf") else { return nil }
    return NSImage(contentsOf: url)
}
