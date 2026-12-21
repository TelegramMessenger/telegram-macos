import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUtils

public protocol LoomBillingHost: AnyObject {
    var starsContext: StarsContext { get }
    var currency: CurrencyAmount.Currency { get }
    var active: Bool { get }
    var intent: (String, EnginePeer?, Int64?, String) { get }
    var capabilities: (blur: Bool, topUp: Bool, wallet: Bool, invoice: Bool, store: Bool) { get }
    var products: Signal<[String: (String, Int64)], NoError> { get }
    func bindPreviews(_ files: [String: TelegramMediaFile])
    func checkout(_ source: BotPaymentInvoiceSource, _ invoice: TelegramMediaInvoice, _ count: Int64, _ call: LoomCall, _ finish: @escaping (Bool) -> Void)
    func purchase(_ product: String, _ purpose: AppStoreTransactionPurpose, _ count: Int64, _ call: LoomCall) -> Signal<String, NoError>
    func giftStars()
    func openAffiliate()
    func revenue(_ stats: StarsRevenueStatsContext)
    func destination(_ amount: Int64, _ call: LoomCall)
    func fragment(_ error: RequestStarsRevenueWithdrawalError?, _ call: LoomCall, _ request: @escaping (String) -> Signal<String, RequestStarsRevenueWithdrawalError>)
    func wallet(_ amount: Int64, _ call: LoomCall, _ request: @escaping (String) -> Signal<Void, WithdrawTonRevenueToWalletError>)
    func receipt(_ peer: EnginePeer?, _ transaction: StarsContext.State.Transaction, _ updates: Signal<StarsContext.State.Transaction, NoError>?, _ row: String, _ call: LoomCall)
    func subscription(_ id: String, _ row: String, _ call: LoomCall)
    func openRecommendedApps(call: LoomCall)
}

final class StarLedger {
    let transactions: StarsTransactionsContext
    let revenue: StarsRevenueStatsContext
    let personalTon: Bool
    let pending = ValuePromise<Int64?>(nil, ignoreRepeated: true)
    let enabled: ValuePromise<Bool>
    var wallet: Bool { didSet { enabled.set(wallet) } }
    var available: Int64?
    var restriction: RequestStarsRevenueWithdrawalError?
    var withdrawing = false
    var purchasing = false
    var options: [String: StarsTopUpOption] = [:]
    var products: [String: (String, Int64)] = [:]
    var receipts: [String: StarsContext.State.Transaction] = [:]
    var plans: [String: String] = [:]
    init(_ engine: TelegramEngine, _ host: any LoomBillingHost) {
        let ton = host.currency == .ton
        personalTon = ton && host.intent.0 == "account"
        wallet = personalTon && host.capabilities.wallet
        enabled = ValuePromise(wallet, ignoreRepeated: true)
        transactions = engine.payments.peerStarsTransactionsContext(subject: .starsContext(host.starsContext), mode: .all)
        revenue = engine.payments.peerStarsRevenueContext(peerId: engine.account.peerId, ton: ton)
        if personalTon {
            transactions.reload()
            revenue.setUpdated { [weak transactions] in transactions?.reload() }
        }
    }

    func prices(_ items: [StarsTopUpOption], _ prices: [String: (String, Int64)]) -> Value {
        products = prices
        options = Dictionary(items.map { (String($0.count), $0) }, uniquingKeysWith: { first, _ in first })
        return .list(items.map { item in
            let price = item.storeProductId.flatMap { prices[$0] }
            return ["id": .string(String(item.count)), "amount": .integer(item.count),
                    "price": .integer(price?.1 ?? item.amount), "currency": .string(price?.0 ?? item.currency)]
        })
    }

    func submit(_ engine: TelegramEngine, host: any LoomBillingHost, amount: Int64, password: String) -> Signal<Void, WithdrawTonRevenueToWalletError> {
        Signal { [weak self, weak host] subscriber in
            guard let self, host?.active == true, !self.withdrawing, self.wallet, amount > 0,
                  let balance = self.available, balance >= amount else { subscriber.putError(.generic); return EmptyDisposable }
            self.withdrawing = true
            self.pending.set(amount)
            let reset = { [weak self] in self?.withdrawing = false; self?.pending.set(nil) }
            let request = engine.payments.withdrawTonRevenueToWallet(password: password, amount: amount)
                |> timeout(60, queue: .mainQueue(), alternate: .fail(.outcomeUnknown)) |> deliverOnMainQueue
            _ = request.startStandalone(next: { [weak self] in
                self?.revenue.reload()
                self?.transactions.reload()
                subscriber.putNext($0)
            }, error: { [weak self] error in
                if case .unavailable = error { self?.wallet = false }
                if case .outcomeUnknown = error { self?.revenue.reload(); self?.transactions.reload() }
                reset()
                subscriber.putError(error)
            }, completed: { reset(); subscriber.putCompletion() })
            return EmptyDisposable
        }
    }
}

