import Foundation
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import WalletContext

public protocol LoomWalletAccount: LoomBackendContext {
    @available(macOS 10.15, *)
    var walletContext: WalletContext? { get }
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func walletApps(_ wallet: WalletContext, icons: LoomAppDataAccountHooks.WalletIcons?, emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let updates = combineLatest(queue: .mainQueue(), wallet.tonConnectState, icons?.loaded ?? .single([]))
        return updates.start(next: { state, loaded in
            var files: [Int64: WalletTonConnectIcon] = [:]
            let items = state.sessions.compactMap { session -> Value? in
                guard let manifest = session.manifest else { return nil }
                files[session.id] = manifest.icon
                return ["id": .string(String(session.id)), "connected": .bool(session.status == .connected),
                        "name": .string(manifest.name), "domain": .string(manifest.domain), "url": .string(manifest.url),
                        "icon": .string("walletApp:\(session.id)"), "iconLoaded": .bool(manifest.icon.map { loaded.contains($0.url) } ?? false)]
            }
            icons?.update(files)
            emit(LoomAppDataUpdate(["ready": true, "items": .list(items)]))
        }).dispose
    }

    func disconnect(_ wallet: WalletContext, id: Int64?, operation: MetaDisposable, call: LoomCall) {
        let sessions = wallet.tonConnectState
        let result = sessions |> take(1) |> mapToSignal { state -> Signal<Bool, NoError> in
            let targets = Set(state.sessions.filter { $0.status == .connected && $0.manifest != nil && (id == nil || $0.id == id) }.map(\.id))
            guard !targets.isEmpty else { return .single(false) }
            let accepted = sessions |> map { state in !state.sessions.contains { targets.contains($0.id) } }
            let change = id.map { wallet.disconnectTonConnectSession(id: $0) } ?? wallet.disconnectAllTonConnectSessions()
            let checked = change |> mapToSignal { accepted |> take(1) }
            return Signal<Bool, NoError> { subscriber in
                let lifetime = DisposableSet()
                lifetime.add((accepted |> filter { $0 }).start(next: subscriber.putNext))
                lifetime.add(checked.start(next: subscriber.putNext))
                return lifetime
            } |> take(1)
        }
        operation.set((result |> deliverOnMainQueue).start(next: { call.send("disconnected", [.bool($0)]) }))
    }

    func staking(_ wallet: WalletContext, history: Bool, active: Bool) -> AppValueSignal {
        engine.data.subscribe(EngineItem.Configuration.App())
        |> map { WalletConfiguration.with(appConfiguration: $0).isStakingAvailable }
        |> distinctUntilChanged |> deliverOnMainQueue
        |> mapToSignal { enabled -> AppValueSignal in
            guard enabled else { return .single(["available": false]) }
            let requests = history ? wallet.staking.requests : Signal<[WalletStakingWithdrawalRequest], NoError>.single([])
            let demand = active ? wallet.staking.beginUpdates() : nil
            return combineLatest(queue: .mainQueue(), wallet.state, wallet.staking.info, requests)
            |> map { state, info, requests -> Value in
                let fiat = state.fiat
                var position: LoomRecord = [
                    "available": true, "balance": .optionalInt(state.balance.currentValue),
                    "fiatRate": fiat.selectedRate.flatMap { $0.unitsPerGram.isFinite && $0.unitsPerGram > 0 ? Value.double($0.unitsPerGram) : nil } ?? .null,
                    "fiatCurrency": .string(fiat.selectedCurrency.symbol), "depositReserve": .integer(WalletContext.stakingDepositReserve),
                    "info": info.map { pool in
                        ["halted": .bool(pool.isHalted), "depositsClosed": .bool(pool.depositsClosed),
                         "apr": pool.apr.isFinite ? .double(pool.apr) : .null, "staked": .integer(pool.staked),
                         "daily": .optionalInt(pool.dailyProfit), "monthly": .optionalInt(pool.monthlyProfit), "earned": .optionalInt(pool.earnedTotal),
                         "available": .integer(pool.available), "pending": .integer(pool.pending), "closesAt": .integer(pool.roundClosesAt)]
                    } ?? .null
                ]
                if history {
                    let now = Int32(clamping: Int64(Date().timeIntervalSince1970))
                    let rows = WalletContext.pendingStakingWithdrawals(transactions: state.transactions.items, info: info, requests: requests, now: now)
                    position["historyAt"] = .integer(now)
                    position["withdrawals"] = .record(LoomRecord(rows.mapValues { ["amount": .optionalInt($0.amount), "closesAt": .integer($0.closesAt)] }))
                }
                return .record(position)
            } |> distinctUntilChanged |> afterDisposed { demand?.dispose() }
        }
    }

