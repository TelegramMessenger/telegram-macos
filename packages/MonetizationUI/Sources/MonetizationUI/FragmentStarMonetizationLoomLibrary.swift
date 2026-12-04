import Cocoa
import CurrencyFormat
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramUtils
import TGUIKit

enum FragmentStarMonetizationLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, revenueContext: StarsRevenueStatsContext?) -> (libraries: LoomLibraries, layers: LoomHostedLayerFactory, images: LoomPeerAvatars) {
        let session = Session(context: context, peerId: peerId, revenue: revenueContext)
        let libraries = LoomLibraries([LoomTelegramLibraries.starMonetization])
        libraries.implementSource("starMonetization.dashboard") { _, _, update in
            session.observe(update)
        }
        libraries.implementAction("starMonetization.loadMore") { args, _ in
            session.pages[args[0].text]?.loadMore()
        }
        libraries.implementAction("starMonetization.transaction") { args, call in
            session.openTransaction(args[0].text, call: call)
        }
        libraries.implementAction("starMonetization.withdraw") { args, call in
            session.withdraw(event: args[0].text, call: call)
        }
        libraries.implementAction("starMonetization.withdrawPassword") { args, call in
            guard let amount = args[0].asInt else { return }
            session.withdrawPassword(amount: Int64(amount), title: args[1].text, description: args[2].text, event: args[3].text, call: call)
        }
        let layers: LoomHostedLayerFactory = { [weak session] element in
            let prefix = "starsTransactionGift:"
            let name = element.style.image
            guard let session, name.hasPrefix(prefix), let file = session.gift(String(name.dropFirst(prefix.count))) else { return nil }
            return GiftStickerHost(account: session.context.account, file: file, playPolicy: .onceEnd)
        }
        return (libraries, layers, session.images)
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let revenue: StarsRevenueStatsContext
        let pages: [String: StarsTransactionsContext]
        let images: LoomPeerAvatars
        let charts: (any MonetizationChartBuilder)?
        private let photos: LoomMediaImages
        private let withdrawalCheck = MetaDisposable()
        private var stats: StarsRevenueStats?
        private var transactions: [String: Transaction] = [:]
        private var photoKeys: Set<String> = []
        private var graph: StatsGraph?
        private var chart: Value = .null
        private var skeletonChart: Value?
        private var started = false

        init(context: any AccountContextProtocol, peerId: PeerId, revenue: StarsRevenueStatsContext?) {
            self.context = context
            self.peerId = peerId
            self.revenue = revenue ?? StarsRevenueStatsContext(account: context.account, peerId: peerId, ton: false)
            let subject = StarsTransactionsContext.Subject.peer(peerId: peerId, ton: false)
            pages = [
                "all": context.engine.payments.peerStarsTransactionsContext(subject: subject, mode: .all),
                "incoming": context.engine.payments.peerStarsTransactionsContext(subject: subject, mode: .incoming),
                "outgoing": context.engine.payments.peerStarsTransactionsContext(subject: subject, mode: .outgoing),
            ]
            photos = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
            images = LoomPeerAvatars(account: context.account, fallback: photos, placeholderFont: { _ in .avatar(20) })
            charts = AppActions.perform(.monetizationMakeChartBuilder, context)
        }

        deinit {
            withdrawalCheck.dispose()
        }