extension LoomAppDataAccountBackend {
    func ledgerHost(_ call: LoomCall) -> (any LoomBillingHost)? {
        hooks.hostObject("ledger", call) as? any LoomBillingHost
    }

    func observeLedger(_ host: any LoomBillingHost, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let plans = hooks.context?.starsSubscriptionsContext else { return {} }
        let ton = host.currency == .ton, jobs = DisposableSet(), account = host.starsContext
        let ledger = ledgers.object(forKey: host) ?? StarLedger(engine, host)
        ledgers.setObject(ledger, forKey: host)
        let (source, peer, requested, suffix) = host.intent
        let capabilities = host.capabilities
        account.load(force: true)
        plans.load(force: true)
        if ledger.personalTon {
            jobs.add((engine.peers.checkStarsRevenueWithdrawalAvailability() |> deliverOnMainQueue).start(error: { ledger.restriction = $0 }))
        }
        let options: Signal<[StarsTopUpOption], NoError>
        if source == "gift", let recipient = peer?.id {
            options = engine.payments.starsGiftOptions(peerId: recipient) |> map { items in
                items.map { StarsTopUpOption(count: $0.count, storeProductId: $0.storeProductId, currency: $0.currency, amount: $0.amount, isExtended: false) }
            }
        } else {
            options = engine.payments.starsTopUpOptions()
        }
        let prices = Signal<Value, NoError>.single(.null) |> then(combineLatest(queue: .mainQueue(), options, host.products) |> map(ledger.prices))
        let history = ledger.transactions.state |> map { $0.transactions } |> distinctUntilChanged
        let media = combineLatest(queue: .mainQueue(), history, plans.state, hooks.visibility) |> map { [weak host, self] items, subscriptions, visibility -> (LoomRecord, LoomAppDataNatives) in
            var peers: [Peer] = [], previews: [String: TelegramMediaFile] = [:]
            var photos: [String: TelegramMediaWebFile] = [:], images: [String: ImageMediaReference] = [:], videos: [String: FileMediaReference] = [:]
            if let peer, source == "gift" { peers.append(peer._asPeer()) }
            var record: LoomRecord = ["source": .string(source), "currency": .string(ton ? "ton" : "stars"),
                "suffix": .string(suffix), "requested": .optionalInt(requested), "peerTitle": .string(peer?._asPeer().displayTitle ?? ""),
                "giftAvatar": .string(source == "gift" ? peer.map { hooks.avatarName($0.id) } ?? "" : ""),
                "blurEnabled": .bool(capabilities.blur), "tonTopUpAvailable": .bool(capabilities.topUp)]
            ledger.receipts.removeAll(keepingCapacity: true)
            ledger.plans.removeAll(keepingCapacity: true)
            record["transactions"] = .list(items.compactMap { tx -> Value? in
                let (name, sender) = Self.monetizationSource(tx.peer)
                if let sender, !visibility.allowsActivity(from: sender.id) { return nil }
                let kind = name == "apiLimitExtension" ? name : name.lowercased()
                let direction = tx.count.amount.value > 0 ? "incoming" : "outgoing"
                let key = "\(tx.id)_\(direction)(StarsUI.Star_TransactionType.Source.\(kind))"
                guard ledger.receipts[key] == nil else { return nil }
                ledger.receipts[key] = tx
                if let sender { peers.append(sender._asPeer()) }
                let media = "tx_media_" + key
                let paid = Self.bindPaidMedia(tx, media, &images, &videos)
                let photo = "tx_photo_" + key + "_" + (tx.photo?.resource.id.stringRepresentation ?? "")
                if !paid { photos[photo] = tx.photo }
                let file = Self.monetizationGift(tx)
                if let file { previews[String(file.fileId.id)] = file }
                return ledgerTransaction(tx, ["key": .string(key), "source": .string(kind),
                    "peerTitle": .optionalString(sender?._asPeer().displayTitle),
                    "previewFile": .optionalString(file.map { String($0.fileId.id) }),
                    "paidImage": .optionalString(paid ? "media:" + media : nil),
                    "photo": .optionalString(photos[photo] == nil ? nil : "media:" + photo),
                    "avatar": .optionalString(sender.map { hooks.avatarName($0.id) })])
            })
            host?.bindPreviews(previews)
            let now = Int(Date().timeIntervalSince1970 + (hooks.context?.timeDifference ?? 0))
            record["subscriptions"] = .list(subscriptions.subscriptions.compactMap { plan -> Value? in
                guard visibility.allowsActivity(from: plan.peer.id) else { return nil }
                let key = "\(plan.peer.id.toInt64())_\(plan.id)", photo = "subscription:" + plan.id
                ledger.plans[key] = plan.id
                peers.append(plan.peer._asPeer())
                photos[photo] = plan.photo
                return ["key": .string(key), "avatar": .string(hooks.avatarName(plan.peer.id)), "title": .string(plan.peer._asPeer().displayTitle),
                        "productPhoto": .string(plan.photo == nil ? "" : "media:" + photo), "productTitle": .string(plan.title ?? ""),
                        "cancelled": .bool(plan.flags.contains(.isCancelled)), "observedAt": .int(now),
                        "amount": .integer(plan.pricing.amount.value), "nanos": .integer(plan.pricing.amount.nanos), "renewDate": .integer(plan.untilDate)]
            })
            return (record, LoomAppDataNatives(items: [peers, LoomAppDataImages(images, webFiles: photos, files: videos)]))
        }
        let sourceData = combineLatest(queue: .mainQueue(), account.state, media, ledger.revenue.state, prices, combineLatest(ledger.enabled.get(), ledger.pending.get()))
        jobs.add(sourceData.start(next: { [weak host] state, media, revenue, prices, withdrawal in
            guard let host, host.active else { return }
            var record = media.0
            let stats = revenue.stats, balances = stats?.balances
            let amount = balances?.availableBalance.amount.value ?? 0
            let canWithdraw = balances?.withdrawEnabled == true && (!ton || (amount > 0 && withdrawal.1 == nil))
            ledger.available = canWithdraw ? amount : nil
            func overview(_ value: Int64) -> Value {
                guard ton, let stats else { return .null }
                return ["ton": .integer(value), "rate": .double(stats.usdRate)]
            }
            record["balance"] = .optionalInt(state?.balance.value)
            record["canWithdraw"] = .bool(canWithdraw)
            record["walletWithdrawalAvailable"] = .bool(withdrawal.0)
            record["withdrawalAmount"] = .optionalInt(withdrawal.1)
            record["overviewAvailable"] = overview(amount)
            record["overviewTotal"] = overview(balances?.overallRevenue.amount.value ?? 0)
            record["options"] = prices
            record["isLoading"] = .bool(state?.isLoading == true)
            record["canLoadMoreSubscriptions"] = .bool(state?.canLoadMoreSubscriptions == true)
            record["canLoadMoreTransactions"] = .bool(state?.canLoadMoreTransactions == true)
            emit(LoomAppDataUpdate(.record(record), native: media.1))
        }))
        return jobs.dispose
    }

