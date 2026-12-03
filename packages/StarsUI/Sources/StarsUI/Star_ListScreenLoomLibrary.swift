import AlertsUI
import AppAnalytics
import Cocoa
import ColorPalette
import CurrencyFormat
import DateUtils
import Foundation
import HiddenChats
import InAppPurchaseManager
import InputDataUI
import LocalAnimations
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import PremiumUI
import SceneEffects
import ShortPeerRow
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit

public enum Star_ListScreenLoomLibrary {
    public struct Configuration {
        public let libraries: LoomLibraries
        public let media: LoomNativeControlFactory
        public let layers: LoomHostedLayerFactory
        public let images: LoomImageSource
        public let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
        public let analyticsScreen: String
    }

    public static func make(
        context: any AccountContextProtocol,
        currency: CurrencyAmount.Currency,
        source: Star_ListScreenSource,
        analyticsContext: AnalyticsContext?,
        onPurchased: (() -> Void)?
    ) -> Configuration {
        let session = Session(
            context: context,
            currency: currency,
            source: source,
            analyticsContext: analyticsContext,
            onPurchased: onPurchased
        )
        let presentation = session.screen.analytics.beginPresentation()
        defer { presentation.end() }

        let libraries = LoomLibraries([LoomTelegramLibraries.starsList])
        session.libraries = libraries
        installHandlers(libraries: libraries, session: session)

        return Configuration(
            libraries: libraries,
            media: makeMedia(context: context),
            layers: makeLayers(context: context, previewFile: { [weak session] key in session?.previewFiles[key] }),
            images: session.avatars,
            modal: makeModal(session: session),
            analyticsScreen: analyticsScreen(currency: currency, source: source)
        )
    }

    private static func analyticsScreen(currency: CurrencyAmount.Currency, source: Star_ListScreenSource) -> String {
        if currency == .ton {
            return AnalyticsScreen.tonBalance.rawValue
        }
        switch source {
        case .account:
            return AnalyticsScreen.starsBalance.rawValue
        case .gift:
            return AnalyticsScreen.starsGift.rawValue
        default:
            return AnalyticsScreen.starsPurchase.rawValue
        }
    }

