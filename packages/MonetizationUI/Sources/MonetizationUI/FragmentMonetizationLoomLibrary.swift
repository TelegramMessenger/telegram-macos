import Cocoa
import CurrencyFormat
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaImages
import TelegramUtils
import TGUIKit

enum FragmentMonetizationLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, onlyTonContext: StarsRevenueStatsContext?) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let libraries = LoomLibraries([LoomTelegramLibraries.monetization])
        let service = RevenueService(context: context, peerId: peerId, onlyTonContext: onlyTonContext)

        libraries.implementSource("monetization.revenue") { args, _, update in
            guard args.first?.isTruthy != true else { return {} }
            return service.observe(update)
        }
        libraries.implementSource("monetization.adControls") { args, _, update in
            guard args.first?.isTruthy == true else { return {} }
            return service.observeAds(update)
        }
        libraries.implementAction("monetization.openPromo") { args, _ in
            if let controller = FragmentMonetizationPromoController(context: context, peerId: peerId, isBot: args.first?.isTruthy == true) {
                showModal(with: controller, for: context.window)
            }
        }
        libraries.implementAction("monetization.openAffiliate") { _, _ in
            if let controller = AppActions.perform(.monetizationMakeAffiliatePeerController, context, peerId) ?? nil {
                context.bindings.rootNavigation().push(controller)
            }
        }
        libraries.implementAction("monetization.loadTransactions") { args, _ in
            service.loadMore(args.first?.text ?? "")
        }
        libraries.implementAction("monetization.openTransaction") { args, call in
            if let id = args.first?.asString {
                service.openTransaction(id, origin: call.origin as? LoomView)
            }
        }
        libraries.implementAction("monetization.setAdsRestricted") { args, _ in
            service.setAdsRestricted(args.first?.isTruthy == true)
        }
        libraries.implementAction("monetization.showAdBoosts") { _, _ in
            service.showAdBoosts()
        }
        libraries.implementAction("monetization.chooseWithdrawalAmount") { args, call in
            guard let event = args.first?.asString,
                  let balance = service.starBalance,
                  let modal = LoomScreens.modal(
                    "monetization.revenue",
                    context: context,
                    state: [
                        "amountEntry": .bool(true),
                        "withdrawalBalance": .string(balance.stringValue),
                        "withdrawalMaximum": .int(Int(balance.value)),
                        "withdrawalMinimum": .int(Int(context.appConfiguration.getGeneralValue("stars_revenue_withdrawal_min", orElse: 1000))),
                        "amount": .string(String(balance.value))
                    ],
                    onResult: { value in
                        if let amount = value.asInt { call.send(event, [.int(amount)]) }
                    }
                  ) else { return }
            showModal(with: modal, for: context.window)
        }
        libraries.implementAction("monetization.checkWithdrawal") { args, call in
            guard let event = args.first?.asString else { return }
            service.checkWithdrawal(event: event, progress: args.dropFirst().first?.isTruthy == true, call: call)
        }
        libraries.implementAction("monetization.authorizeWithdrawal") { args, call in
            guard let event = args.first?.asString else { return }
            service.authorizeWithdrawal(event: event, amount: args.dropFirst().first?.asInt.map(Int64.init), call: call)
        }
        return (libraries, service.avatars)
    }

    fileprivate static func balance(_ amount: StarsAmount, currency: CurrencyAmount.Currency, rate: Double) -> Value {
        let fractional = currencyToFractionalAmount(value: currency == .ton ? Double(amount.value) : amount.totalValue, currency: currency.stringValue) ?? 0
        let amountText = currency == .ton ? formatCurrencyAmount(amount.value, currency: "TON").prettyCurrencyNumber : amount.stringValue
        return .record([
            "amount": .int(Int(amount.value)),
            "text": .string(amountText),
            "positive": .bool(amount > .zero),
            "usd": .string("$" + "\(fractional * rate)".prettyCurrencyNumberUsd)
        ])
    }
}

enum RevenueTransactionType {
    enum Source {
        case peer
        case appstore
        case fragment
        case playmarket
        case premiumbot
        case unknown
        case ads
        case apiLimitExtension

        var name: String {
            switch self {
            case .peer: return "peer"
            case .appstore: return "appstore"
            case .fragment: return "fragment"
            case .playmarket: return "playmarket"
            case .premiumbot: return "premiumbot"
            case .unknown: return "unknown"
            case .ads: return "ads"
            case .apiLimitExtension: return "apiLimitExtension"
            }
        }
    }
    case incoming(Source)
    case outgoing(Source)

