import Foundation
import HiddenChats
import LoomApp
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramEngineBackend
import TelegramTheme
import TelegramUtils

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
    init(_ page: StarsScreenContext) {
        let ton = page.currency == .ton, payments = page.context.engine.payments
        personalTon = ton && page.intent.0 == "account"
        wallet = personalTon && page.capabilities.wallet
        enabled = ValuePromise(wallet, ignoreRepeated: true)
        transactions = payments.peerStarsTransactionsContext(subject: .starsContext(page.starsContext), mode: .all)
        revenue = payments.peerStarsRevenueContext(peerId: page.context.peerId, ton: ton)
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
}

extension StarsScreenContext {
    private typealias Backend = LoomAppDataAccountBackend

    func withdraw(_ amount: Int64, _ password: String) -> Signal<Void, WithdrawTonRevenueToWalletError> {
        Signal { [weak self] subscriber in
            guard let self, active, let ledger, !ledger.withdrawing, ledger.wallet, amount > 0,
                  let balance = ledger.available, balance >= amount else { subscriber.putError(.generic); return EmptyDisposable }
            ledger.withdrawing = true
            ledger.pending.set(amount)
            let reset = { [weak ledger] in ledger?.withdrawing = false; ledger?.pending.set(nil) }
            let request = context.engine.payments.withdrawTonRevenueToWallet(password: password, amount: amount)
                |> timeout(60, queue: .mainQueue(), alternate: .fail(.outcomeUnknown)) |> deliverOnMainQueue
            _ = request.startStandalone(next: { [weak ledger] in
                ledger?.revenue.reload()
                ledger?.transactions.reload()
                subscriber.putNext($0)
            }, error: { [weak ledger] error in
                if case .unavailable = error { ledger?.wallet = false }
                if case .outcomeUnknown = error { ledger?.revenue.reload(); ledger?.transactions.reload() }
                reset()
                subscriber.putError(error)
            }, completed: { reset(); subscriber.putCompletion() })
            return EmptyDisposable
        }
    }