    private func ledgerTransaction(_ tx: StarsContext.State.Transaction, _ image: LoomRecord) -> Value {
        let receipt = receiptFields(tx, nil)
        var result = image
        for key in ["date", "title", "nanos", "failed", "pending", "refund", "resale", "auction", "premiumMonths", "broadcastCount", "reaction", "description"] {
            result[key] = receipt[key]
        }
        result["amount"] = receipt["value"]
        result["currency"] = .string(tx.count.currency == .ton ? "ton" : "stars")
        result["paidMessages"] = receipt["messageCount"]
        result["commissionPermille"] = receipt["commission"]
        result["hasMedia"] = .bool(!tx.media.isEmpty)
        result["giveaway"] = .bool(tx.giveawayMessageId != nil)
        result["starGift"] = receipt["hasStarGift"]
        result["gift"] = receipt["flagGift"]
        result["subscriptionPeriod"] = receipt["subscription"]
        return .record(result)
    }

    func ledgerAction(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let host = ledgerHost(call), host.active, let ledger = ledgers.object(forKey: host) else { return }
        switch requestAction.fields {
        case .giftStars: host.giftStars()
        case .starRevenue, .withdrawRevenue:
            if requestAction.operation == .starRevenue && host.currency == .stars { return host.revenue(ledger.revenue) }
            guard ledger.personalTon, !ledger.withdrawing, let amount = ledger.available else { return }
            if requestAction.operation == .starRevenue && ledger.wallet { return host.destination(amount, call) }
            if case .withdrawRevenue("wallet") = requestAction.fields {
                guard ledger.wallet else { return }
                host.wallet(amount, call) { [weak host, weak ledger, engine] password in
                    guard let host, let ledger else { return .fail(.generic) }
                    return ledger.submit(engine, host: host, amount: amount, password: password)
                }
            } else {
                host.fragment(ledger.restriction, call) { [engine] in
                    engine.peers.requestStarsRevenueWithdrawalUrl(peerId: engine.account.peerId, ton: true, amount: nil, password: $0)
                }
            }
        case .starReceipt(let inputKey, let inputRowId):
            guard let tx = ledger.receipts[inputKey] else { return }
            let updates = ledger.transactions.state |> mapToSignal { state -> Signal<StarsContext.State.Transaction, NoError> in
                let item = state.transactions.first { $0.id == tx.id && $0.flags.contains(.isRefund) == tx.flags.contains(.isRefund) }
                return item.map { .single($0) } ?? .complete()
            }
            host.receipt(Self.monetizationSource(tx.peer).1, tx, ledger.personalTon && tx.flags.contains(.isPending) ? updates : nil, inputRowId, call)
        case .starSubscription(let inputKey, let inputRowId):
            if let id = ledger.plans[inputKey] { host.subscription(id, inputRowId, call) }
        case .ledgerNext: ledger.transactions.loadMore()
        case .subscriptionsNext: hooks.context?.starsSubscriptionsContext.loadMore()
        case .starApps: host.openRecommendedApps(call: call)
        default: break
        }
    }