    private static func makeModal(session: Session) -> (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController {
        return { controller, interactions, size in
            let modal = LoomModalController(controller, modalInteractions: interactions, size: size)
            modal.analyticsContext = session.screen.analytics
            controller.analyticsContext = session.screen.analytics
            let existingOnDeinit = modal.onDeinit
            modal.onDeinit = {
                session.close()
                existingOnDeinit?()
            }
            let existingClose = controller.onClose
            controller.onClose = { [weak controller] in
                controller?.onScroll = nil
                session.close()
                existingClose?()
            }
            controller.onScroll = { [weak session] offset, _ in
                session?.scrolled.set(offset > 0)
            }
            return modal
        }
    }

    private static func installHandlers(libraries: LoomLibraries, session: Session) {
        libraries.implementSource("starsList.data") { _, _, update in
            session.startObserving()
            let disposable = (session.statePromise.get() |> deliverOnMainQueue).start(next: { state in
                update(session.makeDataValue(state))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("starsList.scrolled") { _, _, update in
            let disposable = (session.scrolled.get() |> deliverOnMainQueue).start(next: { value in
                update(.bool(value))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("starsList.buy") { args, call in
            guard let id = args.first?.asString else { return }
            session.buy(optionId: id, call: call)
        }
        libraries.implementAction("starsList.buyMore") { _, call in
            session.buyMore(call: call)
        }
        libraries.implementAction("starsList.giftStars") { _, _ in
            session.giftStars()
        }
        libraries.implementAction("starsList.openAffiliate") { _, _ in
            session.openAffiliate()
        }
        libraries.implementAction("starsList.openStatsOrWithdraw") { _, call in
            session.openStatsOrWithdraw(call: call)
        }
        libraries.implementAction("starsList.withdrawTo") { args, call in
            guard let destination = args.first?.asString else { return }
            session.withdrawTo(destination: destination, call: call)
        }
        libraries.implementAction("starsList.openTransaction") { args, call in
            guard args.count >= 2, let key = args[0].asString, let rowId = args[1].asString else { return }
            session.openTransaction(key: key, rowId: rowId, call: call)
        }
        libraries.implementAction("starsList.openSubscription") { args, call in
            guard args.count >= 2, let key = args[0].asString, let rowId = args[1].asString else { return }
            session.openSubscription(key: key, rowId: rowId, call: call)
        }
        libraries.implementAction("starsList.loadMoreTransactions") { _, _ in
            session.loadMoreTransactions()
        }
        libraries.implementAction("starsList.loadMoreSubscriptions") { _, _ in
            session.loadMoreSubscriptions()
        }
        libraries.implementAction("starsList.openRecommendedApps") { _, call in
            session.openRecommendedApps(call: call)
        }
    }

    private static let listSceneSize = CGSize(width: 360, height: 150)

    private static func makeMedia(context: any AccountContextProtocol) -> LoomNativeControlFactory {
        return { [weak context] element, _ in
            guard let context else { return nil }
            switch element.style.image {
            case "starsList:scene:star":
                return StarsSceneView(scene: .goldenStar, star: .shown, background: .list, placement: .anchored(listSceneSize), interactive: true, size: element.frame.size)
            case "starsList:scene:gift":
                return StarsSceneView(scene: .goldenStar, star: .hidden, background: .list, placement: .anchored(listSceneSize), interactive: true, size: element.frame.size)
            case "starsList:scene:ton":
                return StarsSceneView(scene: .diamond, background: .list, placement: .stretch, interactive: true, size: element.frame.size, fallbackContext: context)
            default:
                return nil
            }
        }
    }

    private static func makeLayers(context: any AccountContextProtocol, previewFile: @escaping (String) -> TelegramMediaFile?) -> LoomHostedLayerFactory {
        let previewPrefix = "starsList:txPreview:"
        return { [weak context] element in
            guard let context else { return nil }
            let name = element.style.image
            guard name.hasPrefix(previewPrefix), let file = previewFile(String(name.dropFirst(previewPrefix.count))) else { return nil }
            return GiftStickerHost(account: context.account, file: file, playPolicy: .onceEnd)
        }
    }

    private struct OverviewBalance: Equatable {
        var ton: Int64
        var usdRate: Double

        var fractional: Double {
            currencyToFractionalAmount(value: Double(ton), currency: "TON") ?? 0
        }

        var usd: String {
            "$" + "\(fractional * usdRate)".prettyCurrencyNumberUsd
        }
    }

    private struct Option: Equatable {
        let amount: Int64
        let price: Int64
        let currency: String
        let id: String
        let storeProduct: InAppPurchaseManager.Product?

        var native: StarsTopUpOption {
            .init(count: amount, storeProductId: storeProduct?.id, currency: currency, amount: price, isExtended: false)
        }

        var formattedPrice: String {
            if let storeProduct {
                return formatCurrencyAmount(storeProduct.priceCurrencyAndAmount.amount, currency: storeProduct.priceCurrencyAndAmount.currency)
            }
            return formatCurrencyAmount(price, currency: currency)
        }
    }

    private struct State: Equatable {
        var currency: CurrencyAmount.Currency
        var myBalance: StarsAmount?
        var options: [Option]?
        var transactions: [Star_Transaction]?
        var canMakePayment: Bool
        var starsState: StarsContext.State?
        var subscriptions: [Star_Subscription] = []
        var revenueStats: StarsRevenueStats?
        var overviewBalance = OverviewBalance(ton: 0, usdRate: 0)
        var overviewAll = OverviewBalance(ton: 0, usdRate: 0)
        var withdrawError: RequestStarsRevenueWithdrawalError?
        var walletWithdrawalAvailable: Bool
        var walletWithdrawalAmount: Int64?

        var canWithdraw: Bool {
            guard let balances = revenueStats?.balances, balances.withdrawEnabled else { return false }
            return currency != .ton || (balances.availableBalance.amount.value > 0 && walletWithdrawalAmount == nil)
        }
    }

    private static let overviewShape = LoomShape.builder(["whole", "decimal", "usdWhole", "usdDecimal", "spoken"])
    private static let optionShape = LoomShape.builder(["id", "amount", "formattedPrice"])
    private static let subscriptionShape = LoomShape.builder(["key", "avatar", "title", "productTitle", "productPhoto", "status", "amount", "renewDate"])
    private static let transactionShape = LoomShape.builder(["key", "incoming", "negative", "currency", "title", "desc", "date", "amountText", "spokenAmount", "thumbKind", "thumb", "previewSticker"])

    private static func splitDecimal(_ string: String) -> (String, String) {
        guard let dot = string.firstIndex(of: ".") else { return (string, "") }
        return (String(string[..<dot]), String(string[dot...]))
    }

    private static func overviewValue(_ balance: OverviewBalance) -> Value {
        let formatted = formatCurrencyAmount(balance.ton, currency: LocalTelegramCurrency.ton.rawValue).prettyCurrencyNumber
        let (whole, decimal) = splitDecimal(formatted)
        let usd = balance.usd
        let (usdWhole, usdDecimal) = splitDecimal(usd)
        let spoken = "\(formatted) TON, ≈\(usd)"
        return overviewShape.make([
            .string(whole),
            .string(decimal),
            .string(usdWhole),
            .string(usdDecimal),
            .string(spoken),
        ])
    }

    private static func transactionKey(_ transaction: Star_Transaction) -> String {
        "\(transaction.id)_\(transaction.type)"
    }

    private static func subscriptionKey(_ subscription: Star_Subscription) -> String {
        "\(subscription.peer.id.toInt64())_\(subscription.id)"
    }

    private static func previewFileKey(_ id: MediaId) -> String {
        "\(id.namespace)_\(id.id)"
    }

    private static func buildDataValue(
        context: any AccountContextProtocol,
        currency: CurrencyAmount.Currency,
        source: Star_ListScreenSource,
        myBalance: StarsAmount?,
        options: [Option]?,
        transactions: [Star_Transaction]?,
        subscriptions: [Star_Subscription],
        canWithdraw: Bool,
        walletWithdrawalAvailable: Bool,
        walletWithdrawalAmount: Int64?,
        affiliateEnabled: Bool,
        hasRevenueStats: Bool,
        overviewAvailable: OverviewBalance,
        overviewTotal: OverviewBalance,
        isLoading: Bool,
        canLoadMoreSubscriptions: Bool,
        canLoadMoreTransactions: Bool,
        avatars: LoomPeerAvatars,
        mediaImages: LoomMediaImages,
        previewFiles: inout [String: TelegramMediaFile]
    ) -> Value {
        var peersToRegister: [Peer] = []
        var mediaToRegister: [String: LoomMediaImages.Item] = [:]

        let sourceName: String
        var suffix = ""
        var requested: Int64?
        var peerTitle = ""
        var giftAvatar = ""

        switch source {
        case .account:
            sourceName = "account"
        case let .buy(buySuffix, amount):
            sourceName = "buy"
            suffix = buySuffix ?? ""
            requested = amount
        case let .purchase(peer, amount):
            sourceName = "purchase"
            peerTitle = peer._asPeer().displayTitle
            requested = amount
        case let .purchaseSubscribe(peer, amount):
            sourceName = "purchaseSubscribe"
            peerTitle = peer._asPeer().displayTitle
            requested = amount
        case let .prolongSubscription(peer, amount):
            sourceName = "prolongSubscription"
            peerTitle = peer._asPeer().displayTitle
            requested = amount
        case let .reactions(peer, amount):
            sourceName = "reactions"
            peerTitle = peer._asPeer().displayTitle
            requested = amount
        case let .gift(peer):
            sourceName = "gift"
            peerTitle = peer._asPeer().displayTitle
            peersToRegister.append(peer._asPeer())
            giftAvatar = LoomPeerAvatars.name(peer.id)
        }

        let scene: String
        if currency == .ton {
            scene = "starsList:scene:ton"
        } else if case .gift = source {
            scene = "starsList:scene:gift"
        } else {
            scene = "starsList:scene:star"
        }

        let balanceRaw = myBalance?.value ?? 0
        let balanceText: String
        let balanceInfo: String
        let showTopUp: Bool
        switch currency {
        case .stars:
            balanceText = balanceRaw.formattedWithSeparator
            balanceInfo = ""
            showTopUp = true
        case .ton:
            balanceText = formatCurrencyAmount(balanceRaw, currency: TON).prettyCurrencyNumberUsd
            let usdRate = context.appConfiguration.getGeneralValueDouble("ton_usd_rate", orElse: 3)
            let value = Double(formatCurrencyAmount(balanceRaw, currency: TON)) ?? 0
            balanceInfo = "~\("\(value * usdRate)".prettyCurrencyNumberUsd)$"
            #if DEBUG || STABLE || BETA
            showTopUp = true
            #else
            showTopUp = false
            #endif
        }

        let optionsValue: Value
        if let options {
            optionsValue = .list(options.map { option in
                optionShape.make([
                    .string(option.id),
                    .int(Int(option.amount)),
                    .string(option.formattedPrice),
                ])
            })
        } else {
            optionsValue = .null
        }

        let subscriptionValues: [Value] = subscriptions.map { subscription in
            peersToRegister.append(subscription.peer._asPeer())
            let status: String
            switch subscription.state {
            case .active:
                status = "active"
            case .cancelled:
                status = "cancelled"
            case .expired:
                status = "expired"
            }
            var productPhoto = ""
            if let photo = subscription.native.photo {
                let mediaKey = "sub_photo_\(subscription.id)_\(photo.resource.id.stringRepresentation)"
                let account = context.account
                mediaToRegister[mediaKey] = LoomMediaImages.Item(
                    media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(mediaKey.hashValue)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []),
                    dimensions: photo.dimensions?.size ?? NSMakeSize(20, 20),
                    signal: { scale in
                        chatMessageWebFilePhoto(account: account, photo: photo, scale: scale)
                    }
                )
                _ = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: photo.resource)).start()
                productPhoto = LoomMediaImages.name(mediaKey)
            }
            return subscriptionShape.make([
                .string(subscriptionKey(subscription)),
                .string(LoomPeerAvatars.name(subscription.peer.id)),
                .string(subscription.peer._asPeer().displayTitle),
                .string(subscription.native.title ?? ""),
                .string(productPhoto),
                .string(status),
                .string("\(subscription.amount)"),
                .string(stringForMediumDate(timestamp: subscription.renewDate)),
            ])
        }

        let transactionValues: [Value] = (transactions ?? []).map { transaction in
            let incoming: Bool
            if case .incoming = transaction.type {
                incoming = true
            } else {
                incoming = false
            }

            let title: String
            switch transaction.type.source {
            case .appstore:
                title = L.star.listTransactionAppStore
            case .fragment:
                title = L.star.listTransactionFragment
            case .playmarket:
                title = L.star.listTransactionPlayMarket
            case .peer:
                if !transaction.native.media.isEmpty {
                    title = L.stars.transactionMediaPurchase
                } else {
                    title = transaction.peer?._asPeer().displayTitle ?? ""
                }
            case .premiumbot:
                title = L.star.listTransactionPremiumBot
            case .ads:
                title = L.star.listTransactionAds
            case .unknown:
                title = transaction.native.outgoingTonTitle ?? L.star.listTransactionUnknown
            case .apiLimitExtension:
                title = L.stars.introTransactionTelegramBotApiTitle
            }

            var date = stringForFullDate(timestamp: transaction.date)
            if transaction.native.flags.contains(.isRefund) {
                date += " — \(L.star.listRefund)"
            }
            if let status = transaction.native.outgoingTonStatus {
                date += " — \(status)"
            }

            let desc: String
            if transaction.native.flags.contains(.isStarGiftResale) {
                desc = transaction.amount.value < 0 ? L.star.transactionGiftPurchase : L.star.transactionGiftSale
            } else if transaction.native.flags.contains(.isStarGiftAuctionBid) {
                desc = L.stars.transactionGiftAuctionBid
            } else if let count = transaction.native.paidMessageCount {
                desc = L.star.transactionMessageFee(Int(count))
            } else if let premiumGiftMonths = transaction.native.premiumGiftMonths {
                desc = L.stars.transactionPremiumFor(Int(premiumGiftMonths))
            } else if let commission = transaction.native.starrefCommissionPermille {
                desc = L.stars.transactionCommission("\(commission.decemial.string)%")
            } else if !transaction.native.media.isEmpty {
                if case let .peer(peer) = transaction.native.peer {
                    desc = peer._asPeer().displayTitle
                } else {
                    desc = ""
                }
            } else if transaction.native.giveawayMessageId != nil {
                desc = L.stars.transactionReceivedPrize
            } else if transaction.native.starGift != nil {
                desc = L.stars.transactionGift
            } else if let floodskipNumber = transaction.native.floodskipNumber {
                desc = L.star.transactionBroadcastMessages(Int(floodskipNumber)).replacingOccurrences(of: "\(floodskipNumber)", with: floodskipNumber.formattedWithSeparator)
            } else if transaction.native.flags.contains(.isGift) {
                desc = L.stars.transactionReceivedGift
            } else if transaction.native.flags.contains(.isReaction) {
                desc = L.stars.transactionPaidReaction
            } else if let period = transaction.native.subscriptionPeriod {
                if period == 30 * 24 * 60 * 60 {
                    desc = L.stars.subscriptionPeriodMonthly
                } else if period == 7 * 24 * 60 * 60 {
                    desc = L.stars.subscriptionPeriodWeekly
                } else if period == 1 * 24 * 60 * 60 {
                    desc = L.stars.subscriptionPeriodDaily
                } else {
                    desc = L.stars.subscriptionPeriodUnknown
                }
            } else if let rawDesc = transaction.native.description {
                desc = rawDesc
            } else if transaction.amount.value > 0 {
                if transaction.native.flags.contains(.isRefund) {
                    desc = L.star.listRefund
                } else {
                    desc = L.stars.transactionTopUp
                }
            } else {
                desc = ""
            }

            let amountText = transaction.amount.string(transaction.currency)
            let negative = transaction.amount.value < 0
            let spokenPrefix = negative ? "" : "+"
            let spokenCurrency = transaction.currency == .ton ? "TON" : L.voiceOver.commonStars
            let spokenAmount = "\(spokenPrefix)\(amountText) \(spokenCurrency)"

            let thumbKind: String
            let thumb: String
            if let media = transaction.native.media.first, let messageId = transaction.native.paidMessageId {
                let reference = StarsTransactionReference(peerId: messageId.peerId, ton: transaction.currency == .ton, id: transaction.id, isRefund: transaction.native.flags.contains(.isRefund))
                let account = context.account
                let mediaKey = "tx_media_\(transactionKey(transaction))"
                if let image = media as? TelegramMediaImage {
                    let dims = image.representationForDisplayAtSize(PixelDimensions(NSMakeSize(44, 44)))?.dimensions.size ?? NSMakeSize(44, 44)
                    mediaToRegister[mediaKey] = LoomMediaImages.Item(media: image, dimensions: dims, signal: { scale in
                        chatMessagePhoto(account: account, imageReference: ImageMediaReference.starsTransaction(transaction: reference, media: image), scale: scale, synchronousLoad: false, autoFetchFullSize: true)
                    })
                } else if let file = media as? TelegramMediaFile {
                    let dims = file.dimensions?.size ?? NSMakeSize(44, 44)
                    mediaToRegister[mediaKey] = LoomMediaImages.Item(media: file, dimensions: dims, signal: { scale in
                        chatMessageVideo(account: account, fileReference: .starsTransaction(transaction: reference, media: file), scale: scale)
                    })
                }
                thumbKind = "media"
                thumb = LoomMediaImages.name(mediaKey)
            } else if let photo = transaction.native.photo {
                let account = context.account
                let mediaKey = "tx_photo_\(transactionKey(transaction))_\(photo.resource.id.stringRepresentation)"
                mediaToRegister[mediaKey] = LoomMediaImages.Item(
                    media: TelegramMediaImage(imageId: MediaId(namespace: 0, id: Int64(mediaKey.hashValue)), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: []),
                    dimensions: photo.dimensions?.size ?? NSMakeSize(44, 44),
                    signal: { scale in
                        chatMessageWebFilePhoto(account: account, photo: photo, scale: scale)
                    }
                )
                _ = fetchedMediaResource(mediaBox: account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: photo.resource)).start()
                thumbKind = "photo"
                thumb = LoomMediaImages.name(mediaKey)
            } else if let peer = transaction.peer {
                peersToRegister.append(peer._asPeer())
                thumbKind = "avatar"
                thumb = LoomPeerAvatars.name(peer.id)
            } else {
                thumbKind = "icon"
                switch transaction.type.source {
                case .appstore:
                    thumb = "icon.starTxStars"
                case .fragment, .ads, .unknown:
                    thumb = "icon.starTxRowFragment"
                case .playmarket:
                    thumb = "icon.starTxRowAndroid"
                case .premiumbot:
                    thumb = "icon.starTxRowPremiumBot"
                case .apiLimitExtension:
                    thumb = "icon.starTxPaidBroadcast"
                case .peer:
                    thumb = ""
                }
            }

            var previewSticker = ""
            if let gift = transaction.native.starGift, !transaction.native.flags.contains(.isStarGiftAuctionBid),
               let file = gift.generic?.file ?? gift.unique?.file {
                let key = previewFileKey(file.fileId)
                previewFiles[key] = file
                previewSticker = "starsList:txPreview:\(key)"
            }

            return transactionShape.make([
                .string(transactionKey(transaction)),
                .bool(incoming),
                .bool(negative),
                .string(transaction.currency == .ton ? "ton" : "stars"),
                .string(title),
                .string(desc),
                .string(date),
                .string(amountText),
                .string(spokenAmount),
                .string(thumbKind),
                .string(thumb),
                .string(previewSticker),
            ])
        }

        if !peersToRegister.isEmpty {
            avatars.update(peersToRegister)
        }
        if !mediaToRegister.isEmpty {
            mediaImages.update(mediaToRegister)
        }

        let showOverview = hasRevenueStats && currency == .ton
        return .record([
            "ready": .bool(myBalance != nil),
            "blurEnabled": .bool(System.blurEnabled),
            "currency": .string(currency == .ton ? "ton" : "stars"),
            "source": .string(sourceName),
            "suffix": .string(suffix),
            "requested": requested.map { .int(Int($0)) } ?? .null,
            "peerTitle": .string(peerTitle),
            "giftAvatar": .string(giftAvatar),
            "scene": .string(scene),
            "balance": .int(Int(balanceRaw)),
            "balanceText": .string(balanceText),
            "balanceHeaderText": .string(balanceRaw.formattedWithSeparator),
            "balanceInfo": .string(balanceInfo),
            "showTopUp": .bool(showTopUp),
            "canWithdraw": .bool(canWithdraw),
            "walletWithdrawalAvailable": .bool(walletWithdrawalAvailable),
            "walletWithdrawalText": .string(walletWithdrawalAmount.map { fragmentGiftDisplayPrice($0) } ?? ""),
            "affiliateEnabled": .bool(affiliateEnabled),
            "hasRevenueStats": .bool(showOverview),
            "overviewAvailable": showOverview ? overviewValue(overviewAvailable) : .null,
            "overviewTotal": showOverview ? overviewValue(overviewTotal) : .null,
            "options": optionsValue,
            "subscriptions": .list(subscriptionValues),
            "transactions": .list(transactionValues),
            "isLoading": .bool(isLoading),
            "canLoadMoreSubscriptions": .bool(canLoadMoreSubscriptions),
            "canLoadMoreTransactions": .bool(canLoadMoreTransactions),
        ])
    }

    private final class Session {
        let context: any AccountContextProtocol
        let currency: CurrencyAmount.Currency
        let source: Star_ListScreenSource
        let onPurchased: (() -> Void)?
        let screen: StarsScreenContext
        let starsContext: StarsContext
        let starsSubscriptionsContext: StarsSubscriptionsContext
        let transactions: StarsTransactionsContext
        let starsRevenue: StarsRevenueStatsContext
        let paymentDisposable = MetaDisposable()
        let mediaImages: LoomMediaImages
        let avatars: LoomPeerAvatars
        let scrolled = ValuePromise(false, ignoreRepeated: true)
        let statePromise: ValuePromise<State>
        let stateValue: Atomic<State>
        let isPersonalTon: Bool
        let commercialPeerId: PeerId?
        let invoiceTopupDisabled: Bool

        weak var libraries: LoomLibraries?
        var previewFiles: [String: TelegramMediaFile] = [:]
        private var started = false
        private var walletWithdrawalInProgress = false
        private weak var withdrawalDestinationModal: LoomModalController?
        private var optionsById: [String: Option] = [:]
        private var transactionsByKey: [String: Star_Transaction] = [:]
        private var subscriptionsByKey: [String: Star_Subscription] = [:]

        init(
            context: any AccountContextProtocol,
            currency: CurrencyAmount.Currency,
            source: Star_ListScreenSource,
            analyticsContext: AnalyticsContext?,
            onPurchased: (() -> Void)?
        ) {
            self.context = context
            self.currency = currency
            self.source = source
            self.onPurchased = onPurchased
            self.screen = StarsScreenContext(context: context, source: source, analyticsContext: analyticsContext)
            self.screen.disposables.add(paymentDisposable)

            self.starsContext = context.currencyContext(currency)
            self.starsSubscriptionsContext = context.starsSubscriptionsContext
            self.transactions = context.engine.payments.peerStarsTransactionsContext(subject: .starsContext(starsContext), mode: .all)
            self.starsRevenue = context.engine.payments.peerStarsRevenueContext(peerId: context.peerId, ton: currency == .ton)

            self.mediaImages = LoomMediaImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
            self.avatars = LoomPeerAvatars(account: context.account, fallback: mediaImages)

            let isPersonalTon: Bool
            if case .account = source {
                isPersonalTon = currency == .ton
            } else {
                isPersonalTon = false
            }
            self.isPersonalTon = isPersonalTon
            self.commercialPeerId = source.spendPurposePeerId
            self.invoiceTopupDisabled = starsSpendTopupInvoiceDisabled(context: context, source: source)

            var canMakePayment = true
            #if APP_STORE || DEBUG
            canMakePayment = context.inAppPurchaseManager.canMakePayments
            #endif
            let walletWithdrawalAvailable = isPersonalTon && context.appConfiguration.getBoolValue("wallet_available", orElse: false)
            let initialState = State(
                currency: currency,
                myBalance: nil,
                options: nil,
                transactions: nil,
                canMakePayment: canMakePayment,
                subscriptions: [],
                walletWithdrawalAvailable: walletWithdrawalAvailable
            )
            self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
            self.stateValue = Atomic(value: initialState)
        }

        func updateState(_ f: (State) -> State) {
            guard screen.isOpen else { return }
            statePromise.set(stateValue.modify(f))
        }

        func startObserving() {
            guard !started else { return }
            started = true

            starsContext.load(force: true)
            starsSubscriptionsContext.load(force: true)

            let products: Signal<[InAppPurchaseManager.Product], NoError>
            #if APP_STORE || DEBUG
            products = context.inAppPurchaseManager.availableProducts |> map {
                $0.filter { !$0.isSubscription }
            }
            #else
            products = .single([])
            #endif

            switch source {
            case let .gift(peer):
                screen.disposables.add(screen.preserving(combineLatest(context.engine.payments.starsGiftOptions(peerId: peer.id), products) |> deliverOnMainQueue).start(next: { [weak self] value, products in
                    guard let self else { return }
                    let options: [Option] = value.map { item in
                        let product = products.first(where: { $0.id == item.storeProductId })
                        return Option(amount: item.count, price: item.amount, currency: item.currency, id: "\(item.count)", storeProduct: product)
                    }
                    self.optionsById = Dictionary(options.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    self.updateState { current in
                        var current = current
                        current.options = options
                        return current
                    }
                }))
            default:
                screen.disposables.add(screen.preserving(combineLatest(context.engine.payments.starsTopUpOptions(), products) |> deliverOnMainQueue).start(next: { [weak self] value, products in
                    guard let self else { return }
                    let options: [Option] = value.map { item in
                        let product = products.first(where: { $0.id == item.storeProductId })
                        return Option(amount: item.count, price: item.amount, currency: item.currency, id: "\(item.count)", storeProduct: product)
                    }
                    self.optionsById = Dictionary(options.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                    self.updateState { current in
                        var current = current
                        current.options = options
                        return current
                    }
                }))
            }

            let visibility = HiddenChatsContext.context(for: context.account).visibility
            let transactionRecords = transactions.state |> map(\.transactions) |> distinctUntilChanged
            var transactionRevision = 0
            let projectedTransactions = combineLatest(queue: .mainQueue(), transactionRecords, visibility) |> map { records, visibility in
                let mappedTransactions: [Star_Transaction] = records
                    .filter { value in
                        if case let .peer(peer) = value.peer {
                            return visibility.allowsActivity(from: peer.id)
                        }
                        return true
                    }
                    .map { value in
                        var botPeer: EnginePeer?
                        let incoming = value.count.amount.value > 0
                        let txSource: Star_TransactionType.Source
                        switch value.peer {
                        case let .peer(peer):
                            txSource = .peer
                            botPeer = peer
                        case .appStore:
                            txSource = .appstore
                        case .fragment:
                            txSource = .fragment
                        case .playMarket:
                            txSource = .playmarket
                        case .premiumBot:
                            txSource = .premiumbot
                        case .ads:
                            txSource = .ads
                        case .unsupported:
                            txSource = .unknown
                        case .apiLimitExtension:
                            txSource = .apiLimitExtension
                        }
                        let type: Star_TransactionType = incoming ? .incoming(txSource) : .outgoing(txSource)
                        return Star_Transaction(id: value.id, currency: value.count.currency, amount: value.count.amount, date: value.date, name: "", peer: botPeer, type: type, native: value)
                    }
                var seenKeys = Set<String>()
                let uniqueTransactions = mappedTransactions.filter { seenKeys.insert(Star_ListScreenLoomLibrary.transactionKey($0)).inserted }

                transactionRevision &+= 1
                return (transactionRevision, visibility, uniqueTransactions)
            }

            var appliedTransactionRevision: Int?
            let combined = combineLatest(
                starsContext.state,
                starsSubscriptionsContext.state,
                projectedTransactions,
                starsRevenue.state,
                visibility
            ) |> deliverOnMainQueue

            screen.disposables.add(screen.preserving(combined).start(next: { [weak self] state, subscriptionState, transactionRecords, starsRevenueState, visibility in
                guard let self, transactionRecords.1 == visibility else { return }
                let subscriptions: [Star_Subscription] = subscriptionState.subscriptions
                    .filter { visibility.allowsActivity(from: $0.peer.id) }
                    .map { value in
                        let subState: Star_Subscription.State
                        if value.untilDate < self.context.timestamp, !value.flags.contains(.isCancelled) {
                            subState = .expired
                        } else if value.flags.contains(.isCancelled) {
                            subState = .cancelled(refulfil: value.flags.contains(.canRefulfill))
                        } else {
                            subState = .active(refulfil: value.flags.contains(.canRefulfill))
                        }
                        return Star_Subscription(id: value.id, peer: value.peer, amount: value.pricing.amount, date: value.untilDate - value.pricing.period, renewDate: value.untilDate, state: subState, native: value)
                    }


                self.subscriptionsByKey = Dictionary(subscriptions.map { (Star_ListScreenLoomLibrary.subscriptionKey($0), $0) }, uniquingKeysWith: { first, _ in first })
                let (transactionRevision, _, mappedTransactions) = transactionRecords
                if appliedTransactionRevision != transactionRevision {
                    appliedTransactionRevision = transactionRevision
                    self.transactionsByKey = Dictionary(mappedTransactions.map { (Star_ListScreenLoomLibrary.transactionKey($0), $0) }, uniquingKeysWith: { first, _ in first })
                }

                self.updateState { current in
                    var current = current
                    current.myBalance = state?.balance
                    current.revenueStats = starsRevenueState.stats
                    current.subscriptions = subscriptions
                    if let revenueStats = current.revenueStats {
                        current.overviewBalance = OverviewBalance(ton: revenueStats.balances.availableBalance.amount.value, usdRate: revenueStats.usdRate)
                        current.overviewAll = OverviewBalance(ton: revenueStats.balances.overallRevenue.amount.value, usdRate: revenueStats.usdRate)
                    }
                    current.transactions = mappedTransactions
                    current.starsState = state
                    return current
                }
            }))

            if isPersonalTon {
                transactions.reload()
                starsRevenue.setUpdated { [weak transactions = self.transactions] in
                    transactions?.reload()
                }
                screen.disposables.add(screen.preserving(context.engine.peers.checkStarsRevenueWithdrawalAvailability() |> deliverOnMainQueue).start(error: { [weak self] error in
                    self?.updateState { current in
                        var current = current
                        current.withdrawError = error
                        return current
                    }
                }))
            }
        }

        func makeDataValue(_ state: State) -> Value {
            Star_ListScreenLoomLibrary.buildDataValue(
                context: context,
                currency: currency,
                source: source,
                myBalance: state.myBalance,
                options: state.options,
                transactions: state.transactions,
                subscriptions: state.subscriptions,
                canWithdraw: state.canWithdraw,
                walletWithdrawalAvailable: state.walletWithdrawalAvailable,
                walletWithdrawalAmount: state.walletWithdrawalAmount,
                affiliateEnabled: context.appConfiguration.getBoolValue("starref_connect_allowed", orElse: false),
                hasRevenueStats: state.revenueStats != nil,
                overviewAvailable: state.overviewBalance,
                overviewTotal: state.overviewAll,
                isLoading: state.starsState?.isLoading == true,
                canLoadMoreSubscriptions: state.starsState?.canLoadMoreSubscriptions == true,
                canLoadMoreTransactions: state.starsState?.canLoadMoreTransactions == true,
                avatars: avatars,
                mediaImages: mediaImages,
                previewFiles: &previewFiles
            )
        }

        func close() {
            screen.close()
        }

        private func window(for call: LoomCall) -> Window {
            ((call.origin as? NSView)?.window as? Window) ?? context.window
        }

        func buy(optionId: String, call: LoomCall) {
            guard let option = optionsById[optionId] else { return }
            let targetWindow = window(for: call)
            screen.action({
                #if APP_STORE
                self.buyAppStore(option, window: targetWindow, call: call)
                #else
                self.buyNonStore(option, window: targetWindow, call: call)
                #endif
            })()
        }

        private func buyNonStore(_ option: Option, window: Window, call: LoomCall) {
            guard screen.isOpen else { return }
            let analyticsContext = screen.analytics
            let actionPresentation = analyticsContext.beginPresentation()
            defer { actionPresentation.end() }

            if invoiceTopupDisabled {
                showModalText(for: window, text: L.star.listSpendTopupUnavailable)
                return
            }

            guard let attempt = screen.purchase.begin() else { return }
            let invoiceSource: BotPaymentInvoiceSource
            switch source {
            case let .gift(peer):
                invoiceSource = .starsGift(peerId: peer.id, count: option.native.count, currency: option.native.currency, amount: option.native.amount)
            default:
                invoiceSource = .stars(option: option.native, peerId: commercialPeerId)
            }

            let request = MetaDisposable()
            paymentDisposable.set(request)
            let signal = showModalProgress(signal: context.engine.payments.fetchBotPaymentInvoice(source: invoiceSource), for: window)

            var receivedInvoice = false
            request.set(screen.preserving(signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak window] invoice in
                guard let self, let window else { return }
                receivedInvoice = true
                guard self.screen.purchase.isCurrent(attempt) else { return }
                let checkoutPresentation = analyticsContext.beginPresentation()
                if let controller = FeatureNavigationAppActions.makePaymentsCheckoutObserved(self.context, invoiceSource, invoice, analyticsContext: analyticsContext, completion: { [weak self, weak window] status in
                    let delivery = analyticsContext.beginPresentation()
                    defer { delivery.end() }
                    guard let self, self.screen.purchase.isCurrent(attempt) else { return }
                    switch status {
                    case .paid:
                        guard self.screen.purchase.finish(attempt, paid: true) else { return }
                        Analytics.shared.send(AnalyticsEvents.starsPurchaseSuccess(stars: AnalyticsEvents.StarsPurchaseSuccessStars(bucketing: Int(option.amount))))
                        if let window {
                            PlayConfetti(for: window, stars: true)
                            showModalText(for: window, text: L.star.listBuySuccess(Int(option.amount)).replacingOccurrences(of: "\(option.amount)", with: option.amount.formattedWithSeparator))
                        }
                        self.onPurchased?()
                        call.send("purchased", [])
                    case .cancelled, .failed:
                        break
                    }
                }) {
                    controller.analyticsContext = analyticsContext
                    (controller as? LoomModalController)?.screen.analyticsContext = analyticsContext
                    let onDeinit = controller.onDeinit
                    controller.onDeinit = { [weak self] in
                        let delivery = analyticsContext.beginPresentation()
                        defer { delivery.end(); checkoutPresentation.end() }
                        onDeinit?()
                        self?.screen.purchase.finish(attempt)
                    }
                    guard self.screen.purchase.isCurrent(attempt) else { return }
                    showModal(with: controller, for: window)
                } else {
                    checkoutPresentation.end()
                    self.screen.purchase.finish(attempt)
                }
            }, error: { [weak self, weak window] _ in
                guard let self, self.screen.purchase.finish(attempt) else { return }
                if let window {
                    showModalText(for: window, text: L.payments.invoiceNotExists)
                }
            }, completed: { [weak self] in
                if !receivedInvoice {
                    self?.screen.purchase.finish(attempt)
                }
            }))
        }

        private func buyAppStore(_ option: Option, window: Window, call: LoomCall) {
            guard screen.isOpen else { return }
            let analyticsContext = screen.analytics
            let actionPresentation = analyticsContext.beginPresentation()
            defer { actionPresentation.end() }

            guard let storeProduct = option.storeProduct else {
                buyNonStore(option, window: window, call: call)
                return
            }

            guard let attempt = screen.purchase.begin() else { return }
            let attemptDisposable = DisposableSet()
            paymentDisposable.set(attemptDisposable)
            let lockModal = LoomScreens.modal("premium.lock", context: context)
            lockModal?.analyticsContext = analyticsContext
            attemptDisposable.add(ActionDisposable { lockModal?.close() })

            var needToShow = true
            delay(0.2, closure: { [weak self, weak window] in
                let delivery = analyticsContext.beginPresentation()
                defer { delivery.end() }
                if needToShow, let self, self.screen.isOpen, let window, let lockModal {
                    showModal(with: lockModal, for: window)
                }
            })

            let purpose: AppStoreTransactionPurpose
            switch source {
            case let .gift(peer):
                purpose = .starsGift(peerId: peer.id, count: option.native.count, currency: storeProduct.priceCurrencyAndAmount.currency, amount: storeProduct.priceCurrencyAndAmount.amount)
            default:
                purpose = .stars(count: option.amount, currency: storeProduct.priceCurrencyAndAmount.currency, amount: storeProduct.priceCurrencyAndAmount.amount, peerId: commercialPeerId)
            }

            let inAppPurchaseManager = context.inAppPurchaseManager
            var checkedEligibility = false
            attemptDisposable.add(screen.preserving(context.engine.payments.canPurchasePremium(purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { [weak self, weak lockModal, weak window] available in
                guard let self else { return }
                checkedEligibility = true
                guard self.screen.purchase.isCurrent(attempt) else { return }
                if available {
                    let request = MetaDisposable()
                    attemptDisposable.add(request)
                    let signal = inAppPurchaseManager.buyProduct(storeProduct, purpose: purpose) |> take(1) |> deliverOnMainQueue
                    guard self.screen.purchase.isCurrent(attempt) else { return }
                    request.set(self.screen.preserving(signal).start(next: { [weak self, weak lockModal, weak window] _ in
                        guard let self, self.screen.purchase.finish(attempt, paid: true) else { return }
                        lockModal?.close()
                        needToShow = false
                        inAppPurchaseManager.finishAllTransactions()
                        self.onPurchased?()
                        call.send("purchased", [])
                        Analytics.shared.send(AnalyticsEvents.starsPurchaseSuccess(stars: AnalyticsEvents.StarsPurchaseSuccessStars(bucketing: Int(option.amount))))

                        delay(0.2, closure: {
                            let delivery = analyticsContext.beginPresentation()
                            defer { delivery.end() }
                            if let window {
                                PlayConfetti(for: window, stars: true)
                                showModalText(for: window, text: L.star.listBuySuccess(Int(option.amount)).replacingOccurrences(of: "\(option.amount)", with: option.amount.formattedWithSeparator))
                            }
                        })
                    }, error: { [weak self, weak lockModal, weak window] error in
                        guard let self, self.screen.purchase.finish(attempt) else { return }
                        needToShow = false
                        let errorText: String
                        switch error {
                        case .generic:
                            errorText = L.premium.purchaseErrorUnknown
                        case .network:
                            errorText = L.premium.purchaseErrorNetwork
                        case .notAllowed:
                            errorText = L.premium.purchaseErrorNotAllowed
                        case .cantMakePayments:
                            errorText = L.premium.purchaseErrorCantMakePayments
                        case .assignFailed:
                            errorText = L.premium.purchaseErrorUnknown
                        case .cancelled:
                            errorText = L.premium.boardingAppStoreCancelled
                        }
                        lockModal?.close()
                        inAppPurchaseManager.finishAllTransactions()
                        if let window {
                            showModalText(for: window, text: errorText)
                        }
                    }, completed: { [weak self, weak lockModal] in
                        if self?.screen.purchase.finish(attempt) == true {
                            needToShow = false
                            lockModal?.close()
                        }
                    }))
                } else {
                    self.screen.purchase.finish(attempt)
                    lockModal?.close()
                    needToShow = false
                }
            }, completed: { [weak self] in
                if !checkedEligibility {
                    self?.screen.purchase.finish(attempt)
                    needToShow = false
                    lockModal?.close()
                }
            }))
        }

        func buyMore(call: LoomCall) {
            let targetWindow = window(for: call)
            screen.action({
                switch self.currency {
                case .stars:
                    if let controller = Star_ListScreen(context: self.context, source: .buy(suffix: nil, amount: nil), analyticsContext: self.screen.analytics) {
                        showModal(with: controller, for: targetWindow)
                    }
                case .ton:
                    LinkHooks.shared.openExternalLink(L.fragment.tonAddFundsLink, false)
                }
            })()
        }

        func giftStars() {
            screen.action({
                multigift(context: self.context, type: .stars)
            })()
        }

        func openAffiliate() {
            screen.action({
                AppActions.perform(.starsOpenAffiliatePeer, self.context, (self.context.peerId, false))
            })()
        }

        func openStatsOrWithdraw(call: LoomCall) {
            let targetWindow = window(for: call)
            screen.action({
                switch self.currency {
                case .stars:
                    AppActions.perform(.starsOpenStarMonetization, self.context, (self.context.peerId, self.starsRevenue))
                case .ton:
                    self.tonWithdrawal(window: targetWindow)
                }
            })()
        }

        private func refreshTonRevenue() {
            starsRevenue.reload()
            transactions.reload()
        }

        private func withdrawThroughFragment(modal: LoomModalController?, window: Window) {
            guard screen.isOpen else { return }

            switch stateValue.with({ $0.withdrawError }) {
            case .authSessionTooFresh, .twoStepAuthTooFresh, .twoStepAuthMissing:
                alert(for: window, info: L.monetization.withdrawErrorText)
            case .requestPassword, nil:
                let context = self.context
                let checker: (String) -> Signal<Never, InputPasswordValueError> = { value in
                    return context.engine.peers.requestStarsRevenueWithdrawalUrl(peerId: context.peerId, ton: true, amount: nil, password: value)
                    |> deliverOnMainQueue
                    |> afterNext { url in
                        LinkHooks.shared.openExternalLink(url, false)
                    }
                    |> ignoreValues
                    |> mapError { error -> InputPasswordValueError in
                        switch error {
                        case .invalidPassword:
                            return .wrong
                        case .limitExceeded:
                            return .custom(L.login.floodWait)
                        case .amountTooSmall:
                            return .custom(L.star.listScreenWithdrawMinimumGrams)
                        case .generic:
                            return .generic
                        default:
                            return .custom(L.monetization.withdrawErrorText)
                        }
                    }
                }
                let title = L.monetization.withdrawEnterPasswordTitle
                let description = L.monetization.withdrawEnterPasswordText
                if let modal {
                    pushInputPasswordController(in: modal, context: context, title: title, desc: description, checker: checker)
                } else if let password = InputPasswordController(context: context, title: title, desc: description, checker: checker) {
                    showModal(with: password, for: window)
                }
            default:
                alert(for: window, info: L.unscoped.unknownError)
            }
        }

        private func withdrawToWallet(modal: LoomModalController, window: Window) {
            guard screen.isOpen, !walletWithdrawalInProgress,
                  let amount = stateValue.with({ $0.canWithdraw && $0.walletWithdrawalAvailable ? $0.overviewBalance.ton : nil }), amount > 0 else { return }

            pushInputPasswordController(
                in: modal,
                context: context,
                title: L.star.listScreenWithdrawToGramWallet,
                desc: L.star.listScreenWithdrawalPasswordDescription(fragmentGiftDisplayPrice(amount)),
                checker: { [weak self, weak window] password in
                    return Signal { subscriber in
                        guard let self, let window, self.screen.isOpen, !self.walletWithdrawalInProgress,
                              self.stateValue.with({ $0.canWithdraw && $0.walletWithdrawalAvailable && $0.overviewBalance.ton >= amount }) else {
                            subscriber.putError(.generic)
                            return EmptyDisposable
                        }

                        self.walletWithdrawalInProgress = true
                        self.updateState { state in
                            var state = state
                            state.walletWithdrawalAmount = amount
                            return state
                        }
                        let request = self.context.engine.payments.withdrawTonRevenueToWallet(password: password, amount: amount)
                        |> timeout(60.0, queue: .mainQueue(), alternate: .fail(.outcomeUnknown))
                        |> deliverOnMainQueue

                        let resetPending = { [weak self] in
                            self?.updateState { state in
                                var state = state
                                state.walletWithdrawalAmount = nil
                                return state
                            }
                        }
                        let _ = request.startStandalone(next: { [weak self, weak window] _ in
                            guard let self, self.screen.isOpen else { return }
                            self.refreshTonRevenue()
                            if let window {
                                showModalText(
                                    for: window,
                                    text: L.star.listScreenWithdrawalConfirmationInfo,
                                    title: L.star.listScreenWithdrawalSubmitted,
                                    forceDark: true
                                )
                            }
                        }, error: { [weak self, weak window] error in
                            self?.walletWithdrawalInProgress = false
                            resetPending()
                            guard let self, self.screen.isOpen else {
                                subscriber.putCompletion()
                                return
                            }
                            switch error {
                            case .outcomeUnknown:
                                self.refreshTonRevenue()
                                if let window {
                                    showModalText(for: window, text: L.star.listScreenCheckTransactionHistory, title: L.star.listScreenWithdrawalStatusUnknown, forceDark: true)
                                }
                                subscriber.putCompletion()
                            case .unavailable:
                                self.updateState { state in
                                    var state = state
                                    state.walletWithdrawalAvailable = false
                                    return state
                                }
                                if let window {
                                    showModalText(for: window, text: L.star.listScreenFragmentWithdrawalAvailable, title: L.star.listScreenDirectWithdrawalUnavailable, forceDark: true)
                                }
                                subscriber.putCompletion()
                            default:
                                subscriber.putError(tonWalletWithdrawalPasswordError(error))
                            }
                        }, completed: { [weak self] in
                            self?.walletWithdrawalInProgress = false
                            resetPending()
                            subscriber.putCompletion()
                        })
                        return EmptyDisposable
                    }
                }
            )
        }

        private func tonWithdrawal(window: Window) {
            let state = stateValue.with { $0 }
            guard isPersonalTon, state.canWithdraw, !walletWithdrawalInProgress else { return }
            guard state.walletWithdrawalAvailable else {
                withdrawThroughFragment(modal: nil, window: window)
                return
            }

            guard let environment = (context as? LoomUIContextProviding)?.loomUI,
                  let destinationLibraries = libraries,
                  let destinationScreen = LoomScreens.make(
                    .bundled(id: "stars.ton_withdrawal_destination", bundle: .module),
                    environment: environment,
                    account: context,
                    state: ["amountText": .string(fragmentGiftDisplayPrice(state.overviewBalance.ton))],
                    libraries: destinationLibraries,
                    meta: ["presentation": .string("push")]
                  ) as? LoomScreenController else { return }

            weak var modalRef: LoomModalController?
            let interactions = ModalInteractions(acceptTitle: L.fragment.starWithdraw, accept: {
                modalRef?.handlePrimary()
            }, singleButton: true)
            let modal = LoomModalController(destinationScreen, modalInteractions: interactions, size: NSMakeSize(360, 0), keepsHeaderEdgeVisible: true)
            modalRef = modal
            withdrawalDestinationModal = modal
            modal.analyticsContext = screen.analytics
            destinationScreen.analyticsContext = screen.analytics
            modal.leftModalHeader = ModalHeaderData(image: theme.icons.modalClose, handler: { [weak modal] in
                modal?.close()
            })
            showModal(with: modal, for: window)
        }

        func withdrawTo(destination: String, call: LoomCall) {
            let targetWindow = window(for: call)
            guard let modal = withdrawalDestinationModal else { return }
            switch destination {
            case "wallet":
                withdrawToWallet(modal: modal, window: targetWindow)
            case "fragment":
                withdrawThroughFragment(modal: modal, window: targetWindow)
            default:
                break
            }
        }

        func openTransaction(key: String, rowId: String, call: LoomCall) {
            guard let transaction = transactionsByKey[key] else { return }
            let targetWindow = window(for: call)
            let originView = call.origin as? LoomView
            screen.action({
                let transactionUpdates: Signal<StarsContext.State.Transaction, NoError>?
                if self.isPersonalTon, transaction.native.flags.contains(.isPending) {
                    transactionUpdates = self.transactions.state
                    |> mapToSignal { state -> Signal<StarsContext.State.Transaction, NoError> in
                        guard let updated = state.transactions.first(where: {
                            $0.id == transaction.id && $0.flags.contains(.isRefund) == transaction.native.flags.contains(.isRefund)
                        }) else {
                            return .complete()
                        }
                        return .single(updated)
                    }
                } else {
                    transactionUpdates = nil
                }
                self.screen.showChild({
                    Star_TransactionScreen(context: self.context, fromPeerId: self.context.peerId, peer: transaction.peer, transaction: transaction.native, currency: transaction.currency, transactionUpdates: transactionUpdates)
                }, show: { child in
                    showModal(with: child, for: targetWindow, morphSource: { [weak originView] in
                        originView?.interactionView(id: rowId)
                    })
                })
            })()
        }

        func openSubscription(key: String, rowId: String, call: LoomCall) {
            guard let subscription = subscriptionsByKey[key] else { return }
            let targetWindow = window(for: call)
            let originView = call.origin as? LoomView
            screen.action({
                self.screen.showChild({
                    Star_SubscriptionScreen(context: self.context, subscription: subscription)
                }, show: { child in
                    showModal(with: child, for: targetWindow, morphSource: { [weak originView] in
                        originView?.interactionView(id: rowId)
                    })
                })
            })()
        }

        func loadMoreTransactions() {
            screen.action({
                self.transactions.loadMore()
            })()
        }

        func loadMoreSubscriptions() {
            screen.action({
                self.starsSubscriptionsContext.loadMore()
            })()
        }

        func openRecommendedApps(call: LoomCall) {
            let targetWindow = window(for: call)
            screen.action({
                self.screen.showChild({
                    LoomScreens.modal("stars.app_examples", context: self.context)
                }, show: { child in
                    showModal(with: child, for: targetWindow)
                })
            })()
        }
    }
}
