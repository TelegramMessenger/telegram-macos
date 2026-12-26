import FeatureNavigation
import InputDataUI
import LoomCore
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils
import WalletContext

@available(macOS 10.15, *)
extension LoomAppDataAccountBackend {
    func observeDashboard(_ slot: WalletHomeLoomSession, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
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
        var cached: (items: [WalletContext.Transaction], address: String, revision: Int, language: ObjectIdentifier)?
        var current = wallet.stateValue
        let cancel = slot.subscribe { [weak slot] in
            guard let slot else { return }
            let home = slot.state, language = ObjectIdentifier(appAppearance.language)
            let items = current.transactions.items, address = current.walletAddress ?? ""
            if cached?.items != items || cached?.address != address || cached?.revision != slot.historyRevision || cached?.language != language {
                cached = (items, address, slot.historyRevision, language)
                record["transactions"] = .list(items.map { Self.walletHistoryItem(walletTransactionHidingPeer($0, visibility: home.hiddenChats), address: address) })
            }
            publish(["accountName": .string(home.accountName), "resolvingSigningAccess": .bool(home.isResolvingSigningAccess), "pending": .string(home.pendingControl),
                     "fiat": walletFiatRates(current)])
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
        return { [weak slot] in slot?.refresh = nil; cancel(); jobs.dispose() }
    }

    func dashboardAction(_ slot: WalletHomeLoomSession, _ requestAction: LoomActionRequest, _ call: LoomCall) {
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
        case .hideCollectibles(let inputAddresses): slot.collectables.hide(Set(inputAddresses.map { $0.text }))
        case .walletSend: slot.send(slot.morphSource("actionSend", call: call))
        case .staking(let key, let inputAmount, let inputClosesAt, let inputSource): slot.openStaking(mode: key, amount: inputAmount.map(Value.int) ?? .null, closesAt: inputClosesAt.map(Value.int) ?? .null, morphSource: inputSource.flatMap { slot.morphSource($0, call: call) })
        case .walletTransaction(let key, let inputRowId, let inputIndex): slot.openTransaction(key, at: inputIndex, morphSource: slot.morphSource(inputRowId, call: call))
        case .showWalletCard(let balance): slot.showCard(Int64(balance.text))
        case .refreshWalletMedia: slot.tabChanged()
        case .endTransfer(let key): slot.flights.end(key)
        case .accountProtection: openWalletSettingsPage("settings.twostep", context: slot.context)
        case .walletNotice(let key): showWalletNotice(key, context: slot.context, for: slot.context.window)
        case .openPasscode: openWalletSettingsPage("settings.passcode_settings", context: slot.context, state: ["installsForWallet": .bool(true)])
        case .walletSettings: LoomScreens.present("wallet.settings", context: slot.context, native: ["wallet": wallet])
        case .tonEarnings: slot.context.showStars(currency: .ton)
        default: break
        }
    }
}