    public func observe(_ read: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        guard read.operation == .ledger else { return nil }
        let ton = currency == .ton, jobs = DisposableSet(), account = starsContext, plans = context.starsSubscriptionsContext, engine = context.engine
        let ledger = ledger ?? StarLedger(self)
        self.ledger = ledger
        let (source, peer, requested, suffix) = intent
        let capabilities = capabilities, visibility = HiddenChatsContext.context(for: context.account).visibility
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
        let prices = Signal<Value, NoError>.single(.null) |> then(combineLatest(queue: .mainQueue(), options, products) |> map(ledger.prices))
        let history = ledger.transactions.state |> map { $0.transactions } |> distinctUntilChanged
        let media = combineLatest(queue: .mainQueue(), history, plans.state, visibility, appearanceSignal) |> map { [weak self, context] items, subscriptions, visibility, _ -> (LoomRecord, LoomAppDataNatives) in
            var peers: [EnginePeer] = [], previews: [Int64: EmojiFrameRegistration] = [:]
            var photos: [String: TelegramMediaWebFile] = [:], images: [String: ImageMediaReference] = [:], videos: [String: FileMediaReference] = [:]
            if let peer, source == "gift" { peers.append(peer) }
            var record: LoomRecord = ["source": .string(source), "currency": .string(ton ? "ton" : "stars"),
                "suffix": .string(suffix), "requested": .optionalInt(requested), "peerTitle": .string(peer?._asPeer().displayTitle ?? ""),
                "giftAvatar": .string(source == "gift" ? peer?.id.avatarName ?? "" : ""),
                "blurEnabled": .bool(capabilities.blur), "tonTopUpAvailable": .bool(capabilities.topUp)]
            ledger.receipts.removeAll(keepingCapacity: true)
            ledger.plans.removeAll(keepingCapacity: true)
            record["transactions"] = .list(items.compactMap { tx -> Value? in
                let (name, sender) = Backend.monetizationSource(tx.peer)
                if let sender, !visibility.allowsActivity(from: sender.id) { return nil }
                let kind = name == "apiLimitExtension" ? name : name.lowercased()
                let direction = tx.count.amount.value > 0 ? "incoming" : "outgoing"
                let key = "\(tx.id)_\(direction)(StarsUI.Star_TransactionType.Source.\(kind))"
                guard ledger.receipts[key] == nil else { return nil }
                ledger.receipts[key] = tx
                if let sender { peers.append(sender) }
                let media = "tx_media_" + key
                let paid = Backend.bindPaidMedia(tx, media, &images, &videos)
                let photo = "tx_photo_" + key + "_" + (tx.photo?.resource.id.stringRepresentation ?? "")
                if !paid { photos[photo] = tx.photo }
                let file = Backend.monetizationGift(tx)
                if let file, previews[file.fileId.id] == nil { previews[file.fileId.id] = EmojiFrames.register(file: file, context: context) }
                return Self.transaction(tx, context.peerId, ["key": .string(key), "source": .string(kind),
                    "peerTitle": .optionalString(sender?._asPeer().displayTitle),
                    "preview": .optionalString(file.flatMap { previews[$0.fileId.id]?.themedSource(.onceEnd) }),
                    "paidImage": .optionalString(paid ? "media:" + media : nil),
                    "photo": .optionalString(photos[photo] == nil ? nil : "media:" + photo),
                    "avatar": .optionalString(sender?.id.avatarName)])
            })
            self?.previews = previews
            let now = Int(Date().timeIntervalSince1970 + context.timeDifference)
            record["subscriptions"] = .list(subscriptions.subscriptions.compactMap { plan -> Value? in
                guard visibility.allowsActivity(from: plan.peer.id) else { return nil }
                let key = "\(plan.peer.id.toInt64())_\(plan.id)", photo = "subscription:" + plan.id
                ledger.plans[key] = plan.id
                peers.append(plan.peer)
                photos[photo] = plan.photo
                return ["key": .string(key), "avatar": .string(plan.peer.id.avatarName), "title": .string(plan.peer._asPeer().displayTitle),
                        "productPhoto": .string(plan.photo == nil ? "" : "media:" + photo), "productTitle": .string(plan.title ?? ""),
                        "cancelled": .bool(plan.flags.contains(.isCancelled)), "observedAt": .int(now),
                        "amount": .integer(plan.pricing.amount.value), "nanos": .integer(plan.pricing.amount.nanos), "renewDate": .integer(plan.untilDate)]
            })
            return (record, LoomAppDataNatives(items: [peers.map { $0._asPeer() }, LoomAppDataImages(images, webFiles: photos, files: videos)]))
        }
        let sourceData = combineLatest(queue: .mainQueue(), account.state, media, ledger.revenue.state, prices, combineLatest(ledger.enabled.get(), ledger.pending.get()))
        jobs.add(sourceData.start(next: { [weak self] state, media, revenue, prices, withdrawal in
            guard self?.active == true else { return }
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

    private static func transaction(_ tx: StarsContext.State.Transaction, _ account: EnginePeer.Id, _ image: LoomRecord) -> Value {
        let receipt = StarReceipt.fields(tx, nil, account: account)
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

    public func perform(_ action: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        if action.operation == .affiliateProgram { openAffiliate(); return true }
        guard active, let ledger else { return false }
        switch action.fields {
        case .giftStars: giftStars()
        case .starRevenue, .withdrawRevenue:
            if action.operation == .starRevenue && currency == .stars { revenue(ledger.revenue); break }
            guard ledger.personalTon, !ledger.withdrawing, let amount = ledger.available else { break }
            if action.operation == .starRevenue && ledger.wallet { destination(amount, call); break }
            if case .withdrawRevenue("wallet") = action.fields {
                if ledger.wallet { wallet(amount, call) }
            } else { fragment(ledger.restriction, call) }
        case .starReceipt(let inputKey, let inputRowId):
            guard let tx = ledger.receipts[inputKey] else { break }
            let updates = ledger.transactions.state |> mapToSignal { state -> Signal<StarsContext.State.Transaction, NoError> in
                let item = state.transactions.first { $0.id == tx.id && $0.flags.contains(.isRefund) == tx.flags.contains(.isRefund) }
                return item.map { .single($0) } ?? .complete()
            }
            receipt(Backend.monetizationSource(tx.peer).1, tx, ledger.personalTon && tx.flags.contains(.isPending) ? updates : nil, inputRowId, call)
        case .starSubscription(let inputKey, let inputRowId):
            if let id = ledger.plans[inputKey] { subscription(id, inputRowId, call) }
        case .ledgerNext: ledger.transactions.loadMore()
        case .subscriptionsNext: context.starsSubscriptionsContext.loadMore()
        case .starApps: openRecommendedApps(call: call)
        default: return false
        }
        return true
    }

    public func write(_ write: LoomWriteRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        guard case let .purchaseStars(key) = write.fields, active, let ledger, let option = ledger.options[key] else { return false }
        if ledger.purchasing { call.reply("pending"); return true }
        buy(option, ledger, call)
        return true
    }

    private func buy(_ option: StarsTopUpOption, _ ledger: StarLedger, _ call: LoomCall) {
        let (kind, peer, _, _) = intent, engine = context.engine
        let recipient = kind == "gift" ? peer?.id : nil
        let product = option.storeProductId.flatMap { ledger.products[$0] == nil ? nil : $0 }
        let topUp = StarsTopUpOption(count: option.count, storeProductId: product, currency: option.currency, amount: option.amount, isExtended: false)
        let source: BotPaymentInvoiceSource = recipient.map { .starsGift(peerId: $0, count: option.count, currency: option.currency, amount: option.amount) }
            ?? .stars(option: topUp, peerId: peer?.id)
        call.waiveTimeout()
        ledger.purchasing = true
        if capabilities.store, let product, let (currency, price) = ledger.products[product] {
            let purpose: AppStoreTransactionPurpose = recipient.map { .starsGift(peerId: $0, count: option.count, currency: currency, amount: price) }
                ?? .stars(count: option.count, currency: currency, amount: price, peerId: peer?.id)
            let purchase = engine.payments.canPurchasePremium(purpose: purpose) |> take(1) |> deliverOnMainQueue
                |> mapToSignal { [weak self] allowed -> Signal<String, NoError> in
                    guard allowed, let self, active, let current = ledger.products[product],
                          current == (currency, price) else { return .single("cancelled") }
                    return self.purchase(product, purpose, option.count, call, source)
                }
            var answered = false
            call.onCancel((purchase |> take(1)).start(next: { result in
                answered = true
                if result == "paid" || result == "pending" { call.reply(.string(result)) }
                else { ledger.purchasing = false; call.fail(.string(result)) }
            }, completed: {
                if !answered { ledger.purchasing = false; call.fail("cancelled") }
            }).dispose)
            return
        }
        guard capabilities.invoice else { ledger.purchasing = false; return call.fail("disabled") }
        var answered = false
        let request = engine.payments.fetchBotPaymentInvoice(source: source) |> take(1) |> deliverOnMainQueue
        call.onCancel(request.start(next: { [weak self, weak ledger] invoice in
            guard let self, active else { return }
            answered = true
            call.reply()
            checkout(source, invoice, option.count, call) { paid in
                if paid { call.send("purchased", []) } else { ledger?.purchasing = false }
            }
        }, error: { _ in ledger.purchasing = false; call.fail("invoice") },
        completed: { if !answered { ledger.purchasing = false; call.fail("cancelled") } }).dispose)
    }
}