    func submitStake(_ wallet: WalletContext, _ signing: LoomAppDataAccountHooks.Signing, _ call: LoomCall, withdraw: Bool, amount: Int64, all: Bool) {
        signing.authorize { authorized in
            guard authorized else {
                signing.finish(nil)
                return call.send("stakingResult", ["cancelled", .null])
            }
            let prepared = withdraw ? wallet.prepareUnstake(amount: amount, withdrawAll: all) : wallet.prepareStake(amount: amount, stakeAll: all)
            let transfer = prepared |> mapToSignal { wallet.submitTransfer($0) |> mapError(WalletContext.StakingOperationError.wallet) }
            signing.pending.set((transfer |> deliverOnMainQueue).start(next: { item in
                wallet.staking.operationSent(item)
                signing.finish("pending:\(item.id)")
            }, error: { error in
                signing.finish(nil)
                if case .staking = error { wallet.staking.refresh() }
                call.send("stakingResult", Self.stakingError(error))
            }))
        }
    }

    private static func stakingError(_ error: WalletContext.StakingOperationError) -> [Value] {
        switch error {
        case .wallet(.authorizationCancelled): return ["cancelled", .null]
        case let .wallet(.insufficientBalance(required)): return ["insufficient", .integer(required)]
        case .wallet(.walletKeyMismatch): return ["keyMismatch", .null]
        case .wallet: return ["transfer", .null]
        case .staking(.amountTooSmall): return ["small", .null]
        case .staking(.depositsClosed): return ["closed", .null]
        case .staking(.halted), .staking(.disabled), .staking(.unavailable): return ["halted", .null]
        case .staking(.nothingStaked): return ["empty", .null]
        case .staking(.unreachable): return ["unreachable", .null]
        case .staking(.network), .staking(.generic): return ["network", .null]
        }
    }
}

extension LoomAppDataAccountBackend {
    func prepareOnramp(_ slot: LoomOnramp, _ call: LoomCall) {
        guard !slot.address.isEmpty, #available(macOS 10.15, *) else { return call.send("buyResult", ["failed"]) }
        let address = slot.address, presentation = hooks.analytics(call)
        let held = presentation()
        defer { withExtendedLifetime(held) {} }
        let request = engine.payments.getOnrampProviders(cryptoCurrency: "gram")
        |> map(Optional.init) |> `catch` { _ in Signal<[OnrampProviderInfo]?, NoError>.single(nil) }
        |> deliverOnMainQueue
        |> mapToSignal { [engine, hooks] providers -> Signal<String?, NoError> in
            guard let providers else { return .single(nil) }
            guard providers.contains(where: { $0.id == "wallet" }) else { return .single("") }
            let held = presentation()
            defer { withExtendedLifetime(held) {} }
            let currency = hooks.context?.walletContext?.stateValue.fiat.selectedCurrency.code
            return engine.payments.createOnrampSession(provider: "wallet", cryptoCurrency: "gram", address: address, paymentMethod: nil, baseCurrency: currency, theme: nil, successReturnUrl: nil, failReturnUrl: nil)
            |> map { Optional($0.url) } |> `catch` { _ in .single(nil) }
        }
        slot.start {
            (request |> deliverOnMainQueue).start(next: { [weak slot] url in
                guard let slot else { return }
                let held = presentation()
                defer { withExtendedLifetime(held) {} }
                guard let url else { return call.send("buyResult", ["failed"]) }
                call.send("buyResult", [url.isEmpty ? "unavailable" : slot.prepare(url) ? "ready" : "failed"])
            }).dispose
        }
    }
}