        func observe(_ update: @escaping (Value) -> Void) -> () -> Void {
            guard let all = pages["all"], let incoming = pages["incoming"], let outgoing = pages["outgoing"] else { return {} }
            let showAds = peerId != context.peerId
            let adsUrl: Signal<String?, NoError> = showAds ? .single(nil) |> then(context.engine.peers.requestStarsRevenueAdsAccountlUrl(peerId: peerId)) : .single(nil)
            if !started {
                started = true
                revenue.reload()
                pages.values.forEach { $0.loadMore() }
            }
            let signal = combineLatest(revenue.state, all.state, incoming.state, outgoing.state, adsUrl) |> deliverOnMainQueue
            let disposable = signal.start(next: { [weak self] revenue, all, incoming, outgoing, url in
                guard let self else { return }
                guard let stats = revenue.stats ?? self.stats else {
                    let skeleton = self.skeletonChart ?? self.charts?.setSkeleton("revenue", seriesCount: 1) ?? .record(["id": .string("revenue"), "state": .string("skeleton"), "seriesCount": .int(1)])
                    self.skeletonChart = skeleton
                    update(.record(["loaded": .bool(false), "showAds": .bool(showAds), "chart": skeleton]))
                    return
                }
                self.stats = stats
                if self.graph != stats.revenueGraph {
                    self.graph = stats.revenueGraph
                    let graph = stats.revenueGraph
                    if !graph.isEmpty {
                        let revenue = self.revenue
                        self.chart = self.charts?.update("revenue", graph: graph, kind: .currency(XTR), seriesCount: 1, rate: stats.usdRate, loadDetails: { graph, x in
                            revenue.loadDetailedGraph(graph, x: x)
                        }) ?? .record(["id": .string("revenue"), "state": .string("unavailable")])
                    } else {
                        self.chart = .null
                    }
                }
                let pages = ["all": all, "incoming": incoming, "outgoing": outgoing]
                self.transactions.removeAll(keepingCapacity: true)
                var photoItems: [String: LoomMediaImages.Item] = [:]
                let result = pages.mapValues { page in
                    let rows = page.transactions.map { native in
                        let transaction = Transaction(native)
                        self.transactions[transaction.id] = transaction
                        if let photo = transaction.webPhoto {
                            let account = self.context.account
                            photoItems[transaction.id] = .init(media: photo, dimensions: photo.dimensions?.size, signal: { scale in
                                Signal { subscriber in
                                    let disposables = DisposableSet()
                                    disposables.add(chatMessageWebFilePhoto(account: account, photo: photo, scale: scale).start(next: subscriber.putNext, completed: subscriber.putCompletion))
                                    disposables.add(fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: .standalone(resource: photo.resource)).start())
                                    return disposables
                                }
                            })
                        }
                        return transaction.record
                    }
                    return FragmentStarMonetizationLoomLibrary.page(rows, canLoadMore: page.canLoadMore, loading: page.isLoading)
                }
                self.images.update(self.transactions.values.compactMap { $0.peer?._asPeer() })
                self.photos.update(photoItems)
                let photoKeys = Set(photoItems.keys)
                self.photos.remove(Array(self.photoKeys.subtracting(photoKeys)))
                self.photoKeys = photoKeys
                update(FragmentStarMonetizationLoomLibrary.dashboard(balances: stats.balances, rate: stats.usdRate, chart: self.chart, showAds: showAds, adsUrl: url, clockOffset: self.context.timeDifference, pages: result))
            })
            return { disposable.dispose() }
        }

        func openTransaction(_ id: String, call: LoomCall) {
            guard let transaction = transactions[id] else { return }
            let view = call.origin as? LoomView
            guard let modal = Star_TransactionScreen(context: context, fromPeerId: peerId, peer: transaction.peer, transaction: transaction.native) else { return }
            showModal(with: modal, for: (view?.window as? Window) ?? context.window, morphSource: { [weak view] in view?.interactionView(id: id) })
        }

        func gift(_ id: String) -> TelegramMediaFile? {
            transactions[id]?.gift
        }

        func withdraw(event: String, call: LoomCall) {
            guard let stats else { return }
            let window = ((call.origin as? NSView)?.window as? Window) ?? context.window
            let withdraw: (Int64) -> Void = { [weak self, weak window] amount in
                guard let self, let window else { return }
                let request = self.context.engine.peers.checkStarsRevenueWithdrawalAvailability()
                self.withdrawalCheck.set(showModalProgress(signal: request, for: window).start(error: { error in
                    switch error {
                    case .requestPassword:
                        call.send(event, [.int(Int(amount)), .string("password")])
                    case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing:
                        call.send(event, [.int(Int(amount)), .string("restricted")])
                    default:
                        call.send(event, [.int(Int(amount)), .string("unavailable")])
                    }
                }))
            }
            guard let modal = LoomScreens.modal(
                "monetization.withdraw",
                context: context,
                native: [
                    "balance": stats.balances.availableBalance.amount,
                    "updates": revenue.state,
                    "withdraw": withdraw,
                ]
            ) else { return }
            showModal(with: modal, for: window)
        }

        func withdrawPassword(amount: Int64, title: String, description: String, event: String, call: LoomCall) {
            let context = self.context
            let peerId = self.peerId
            let modal = InputPasswordController(context: context, title: title, desc: description, checker: { password in
                context.engine.peers.requestStarsRevenueWithdrawalUrl(peerId: peerId, ton: false, amount: amount, password: password)
                |> deliverOnMainQueue
                |> afterNext { url in call.send(event, [.string(url)]) }
                |> ignoreValues
                |> mapError { error in
                    switch error {
                    case .invalidPassword:
                        return .wrong
                    case .limitExceeded:
                        return .custom(L.login.floodWait)
                    case .generic:
                        return .generic
                    default:
                        return .custom(L.monetization.withdrawErrorText)
                    }
                }
            })
            if let modal {
                showModal(with: modal, for: ((call.origin as? NSView)?.window as? Window) ?? context.window)
            }
        }
    }

    static func page(_ rows: [Value], canLoadMore: Bool, loading: Bool) -> Value {
        .record(["rows": .list(rows), "canLoadMore": .bool(canLoadMore), "loading": .bool(loading)])
    }

    static func dashboard(balances: StarsRevenueStats.Balances, rate: Double, chart: Value, showAds: Bool, adsUrl: String?, clockOffset: Double, pages: [String: Value]) -> Value {
        let available = balances.availableBalance.amount
        let current = balances.currentBalance.amount
        func usd(_ amount: StarsAmount) -> Value {
            let dollars = (currencyToFractionalAmount(value: amount.totalValue, currency: XTR) ?? 0) * rate
            return .string("$" + String(dollars).prettyCurrencyNumberUsd)
        }
        return .record([
            "loaded": .bool(true),
            "available": .int(Int(available.value)), "availablePositive": .bool(available.totalValue > 0), "availableUSD": usd(available),
            "current": .int(Int(current.value)), "currentUSD": usd(current),
            "withdrawEnabled": .bool(balances.withdrawEnabled), "withdrawalDeadline": balances.nextWithdrawalTimestamp.map { .int(Int($0)) } ?? .null,
            "clockOffset": .double(clockOffset), "showAds": .bool(showAds), "adsUrl": adsUrl.map(Value.string) ?? .null,
            "pages": .record(pages), "chart": chart,
        ])
    }

    struct Transaction {
        let native: StarsContext.State.Transaction
        let peer: EnginePeer?
        let source: String

        init(_ native: StarsContext.State.Transaction) {
            self.native = native
            if case let .peer(peer) = native.peer {
                self.peer = peer
            } else {
                self.peer = nil
            }
            switch native.peer {
            case .peer: source = "peer"
            case .appStore: source = "appStore"
            case .fragment: source = "fragment"
            case .playMarket: source = "playMarket"
            case .premiumBot: source = "premiumBot"
            case .unsupported: source = "unknown"
            case .ads: source = "ads"
            case .apiLimitExtension: source = "apiLimitExtension"
            }
        }

        var id: String {
            "transaction.\(source).\(native.count.amount.value > 0 ? "+" : "-").\(native.id)"
        }

        var webPhoto: TelegramMediaWebFile? {
            native.media.isEmpty || native.paidMessageId == nil ? native.photo : nil
        }

        var gift: TelegramMediaFile? {
            guard !native.flags.contains(.isStarGiftAuctionBid), let gift = native.starGift else { return nil }
            return gift.generic?.file ?? gift.unique?.file
        }

        var record: Value {
            let native = self.native
            let amount = native.count.amount
            let title = peer?._asPeer().displayTitle ?? ""
            let image = webPhoto != nil ? LoomMediaImages.name(id) : (peer.map { LoomPeerAvatars.name($0.id) } ?? "")
            return .record([
                "id": .string(id), "source": .string(source), "title": .string(title), "date": .string(stringForFullDate(timestamp: native.date)),
                "description": native.description.map(Value.string) ?? .null, "amount": .string(amount.string(native.count.currency)),
                "positive": .bool(amount.value > 0), "negative": .bool(amount.value < 0), "isTon": .bool(native.count.currency == .ton),
                "image": .string(image), "mediaPurchase": .bool(!native.media.isEmpty), "gift": .bool(native.starGift != nil), "giftPreview": .bool(gift != nil),
                "giftResale": .bool(native.flags.contains(.isStarGiftResale)), "giftBid": .bool(native.flags.contains(.isStarGiftAuctionBid)),
                "refund": .bool(native.flags.contains(.isRefund)), "sentGift": .bool(native.flags.contains(.isGift)), "reaction": .bool(native.flags.contains(.isReaction)),
                "prize": .bool(native.giveawayMessageId != nil), "paidMessages": native.paidMessageCount.map { .int(Int($0)) } ?? .null,
                "premiumMonths": native.premiumGiftMonths.map { .int(Int($0)) } ?? .null, "commission": native.starrefCommissionPermille.map { .string("\($0.decemial.string)%") } ?? .null,
                "broadcast": native.floodskipNumber.map { .int(Int($0)) } ?? .null, "subscription": native.subscriptionPeriod.map { .int(Int($0)) } ?? .null,
                "tonTitle": .string(native.title ?? ""), "failed": .bool(native.flags.contains(.isFailed)), "pending": .bool(native.flags.contains(.isPending)),
            ])
        }
    }
}