    var source: Source {
        switch self {
        case let .incoming(source): return source
        case let .outgoing(source): return source
        }
    }

    var identifier: String {
        switch self {
        case let .incoming(source): return "incoming(StarsUI.Star_TransactionType.Source.\(source.name))"
        case let .outgoing(source): return "outgoing(StarsUI.Star_TransactionType.Source.\(source.name))"
        }
    }
}

private final class RevenueService {
    private struct Transaction {
        let id: String
        let currency: CurrencyAmount.Currency
        let amount: StarsAmount
        let date: Int32
        let peer: EnginePeer?
        let type: RevenueTransactionType
        let native: StarsContext.State.Transaction
    }

    let avatars: LoomPeerAvatars
    let charts: (any MonetizationChartBuilder)?
    private let images: LoomMediaImages
    private let context: any AccountContextProtocol
    private let peerId: PeerId
    private let tonStats: StarsRevenueStatsContext
    private let starStats: StarsRevenueStatsContext?
    private let tonTransactions: StarsTransactionsContext
    private let starTransactions: StarsTransactionsContext?
    private let withdrawal = MetaDisposable()
    private let adsRequest = MetaDisposable()
    private var transactions: [String: Transaction] = [:]
    private var mediaKeys: Set<String> = []
    private var started = false
    private var peer: EnginePeer?
    private var boostStatus: ChannelBoostStatus?
    private var myBoostStatus: MyBoostStatus?
    private var adsRestricted = false
    private var skeletonValues: [String: Value] = [:]
    private(set) var starBalance: StarsAmount?

