import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import WalletContext

@available(macOS 10.15, *)
public protocol LoomWalletDashboard: LoomWalletFeed {
    var page: MetaDisposable { get }
    var refresh: ((Bool) -> Void)? { get set }
    func attach(_ call: LoomCall)
    var flightRecord: ((WalletContext.Transaction) -> Value)? { get set }
    var historyRevision: Int { get }
    var dashboardState: (String, Bool, String, ObjectIdentifier) { get }
    func visibleTransaction(_ tx: WalletContext.Transaction) -> WalletContext.Transaction
    func title(_ peer: EnginePeer) -> String
    func subscribe(_ update: @escaping () -> Void) -> () -> Void
    func setAccount(_ peer: EnginePeer?)
    func setBalanceURL(_ url: String?, available: Bool)
    func openWaltBalance(_ request: Signal<String?, NoError>)
    func openAccountProtection()
    func openPasscode()
    func openSettings()
    func openEarnings()
    func hide(_ ids: [String])
    func endTransfer(_ id: String)
    func showNotice(_ kind: String)
    func showCard(_ balance: Int64?)
    func tabChanged()
    func receiveFunds(_ call: LoomCall)
    func sendFunds(_ call: LoomCall)
    func restoreSend(_ call: LoomCall)
    func stake(_ mode: String, amount: Value, closesAt: Value, source: String?, call: LoomCall)
    func transaction(_ id: String, source: String?, index: Int?, call: LoomCall)
}

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func dashboard(_ call: LoomCall) -> (any LoomWalletDashboard)? {
        hooks.hostObject("dashboard", call) as? any LoomWalletDashboard
    }

    func observeDashboard(_ slot: any LoomWalletDashboard, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        let wallet = slot.walletContext
        let jobs = DisposableSet(), auth = MetaDisposable(), balance = MetaDisposable(), previous = MetaDisposable()
        let earnings = engine.payments.peerStarsRevenueContext(peerId: engine.account.peerId, ton: true)
        var record: LoomRecord = ["ready": true, "currencies": .list(WalletContext.FiatCurrency.allCases.map { .string($0.code) }),
                                  "earnings": .null, "previousWallets": [], "twoStepAuth": .null, "waltHasBalance": false]
        var active = false
        func publish(_ fields: LoomRecord) {
            record = record.merging(fields.dictionary)
            if active { emit(LoomAppDataUpdate(.record(record))) }
        }
        func accounts() {
            previous.set((wallet.previousWallets(refreshBalances: true) |> deliverOnMainQueue).start(next: { wallets in
                publish(["previousWallets": Self.previousRecords(wallets)])
            }, error: { _ in publish(["previousWallets": []]) }))
        }
        jobs.add(auth)
        jobs.add(balance)
        jobs.add(previous)
        jobs.add(wallet.beginWalletScreenUpdates())
        slot.refresh = { [weak slot, engine] all in
            auth.set((engine.auth.twoStepAuthData() |> deliverOnMainQueue).start(next: { data in
                publish(["twoStepAuth": ["password": .bool(data.currentPasswordDerivation != nil), "unconfirmedEmail": .bool(data.unconfirmedEmailPattern != nil)]])
            }, error: { _ in publish(["twoStepAuth": .null]) }))
            guard all else { return }
            balance.set((engine.wallet.getExistingWaltBalance() |> deliverOnMainQueue).start(next: { [weak slot] value in
                slot?.setBalanceURL(value?.url, available: value?.hasBalance == true)
                publish(["waltHasBalance": .bool(value?.hasBalance == true)])
            }))
            accounts()
            if active { earnings.reload() }
        }
        slot.refresh?(true)
        jobs.add((earnings.state |> deliverOnMainQueue).start(next: { state in
            if let amount = state.stats?.balances.availableBalance, amount.currency == .ton {
                publish(["earnings": .string(String(amount.amount.value))])
            }
        }))
        jobs.add((engine.data.subscribe(EngineItem.Peer.Peer(id: engine.account.peerId)) |> deliverOnMainQueue).start(next: { [weak slot] in slot?.setAccount($0) }))
        jobs.add((engine.data.subscribe(EngineItem.Configuration.App()) |> deliverOnMainQueue).start(next: { [weak slot] app in
            let config = WalletConfiguration.with(appConfiguration: app)
            slot?.configure(config)
            publish(["minimumAmount": .string(String(config.transferMinAmount)), "freeTransfers": .int(Int(config.transferGaslessDailyLimit))])
        }))
        slot.flightRecord = { ["history": .bool($0.isVisibleInWalletHistory), "status": Self.walletStatus($0)] }
        var cached: (items: [WalletContext.Transaction], address: String, revision: Int, language: ObjectIdentifier)?
        var current = wallet.stateValue
        func rate(_ amount: Double, _ symbol: String) -> Value { ["rate": .double(amount), "symbol": .string(symbol)] }
        let cancel = slot.subscribe { [weak slot, avatar = hooks.avatarName] in
            guard let slot else { return }
            let (name, resolving, pending, language) = slot.dashboardState
            let items = current.transactions.items, address = current.walletAddress ?? "", fiat = current.fiat
            if cached?.items != items || cached?.address != address || cached?.revision != slot.historyRevision || cached?.language != language {
                cached = (items, address, slot.historyRevision, language)
                record["transactions"] = .list(items.map { Self.walletHistoryItem(slot.visibleTransaction($0), address: address, host: slot, avatar: avatar) })
            }
            publish(["accountName": .string(name), "resolvingSigningAccess": .bool(resolving), "pending": .string(pending),
                     "fiat": ["selected": fiat.selectedRate.map { rate($0.unitsPerGram, fiat.selectedCurrency.symbol) } ?? .null,
                              "usd": fiat.rates.currentValue?[.usd].map { rate($0.unitsPerGram, WalletContext.FiatCurrency.usd.symbol) } ?? .null]])
        }
        var phase: WalletContext.Phase?, owner: String?
        jobs.add((wallet.state |> deliverOnMainQueue).start(next: { [weak slot] state in
            active = false
            if phase != nil && (owner != state.walletAddress || phase != state.phase) {
                if owner != state.walletAddress { publish(["previousWallets": []]) }
                accounts()
            }
            phase = state.phase
            owner = state.walletAddress
            current = state
            slot?.receive(state)
            active = true
            let list = state.collectibles, history = state.transactions
            let address = state.walletAddress ?? ""
            publish(["phase": .string(Self.walletPhase(state.phase)), "selectedCurrency": .string(state.fiat.selectedCurrency.code),
                     "balance": state.balance.currentValue.map { .string(String($0)) } ?? .null, "hasAddress": .bool(state.walletAddress != nil),
                     "walletAddress": address.isEmpty ? .null : .string(WalletContext.transferAddress(from: address, preserveBounce: true) ?? address),
                     "collectibles": .list(list.items.map { ["address": .string($0.address), "kind": .int(Int($0.kind.rawValue))] }),
                     "canLoadMoreCollectibles": .bool(list.canLoadMore), "collectiblesGeneration": .string(String(list.generation)),
                     "refreshingCollectibles": .bool(list.isRefreshing), "loadingMoreCollectibles": .bool(list.isLoadingMore),
                     "canLoadMore": .bool(history.canLoadMore), "loadingMore": .bool(history.isLoadingMore),
                     "transactionsFailed": .bool(history.error != nil), "collectiblesFailed": .bool(list.error != nil)])
        }))
        return { [weak slot] in slot?.refresh = nil; slot?.flightRecord = nil; cancel(); jobs.dispose() }
    }

    func dashboardAction(_ slot: any LoomWalletDashboard, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        let wallet = slot.walletContext
        switch requestAction.fields {
        case .walletNext(let key):
            let state = wallet.stateValue
            guard state.activeOperation == nil else { return }
            if key == "collectibles" {
                guard state.collectibles.canLoadMore, !state.collectibles.isRefreshing, !state.collectibles.isLoadingMore else { return }
                slot.page.set(wallet.loadMoreCollectibles().start())
            } else if state.transactions.canLoadMore, !state.transactions.isLoadingMore {
                slot.page.set(wallet.loadMoreTransactions().start())
            }
        case .walletFunds:
            guard case let .wallet(info) = wallet.stateValue.phase else { return }
            slot.openWaltBalance(engine.payments.createOnrampSession(provider: "wallet", cryptoCurrency: "gram", address: info.address, paymentMethod: "balance")
                |> map { Optional($0.url) } |> `catch` { _ in .single(nil) })
        case .setFiatCurrency(let key):
            if let currency = WalletContext.FiatCurrency.allCases.first(where: { $0.code == key }) { wallet.setFiatCurrency(currency) }
        case .hideCollectibles(let inputAddresses): slot.hide(inputAddresses.map { $0.text })
        case .walletSend: slot.sendFunds(call)
        case .staking(let key, let inputAmount, let inputClosesAt, let inputSource): slot.stake(key, amount: inputAmount.map(Value.int) ?? .null, closesAt: inputClosesAt.map(Value.int) ?? .null, source: inputSource, call: call)
        case .walletTransaction(let key, let inputRowId, let inputIndex): slot.transaction(key, source: Optional(inputRowId), index: Optional(inputIndex), call: call)
        case .showWalletCard(let balance): slot.showCard(Int64(balance.text))
        case .refreshWalletMedia: slot.tabChanged()
        case .endTransfer(let key): slot.endTransfer(key)
        case .accountProtection: slot.openAccountProtection()
        case .walletNotice(let key): slot.showNotice(key)
        case .openPasscode: slot.openPasscode()
        case .walletSettings: slot.openSettings()
        case .tonEarnings: slot.openEarnings()
        default: break
        }
    }
}