    func purchaseStars(_ key: String, _ call: LoomCall) {
        guard let host = ledgerHost(call), host.active, let ledger = ledgers.object(forKey: host),
              !ledger.purchasing, let option = ledger.options[key] else { return call.fail("cancelled") }
        let (kind, peer, _, _) = host.intent
        let recipient = kind == "gift" ? peer?.id : nil
        let product = option.storeProductId.flatMap { ledger.products[$0] == nil ? nil : $0 }
        call.waiveTimeout()
        ledger.purchasing = true
        if host.capabilities.store, let product, let (currency, price) = ledger.products[product] {
            let purpose: AppStoreTransactionPurpose = recipient.map { .starsGift(peerId: $0, count: option.count, currency: currency, amount: price) }
                ?? .stars(count: option.count, currency: currency, amount: price, peerId: peer?.id)
            let purchase = engine.payments.canPurchasePremium(purpose: purpose) |> take(1) |> deliverOnMainQueue
                |> mapToSignal { [weak host] allowed -> Signal<String, NoError> in
                    guard allowed, let host, host.active, let current = ledger.products[product],
                          current == (currency, price) else { return .single("cancelled") }
                    return host.purchase(product, purpose, option.count, call)
                }
            var answered = false
            call.onCancel((purchase |> take(1)).start(next: { result in
                answered = true
                if result == "paid" { call.reply("paid") }
                else { ledger.purchasing = false; call.fail(.string(result)) }
            }, completed: {
                if !answered { ledger.purchasing = false; call.fail("cancelled") }
            }).dispose)
            return
        }
        guard host.capabilities.invoice else { ledger.purchasing = false; return call.fail("disabled") }
        let topUp = StarsTopUpOption(count: option.count, storeProductId: product, currency: option.currency, amount: option.amount, isExtended: false)
        let source: BotPaymentInvoiceSource = recipient.map { .starsGift(peerId: $0, count: option.count, currency: option.currency, amount: option.amount) }
            ?? .stars(option: topUp, peerId: peer?.id)
        var answered = false
        let request = engine.payments.fetchBotPaymentInvoice(source: source) |> take(1) |> deliverOnMainQueue
        call.onCancel(request.start(next: { [weak host, weak ledger] invoice in
            guard let host, host.active else { return }
            answered = true
            call.reply()
            host.checkout(source, invoice, option.count, call) { paid in
                if paid { call.send("purchased", []) } else { ledger?.purchasing = false }
            }
        }, error: { _ in ledger.purchasing = false; call.fail("invoice") },
        completed: { if !answered { ledger.purchasing = false; call.fail("cancelled") } }).dispose)
    }
}