    init(context: any AccountContextProtocol, peerId: PeerId, onlyTonContext: StarsRevenueStatsContext?) {
        self.context = context
        self.peerId = peerId
        self.images = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
        self.avatars = LoomPeerAvatars(account: context.account, fallback: images, placeholderFont: { _ in .avatar(20) })
        self.charts = AppActions.perform(.monetizationMakeChartBuilder, context)
        self.tonStats = onlyTonContext ?? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: true)
        self.tonTransactions = context.engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: peerId, ton: true), mode: .all)
        self.starStats = onlyTonContext == nil ? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false) : nil
        self.starTransactions = onlyTonContext == nil ? context.engine.payments.peerStarsTransactionsContext(subject: .peer(peerId: peerId, ton: false), mode: .all) : nil
    }

    deinit {
        withdrawal.dispose()
        adsRequest.dispose()
    }

    func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
        if !started {
            started = true
            starStats?.reload()
            starTransactions?.loadMore()
        }
        let peerSignal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId))
        let adsURL: Signal<String?, NoError> = starStats == nil
            ? .single(nil)
            : .single(nil) |> then(context.engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: peerId))
        let stars = starStats.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let starHistory = starTransactions.map { $0.state |> map(Optional.init) } ?? .single(nil)
        let combined = combineLatest(tonStats.state, tonTransactions.state, peerSignal, stars, starHistory, adsURL)
        let disposable = (combined |> deliverOnMainQueue).start(next: { [weak self] ton, tonHistory, peer, stars, starHistory, adsURL in
            guard let self else { return }
            self.peer = peer
            self.starBalance = stars?.stats?.balances.availableBalance.amount
            update(self.value(ton: ton.stats, stars: stars?.stats, tonHistory: tonHistory, starHistory: starHistory, adsURL: adsURL))
        })
        return { disposable.dispose() }
    }

    private func value(ton: StarsRevenueStats?, stars: StarsRevenueStats?, tonHistory: StarsTransactionsContext.State, starHistory: StarsTransactionsContext.State?, adsURL: String?) -> Value {
        let tonAvailable = FragmentMonetizationLoomLibrary.balance(ton?.balances.availableBalance.amount ?? .zero, currency: .ton, rate: ton?.usdRate ?? 0)
        let tonTotal = FragmentMonetizationLoomLibrary.balance(ton?.balances.overallRevenue.amount ?? .zero, currency: .ton, rate: ton?.usdRate ?? 0)
        let starAvailable = stars.map { FragmentMonetizationLoomLibrary.balance($0.balances.availableBalance.amount, currency: .stars, rate: $0.usdRate) }
        let starTotal = stars.map { FragmentMonetizationLoomLibrary.balance($0.balances.overallRevenue.amount, currency: .stars, rate: $0.usdRate) }
        let tonWithdrawal = context.appConfiguration.getBoolValue("channel_revenue_withdrawal_enabled", orElse: false)
        let tonTransactions = tonHistory.transactions.map(Self.transaction)
        let starTransactions = (starHistory?.transactions ?? []).map(Self.transaction)
        let all = tonTransactions + starTransactions
        avatars.update(all.compactMap { $0.peer?._asPeer() })
        transactions = Dictionary(all.map { (Self.transactionID($0), $0) }, uniquingKeysWith: { first, _ in first })
        var thumbnails: [String: LoomMediaImages.Item] = [:]
        let tonRows = tonTransactions.map { self.row($0, thumbnails: &thumbnails) }
        let starRows = starTransactions.map { self.row($0, thumbnails: &thumbnails) }
        images.update(thumbnails)
        let keys = Set(thumbnails.keys)
        images.remove(Array(mediaKeys.subtracting(keys)))
        mediaKeys = keys

        if ton != nil {
            for id in ["topHoursSkeleton", "adRevenueSkeleton"] where skeletonValues.removeValue(forKey: id) != nil {
                charts?.clear(id)
            }
        }
        let tonStats = self.tonStats
        let starStats = self.starStats
        let graphs = [
            chart("topHours", title: "Monetization.ImpressionsTitle", graph: ton?.topHoursGraph, type: .hourlyStep, rate: 1.0, load: { tonStats.loadDetailedGraph($0, x: $1) }),
            chart("adRevenue", title: "Monetization.AdRevenueTitle", graph: ton?.revenueGraph, type: .currency(TON), rate: ton?.usdRate ?? 0, load: { tonStats.loadDetailedGraph($0, x: $1) }),
            chart("starsRevenue", title: "Fragment.Stars.RevenueTitle", graph: stars?.revenueGraph, type: .currency(XTR), rate: stars?.usdRate ?? 0, load: { starStats?.loadDetailedGraph($0, x: $1) ?? .complete() })
        ].compactMap { $0 }
        return .record([
            "loaded": .bool(ton != nil),
            "skeletonCharts": ton == nil ? .list([skeleton("topHoursSkeleton", seriesCount: 2), skeleton("adRevenueSkeleton", seriesCount: 1)]) : .list([]),
            "hasStarsHistory": .bool(self.starTransactions != nil),
            "isBot": .bool(peer?._asPeer().isBot == true),
            "isChannel": .bool(peer?._asPeer().isChannel == true),
            "graphs": .list(graphs),
            "ton": tonAvailable,
            "totalTon": tonTotal,
            "stars": starAvailable ?? .null,
            "totalStars": starTotal ?? .null,
            "tonWithdrawal": .bool(tonWithdrawal),
            "canWithdrawTon": .bool(tonWithdrawal && peer?._asPeer().groupAccess.isCreator == true),
            "canWithdrawStars": .bool(stars?.balances.withdrawEnabled == true),
            "unlockAt": .int(Int(stars?.balances.nextWithdrawalTimestamp ?? 0)),
            "clockOffset": .int(Int(context.timestamp) - Int(Date().timeIntervalSince1970)),
            "adsURL": .string(adsURL ?? ""),
            "affiliate": .bool(context.appConfiguration.getBoolValue("starref_connect_allowed", orElse: false)),
            "tonRows": .list(tonRows), "starRows": .list(starRows),
            "tonLoading": .bool(tonHistory.isLoading), "starsLoading": .bool(starHistory?.isLoading == true),
            "moreTon": .bool(tonHistory.canLoadMore), "moreStars": .bool(starHistory?.canLoadMore == true)
        ])
    }

    private func chart(_ id: String, title: String, graph: StatsGraph?, type: MonetizationChartKind, rate: Double, load: @escaping (StatsGraph, Int64) -> Signal<StatsGraph?, NoError>) -> Value? {
        guard let graph, !graph.isEmpty else {
            charts?.clear(id)
            return nil
        }
        let value = charts?.update(id, graph: graph, kind: type, seriesCount: 1, rate: rate, loadDetails: load) ?? .record(["id": .string(id), "state": .string("unavailable")])
        return .record(["title": .string(title), "chart": value])
    }

    private func skeleton(_ id: String, seriesCount: Int) -> Value {
        if let current = skeletonValues[id] { return current }
        let value = charts?.setSkeleton(id, seriesCount: seriesCount) ?? .record(["id": .string(id), "state": .string("skeleton"), "seriesCount": .int(seriesCount)])
        skeletonValues[id] = value
        return value
    }

    func observeAds(_ update: @escaping (Value) -> Void) -> () -> Void {
        let level = AppActions.perform(.monetizationMinChannelRestrictAdsLevel, context) ?? 50
        let status: Signal<(ChannelBoostStatus?, MyBoostStatus?), NoError> = .single((nil, nil)) |> then(combineLatest(
            context.engine.peers.getChannelBoostStatus(peerId: peerId),
            context.engine.peers.getMyBoostStatus()
        ))
        let restricted = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.AdsRestricted(id: peerId))
        let disposable = (combineLatest(status, restricted) |> deliverOnMainQueue).start(next: { [weak self] status, restricted in
            guard let self else { return }
            self.boostStatus = status.0
            self.myBoostStatus = status.1
            self.adsRestricted = restricted
            update(.record([
                "ready": .bool(status.0 != nil && status.1 != nil),
                "restricted": .bool(restricted),
                "level": .int(Int(level)),
                "unlocked": .bool(status.0.map { $0.level >= level } ?? false)
            ]))
        })
        return { disposable.dispose() }
    }

    func setAdsRestricted(_ restricted: Bool) {
        let level = AppActions.perform(.monetizationMinChannelRestrictAdsLevel, context) ?? 50
        guard let boostStatus, boostStatus.level >= level, restricted != adsRestricted else { return }
        adsRequest.set(context.engine.peers.updateChannelRestrictAdMessages(peerId: peerId, restricted: restricted).start())
    }

    func showAdBoosts() {
        guard let peer, let boostStatus, let myBoostStatus else { return }
        let level = AppActions.perform(.monetizationMinChannelRestrictAdsLevel, context) ?? 50
        AppActions.perform(.monetizationShowAdBoosts, context, (peer._asPeer(), boostStatus, myBoostStatus, level))
    }

    func loadMore(_ mode: String) {
        if mode == "TON" { tonTransactions.loadMore() }
        if mode == "XTR" { starTransactions?.loadMore() }
    }

    func openTransaction(_ id: String, origin: LoomView?) {
        guard let transaction = transactions[id] else { return }
        guard let controller = AppActions.perform(.monetizationMakeStarTransactionModal, context, (peerId, transaction.currency == .ton ? peer : transaction.peer, transaction.native)) ?? nil else { return }
        if transaction.currency == .stars {
            showModal(with: controller, for: context.window, morphSource: { [weak origin] in
                origin?.interactionView(id: id)
            })
        } else {
            showModal(with: controller, for: context.window)
        }
    }

    func checkWithdrawal(event: String, progress: Bool, call: LoomCall) {
        let request = context.engine.peers.checkStarsRevenueWithdrawalAvailability()
        let signal = (progress ? showModalProgress(signal: request, for: context.window) : request) |> deliverOnMainQueue
        withdrawal.set(signal.start(error: { error in
            switch error {
            case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing:
                call.send(event, [.string("tooFresh")])
            case .requestPassword:
                call.send(event, [.string("password")])
            default:
                call.send(event, [.string("unknown")])
            }
        }, completed: { call.send(event, [.string("none")]) }))
    }

    func authorizeWithdrawal(event: String, amount: Int64?, call: LoomCall) {
        let context = self.context
        let peerId = self.peerId
        guard let password = InputPasswordController(context: context, title: L.monetization.withdrawEnterPasswordTitle, desc: L.monetization.withdrawEnterPasswordText, checker: { value in
            context.engine.peers.requestStarsRevenueWithdrawalUrl(peerId: peerId, ton: amount == nil, amount: amount, password: value)
            |> deliverOnMainQueue
            |> afterNext { url in call.send(event, [.string(url)]) }
            |> ignoreValues
            |> mapError { error in
                switch error {
                case .invalidPassword: return .wrong
                case .limitExceeded: return .custom(L.login.floodWait)
                case .amountTooSmall: return .custom(amount == nil ? L.fragmentMonetization.controllerWithdrawMinimum : L.fragment.starsMinWithdraw(Int(context.appConfiguration.getGeneralValue("stars_revenue_withdrawal_min", orElse: 1000))))
                case .generic: return .generic
                default: return .custom(L.monetization.withdrawErrorText)
                }
            }
        }) else { return }
        showModal(with: password, for: context.window)
    }

    private static func transaction(_ value: StarsContext.State.Transaction) -> Transaction {
        let source: RevenueTransactionType.Source
        let peer: EnginePeer?
        switch value.peer {
        case let .peer(value): source = .peer; peer = value
        case .appStore: source = .appstore; peer = nil
        case .fragment: source = .fragment; peer = nil
        case .playMarket: source = .playmarket; peer = nil
        case .premiumBot: source = .premiumbot; peer = nil
        case .unsupported: source = .unknown; peer = nil
        case .ads: source = .ads; peer = nil
        case .apiLimitExtension: source = .apiLimitExtension; peer = nil
        }
        let type: RevenueTransactionType = value.count.amount > .zero ? .incoming(source) : .outgoing(source)
        return .init(id: value.id, currency: value.count.currency, amount: value.count.amount, date: value.date, peer: peer, type: type, native: value)
    }

    private static func transactionID(_ transaction: Transaction) -> String {
        "transaction.\(transaction.currency.stringValue).\(transaction.id).\(transaction.type.identifier).\(transaction.native.flags.contains(.isRefund))"
    }

    private func row(_ transaction: Transaction, thumbnails: inout [String: LoomMediaImages.Item]) -> Value {
        let id = Self.transactionID(transaction)
        let presentation = AppActions.perform(.monetizationTransactionRowPresentation, context, transaction.native) ?? (title: "", date: stringForFullDate(timestamp: transaction.date), detail: nil)
        var size = 44
        let image: String
        if let media = thumbnail(transaction) {
            thumbnails[id] = media
            image = LoomMediaImages.name(id)
        } else if let peer = transaction.peer {
            image = LoomPeerAvatars.name(peer.id)
        } else {
            size = 40
            switch transaction.type.source {
            case .appstore: image = "icon.fragmentTransactionStars"
            case .playmarket: image = "icon.fragmentTransactionAndroid"
            case .premiumbot: image = "icon.fragmentTransactionPremiumBot"
            case .apiLimitExtension: image = "icon.fragmentTransactionBroadcast"
            default: image = "icon.fragmentTransactionFragment"
            }
        }
        let paid = transaction.native.paidMessageId != nil && !transaction.native.media.isEmpty && thumbnails[id] != nil
        let negative = transaction.amount.value < 0
        let preview = transaction.native.flags.contains(.isStarGiftAuctionBid) ? nil : transaction.native.starGift.flatMap { $0.generic?.file ?? $0.unique?.file }
        return .record([
            "id": .string(id), "title": .string(presentation.title), "date": .string(presentation.date),
            "detail": presentation.detail.map(Value.string) ?? .null,
            "preview": preview.map { .string(String($0.fileId.id)) } ?? .null,
            "amount": .string((negative ? "" : "+") + transaction.amount.string(transaction.currency)),
            "negative": .bool(negative), "image": .string(image), "size": .int(size), "radius": .int(paid ? 10 : size / 2), "protected": .bool(paid)
        ])
    }

    private func thumbnail(_ transaction: Transaction) -> LoomMediaImages.Item? {
        let account = context.account
        let native = transaction.native
        if let media = native.media.first, let messageId = native.paidMessageId {
            let reference = StarsTransactionReference(peerId: messageId.peerId, ton: transaction.currency == .ton, id: transaction.id, isRefund: native.flags.contains(.isRefund))
            if let image = media as? TelegramMediaImage {
                return .init(media: image, dimensions: image.representationForDisplayAtSize(PixelDimensions(CGSize(width: 44, height: 44)))?.dimensions.size) { scale in
                    chatMessagePhoto(account: account, imageReference: .starsTransaction(transaction: reference, media: image), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                }
            }
            if let file = media as? TelegramMediaFile {
                return .init(media: file, dimensions: file.dimensions?.size) { scale in
                    chatMessageVideo(account: account, fileReference: .starsTransaction(transaction: reference, media: file), scale: scale)
                }
            }
            return nil
        }
        if let photo = native.photo {
            return .init(media: photo, dimensions: photo.dimensions?.size) { scale in
                Signal { subscriber in
                    let disposables = DisposableSet()
                    disposables.add(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start())
                    disposables.add(chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion))
                    return disposables
                }
            }
        }
        return nil
    }
}
extension StarsContext.State {
    var usdRate: Double {
        return 0.01
    }
    var fractional: Double {
        return currencyToFractionalAmount(value: balance.totalValue, currency: XTR) ?? 0
    }
    var usdAmount: String {
        return "$" + "\(self.fractional * self.usdRate)".prettyCurrencyNumberUsd
    }
    
}
