import Cocoa
import TGUIKit
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import Localization
import SceneEffects
import ShortPeerRow
import SelectPeersUI
import LoomCore
import LoomTelegram
import LoomUI

enum GiveawayLoomLibrary {
    static func make(context: any AccountContextProtocol, peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool) -> (libraries: LoomLibraries, images: LoomPeerAvatars) {
        let icons = LoomImagePipeline()
        let avatars = LoomPeerAvatars(account: context.account, fallback: icons)
        let session = Session(context: context, peerId: peerId, prepaid: prepaid, isGroup: isGroup, avatars: avatars)
        let libraries = LoomLibraries([LoomTelegramLibraries.giveaway])

        icons.register("giveaway:") { name, _, _, update in
            let image: CGImage?
            switch name {
            case "giveaway:premium": image = BoostHooks.shared.iconGiveawayPremium().precomposed()
            case "giveaway:stars": image = BoostHooks.shared.iconGiveawayStars().precomposed()
            case "giveaway:prepaid": image = prepaid.flatMap { prepaidIcon($0) }
            case "giveaway:badge": image = prepaid.map { badge($0) }
            default: image = nil
            }
            update(image, true)
            return nil
        }
        libraries.implementSource("giveaway.setup") { _, _, update in
            let disposable = (context.account.postbox.transaction { $0.getPeer(peerId) } |> deliverOnMainQueue).start(next: { peer in
                if let peer { session.remember(peer) }
                update(session.setup(peer: peer))
            })
            return {
                disposable.dispose()
                session.cancel()
            }
        }
        libraries.implementSource("giveaway.premiumOptions") { _, _, update in
            let disposable = session.premiumOptions(update)
            return { disposable.dispose() }
        }
        libraries.implementSource("giveaway.starOptions") { _, _, update in
            let disposable = session.starOptions(update)
            return { disposable.dispose() }
        }
        libraries.implement("giveaway.fullDate") { args in
            guard let seconds = args.first?.asInt, let timestamp = Int32(exactly: seconds) else { return .string("") }
            return .string(stringForFullDate(timestamp: timestamp))
        }
        libraries.implement("giveaway.prizeSubscriptions") { args in
            guard args.count == 2, let count = args[0].asInt else { return .string("") }
            let text = args[1].isTruthy
                ? L.boostGift.additionalPrizesInfoWithSubscriptions(count)
                : L.boostGift.additionalPrizesInfoSubscriptions(count)
            return .string(text.replacingOccurrences(of: "\(count) ", with: ""))
        }
        libraries.implementAction("giveaway.pickRecipients") { args, call in
            guard args.count == 2 else { return }
            session.pickRecipients(args[1], window: window(call, context)) { call.send(args[0].text, [$0]) }
        }
        libraries.implementAction("giveaway.pickChannel") { args, call in
            guard args.count == 2 else { return }
            session.pickChannel(args[1], window: window(call, context)) { call.send(args[0].text, [$0]) }
        }
        libraries.implementAction("giveaway.pickCountries") { args, call in
            guard args.count == 2 else { return }
            session.pickCountries(args[1], window: window(call, context)) { call.send(args[0].text, [$0]) }
        }
        libraries.implementAction("giveaway.purchase") { args, call in
            guard args.count == 2 else { return }
            session.purchase(args[1], window: window(call, context)) { call.send(args[0].text, [.string($0)]) }
        }
        libraries.implementAction("giveaway.celebrate") { _, call in
            PlayConfetti(for: window(call, context))
        }
        return (libraries, avatars)
    }

    static let media: LoomNativeControlFactory = { element, _ in
        guard element.kind == .media, element.style.image == "giveaway:scene" else { return nil }
        return SceneControl()
    }

    private final class SceneView: View {
        let scene = PremiumStarSceneView(frame: NSMakeRect(0, 0, 340, 180))

        required init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            addSubview(scene)
            scene.updateLayout(size: scene.frame.size, transition: .immediate)
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }

        override func layout() {
            super.layout()
            layer?.zPosition = -1
            scene.center()
        }
    }

    private final class SceneControl: LoomNativeControl {
        private let container = SceneView(frame: NSMakeRect(0, 0, 340, 180))
        var view: NSView { container }

        func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
    }

    private static func window(_ call: LoomCall, _ context: any AccountContextProtocol) -> Window {
        (call.origin as? NSView)?.window as? Window ?? context.window
    }

    private static func prepaidIcon(_ prepaid: PrepaidGiveaway) -> CGImage? {
        switch prepaid.prize {
        case let .premium(months):
            let image = generateGiveawayTypeImage(BoostHooks.shared.iconGiveawayRandom(), colorIndex: Int(months % 7))
            return generateImage(image.systemSize, rotatedContext: { size, context in
                context.draw(image, in: size.bounds)
            })
        case .stars:
            return BoostHooks.shared.iconGiveawayStars().precomposed()
        }
    }

    private static func badge(_ prepaid: PrepaidGiveaway) -> CGImage {
        let count: Int32
        switch prepaid.prize {
        case .premium: count = prepaid.quantity
        case let .stars(_, boosts): count = boosts
        }
        return BoostHooks.shared.generalPrepaidGiveawayIcon(theme.colors.accent, .initialize(string: "\(count)", color: theme.colors.accent, font: .avatar(.text)))
    }

    static func peerRecord(_ peer: Peer) -> Value {
        .record([
            "id": .string("\(peer.id.toInt64())"),
            "title": .string(peer.displayTitle),
            "avatar": .string(LoomPeerAvatars.name(peer.id)),
            "private": .bool(peer.addressName == nil),
            "group": .bool(peer.isGroup || peer.isSupergroup),
        ])
    }

    private static func peerIds(_ value: Value) -> [PeerId] {
        (value.asList ?? []).compactMap { Int64($0.text).map(PeerId.init) }
    }

    struct StarsProduct {
        let option: StarsGiveawayOption
        let store: InAppPurchaseProduct?

        var id: String { String(option.count) }

        var value: Value {
            let price = store?.priceCurrencyAndAmount ?? (currency: option.currency, amount: option.amount)
            return .record([
                "id": .string(id),
                "stars": .int(Int(option.count)),
                "amount": .int(Int(price.amount)),
                "currency": .string(price.currency),
                "boosts": .int(Int(option.yearlyBoosts)),
                "default": .bool(option.isDefault),
                "extended": .bool(option.isExtended),
                "winners": .list(option.winners.map { winner in
                    .record(["users": .int(Int(winner.users)), "perUser": .int(Int(winner.starsPerUser)), "default": .bool(winner.isDefault)])
                }),
            ])
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        let peerId: PeerId
        let prepaid: PrepaidGiveaway?
        let isGroup: Bool
        let avatars: LoomPeerAvatars
        private var premium: [PremiumGiftProduct] = []
        private var stars: [StarsProduct] = []
        private var attempt: Purchase?
        private let picker = MetaDisposable()

        init(context: any AccountContextProtocol, peerId: PeerId, prepaid: PrepaidGiveaway?, isGroup: Bool, avatars: LoomPeerAvatars) {
            self.context = context
            self.peerId = peerId
            self.prepaid = prepaid
            self.isGroup = isGroup
            self.avatars = avatars
        }

        deinit {
            picker.dispose()
            attempt?.dispose()
        }

        func cancel() {
            picker.set(nil)
            let purchase = attempt
            attempt = nil
            purchase?.dispose()
        }

        func remember(_ peer: Peer) {
            avatars.update([peer])
        }

        func setup(peer: Peer?) -> Value {
            let now = Int(Date().timeIntervalSince1970)
            let week = 7 * 24 * 60 * 60
            let duration = context.appConfiguration.getGeneralValue("giveaway_period_max", orElse: Int32(week))
            var prepaidValue: Value = .null
            if let prepaid {
                let kind: String
                let months: Int32
                let stars: Int64
                let boosts: Int32
                switch prepaid.prize {
                case let .premium(value): (kind, months, stars, boosts) = ("premium", value, 0, 0)
                case let .stars(count, value): (kind, months, stars, boosts) = ("stars", 0, count, value)
                }
                let size = badge(prepaid).systemSize
                prepaidValue = .record([
                    "kind": .string(kind), "months": .int(Int(months)), "stars": .int(Int(stars)),
                    "quantity": .int(Int(prepaid.quantity)), "boosts": .int(Int(boosts)),
                    "icon": .string("giveaway:prepaid"), "badge": .string("giveaway:badge"),
                    "badgeWidth": .double(size.width), "badgeHeight": .double(size.height),
                ])
            }
            #if APP_STORE
            let appStore = true
            #else
            let appStore = false
            #endif
            let peerLimit: Int32 = context.appConfiguration.getGeneralValue("giveaway_add_peers_max", orElse: 10)
            let boosts: Int32 = context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: 4)
            let defaultDate = now + min(Int(duration), 3 * 24 * 60 * 60)
            return .record([
                "ready": .bool(true), "peer": peer.map(peerRecord) ?? .null, "group": .bool(isGroup),
                "peerLimit": .int(Int(peerLimit)), "boostsPerGift": .int(Int(boosts)),
                "date": .int(defaultDate), "maximumDate": .int(now + Int(duration)),
                "prepaid": prepaidValue, "appStore": .bool(appStore),
            ])
        }

        private var storeProducts: Signal<[InAppPurchaseProduct], NoError> {
            #if APP_STORE || DEBUG
            return context.inAppPurchaseManager.availableProducts
            #else
            return .single([])
            #endif
        }

        func premiumOptions(_ update: @escaping (Value) -> Void) -> Disposable {
            (combineLatest(context.engine.payments.premiumGiftCodeOptions(peerId: peerId), storeProducts) |> deliverOnMainQueue).start(next: { [weak self] options, store in
                guard let self else { return }
                premium = options.filter { $0.months > 0 && $0.users > 0 }.map { option in
                    PremiumGiftProduct(giftOption: option, storeProduct: store.first { $0.id == option.storeProductId })
                }
                let monthly = store.first { $0.id == "org.telegram.telegramPremium.monthly" }?.priceCurrencyAndAmount.amount
                    ?? options.first { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" && $0.months > 0 }.map { $0.amount / Int64($0.months) }
                    ?? 1
                let quantities = Array(Set(premium.map(\.giftOption.users) + [1, 3, 5, 7, 10, 25, 50] + Array(1...10)))
                update(.record([
                    "monthly": .int(Int(monthly)),
                    "options": .list(premium.map { product in
                        let price = product.priceCurrencyAndAmount
                        let totals = product.storeProduct.map { storeProduct in
                            Dictionary(uniqueKeysWithValues: quantities.map { (String($0), Value.string(storeProduct.multipliedPrice(count: Int($0)))) })
                        } ?? [:]
                        return .record([
                            "months": .int(Int(product.months)), "users": .int(Int(product.giftOption.users)),
                            "currency": .string(price.currency), "amount": .int(Int(price.amount)), "storeTotals": .record(totals),
                        ])
                    }),
                ]))
            })
        }

        func starOptions(_ update: @escaping (Value) -> Void) -> Disposable {
            (combineLatest(context.engine.payments.starsGiveawayOptions(), storeProducts) |> deliverOnMainQueue).start(next: { [weak self] options, store in
                let products = options.map { option in
                    StarsProduct(option: option, store: store.first { $0.id == option.storeProductId })
                }
                self?.stars = products
                update(.list(products.map(\.value)))
            })
        }

        func pickRecipients(_ values: Value, window: Window, reply: @escaping (Value) -> Void) {
            let selected = Set(peerIds(values))
            let behavior = SelectChannelMembersBehavior(peerId: peerId, peerChannelMemberContextsManager: context.peerChannelMemberCategoriesContextsManager, limit: 10, settings: [.remote, .excludeBots])
            if !selected.isEmpty {
                behavior.additionTopItem = .init(title: L.giveaway.starChooseRandomly, color: theme.colors.accent, icon: BoostHooks.shared.iconGiveawayRandomResult().precomposed(theme.colors.accent), callback: {
                    reply(.list([]))
                    closeSelectModalPeers(in: window)
                })
            }
            let postbox = context.account.postbox
            let selection = selectModalPeers(window: window, context: context, title: L.giveaway.typeSpecificModalSelectUsers, behavior: behavior, selectedPeerIds: selected)
            |> mapToSignal { ids in postbox.transaction { transaction in ids.compactMap { transaction.getPeer($0) } } }
            |> deliverOnMainQueue
            picker.set(selection.start(next: { reply(.list($0.map(peerRecord))) }))
        }

        func pickChannel(_ values: Value, window: Window, reply: @escaping (Value) -> Void) {
            let settings: SelectPeerSettings = isGroup ? [.channels, .groups] : [.channels]
            let behavior = SelectChatsBehavior(settings: settings, excludePeerIds: peerIds(values), limit: 1)
            let postbox = context.account.postbox
            let selection = selectModalPeers(window: window, context: context, title: L.giveaway.channelsAddSelectChannel, behavior: behavior)
            |> mapToSignal { ids in postbox.transaction { transaction in ids.first.flatMap(transaction.getPeer) } }
            |> deliverOnMainQueue
            picker.set(selection.start(next: { [weak self] peer in
                guard let self, let peer else { return }
                remember(peer)
                reply(peerRecord(peer))
            }))
        }

        func pickCountries(_ values: Value, window: Window, reply: @escaping (Value) -> Void) {
            let countries = loadCountryCodes()
            let selected: [Value] = (values.asList ?? [])
                .compactMap { value in countries.first { $0.id == value.text } }
                .map { .record(["id": .string($0.id)]) }
            if let controller = LoomScreens.controller("app.country_picker", context: context, state: [
                "selected": .list(selected),
                "limit": .int(10),
            ], onResult: { result in
                let ids: [Value] = (result.asList ?? []).compactMap { item in
                    guard case let .record(fields) = item, let id = fields["id"]?.asString else { return nil }
                    return .string(id)
                }
                reply(.list(ids))
            }) as? ModalViewController {
                showModal(with: controller, for: window)
            }
        }

        func purchase(_ value: Value, window: Window, reply: @escaping (String) -> Void) {
            guard attempt == nil else { return }
            guard let draft = Draft(value, sponsor: peerId) else {
                reply("failed")
                return
            }
            let purchase = Purchase()
            attempt = purchase
            let finish: (String) -> Void = { [weak self, weak purchase] result in
                guard let self, let purchase, attempt === purchase else { return }
                attempt = nil
                purchase.dispose()
                reply(result)
            }

            if let prepaid {
                let purpose: LaunchGiveawayPurpose
                switch prepaid.prize {
                case .premium: purpose = .premium
                case let .stars(stars, _): purpose = .stars(stars: stars, users: prepaid.quantity)
                }
                let signal = context.engine.payments.launchPrepaidGiveaway(peerId: peerId, id: prepaid.id, purpose: purpose, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: purchase.randomId, untilDate: draft.date)
                let request = signal |> afterDisposed { DispatchQueue.main.async { finish("cancelled") } }
                purchase.request.set(showModalProgress(signal: request, for: window).start(error: { _ in finish("failed") }, completed: { finish("paid") }))
                return
            }

            let productUsers = draft.mode == "specific" ? 1 : draft.quantity
            let invoice: BotPaymentInvoiceSource
            let store: (InAppPurchaseProduct, Int32, AppStoreTransactionPurpose)?
            if draft.mode == "stars",
               let product = stars.first(where: { $0.id == draft.starId }),
               product.option.winners.contains(where: { $0.users == draft.quantity }) {
                let option = product.option
                invoice = .starsGiveaway(stars: option.count, boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: purchase.randomId, untilDate: draft.date, currency: option.currency, amount: option.amount, users: draft.quantity)
                store = product.store.map { item in
                    let price = item.priceCurrencyAndAmount
                    return (item, 1, .starsGiveaway(stars: option.count, boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: purchase.randomId, untilDate: draft.date, currency: price.currency, amount: price.amount, users: draft.quantity))
                }
            } else if draft.mode == "random" || draft.mode == "specific",
                      let product = premium.first(where: { $0.months == draft.months && $0.giftOption.users == productUsers }) {
                let option = product.giftOption
                if draft.mode == "specific" {
                    guard draft.recipients.count == Int(draft.quantity) else {
                        finish("failed")
                        return
                    }
                    let gift = PremiumGiftCodeOption(users: draft.quantity, months: option.months, storeProductId: nil, storeQuantity: 0, currency: option.currency, amount: option.amount)
                    invoice = .giftCode(users: draft.recipients, currency: gift.currency, amount: gift.amount, option: gift, text: nil, entities: nil)
                    store = product.storeProduct.map { ($0, draft.quantity, .giftCode(peerIds: draft.recipients, boostPeer: peerId, currency: $0.priceCurrencyAndAmount.currency, amount: $0.priceCurrencyAndAmount.amount, text: nil, entities: nil)) }
                } else {
                    invoice = .premiumGiveaway(boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: purchase.randomId, untilDate: draft.date, currency: option.currency, amount: option.amount, option: option)
                    store = product.storeProduct.map { ($0, option.storeQuantity, .giveaway(boostPeer: peerId, additionalPeerIds: draft.channels, countries: draft.countries, onlyNewSubscribers: draft.newSubscribers, showWinners: draft.showWinners, prizeDescription: draft.prize, randomId: purchase.randomId, untilDate: draft.date, currency: $0.priceCurrencyAndAmount.currency, amount: $0.priceCurrencyAndAmount.amount)) }
                }
            } else {
                finish("failed")
                return
            }
            #if APP_STORE
            if let (product, quantity, purpose) = store {
                buyInApp(product, quantity: quantity, purpose: purpose, window: window, purchase: purchase, finish: finish)
                return
            }
            #endif
            fetchInvoice(invoice, window: window, purchase: purchase, finish: finish)
        }

        private func fetchInvoice(_ invoice: BotPaymentInvoiceSource, window: Window, purchase: Purchase, finish: @escaping (String) -> Void) {
            let signal = context.engine.payments.fetchBotPaymentInvoice(source: invoice)
            |> afterDisposed { [weak purchase] in
                DispatchQueue.main.async {
                    if purchase?.receivedInvoice == false { finish("cancelled") }
                }
            }
            let context = self.context
            purchase.request.set(showModalProgress(signal: signal, for: window).start(next: { [weak purchase] result in
                guard let purchase else { return }
                purchase.receivedInvoice = true
                guard let checkout = AppActions.perform(.featureMakePaymentsCheckoutController, context, (invoice, result, nil, { status in
                    finish(status == .paid ? "paid" : "cancelled")
                })) ?? nil else {
                    finish("cancelled")
                    return
                }
                showModal(with: checkout, for: window)
            }, error: { _ in finish("invoiceMissing") }))
        }

        #if APP_STORE
        private func buyInApp(_ product: InAppPurchaseProduct, quantity: Int32, purpose: AppStoreTransactionPurpose, window: Window, purchase: Purchase, finish: @escaping (String) -> Void) {
            let manager = context.inAppPurchaseManager
            let context = self.context
            purchase.lockDelay.set(delaySignal(0.2).start(completed: { [weak purchase, weak window] in
                guard let purchase, let window, let lock = LoomScreens.modal("premium.lock", context: context) else { return }
                purchase.lock = lock
                showModal(with: lock, for: window)
            }))
            var receivedEligibility = false
            purchase.request.set((context.engine.payments.canPurchasePremium(purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { [weak purchase] allowed in
                receivedEligibility = true
                guard let purchase, allowed else {
                    finish("cancelled")
                    return
                }
                purchase.store.set((manager.buyProduct(product, quantity: quantity, purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { _ in
                    manager.finishAllTransactions()
                    _ = updatePremiumPromoConfigurationOnce(account: context.account).start()
                    finish("paid")
                }, error: { error in
                    manager.finishAllTransactions()
                    switch error {
                    case .generic, .assignFailed: finish("unknown")
                    case .network: finish("network")
                    case .notAllowed: finish("notAllowed")
                    case .cantMakePayments: finish("cantMakePayments")
                    case .cancelled: finish("storeCancelled")
                    }
                }, completed: { finish("cancelled") }))
            }, completed: {
                if !receivedEligibility { finish("cancelled") }
            }))
        }
        #endif
    }

    private struct Draft {
        let mode: String
        let quantity: Int32
        let months: Int32
        let starId: String
        let recipients: [PeerId]
        let channels: [PeerId]
        let countries: [String]
        let newSubscribers: Bool
        let showWinners: Bool
        let prize: String?
        let date: Int32

        init?(_ value: Value, sponsor: PeerId) {
            guard case let .record(values) = value, let count = values["quantity"]?.asInt,
                  let quantity = Int32(exactly: count), quantity > 0,
                  let timestamp = values["date"]?.asInt, let date = Int32(exactly: timestamp) else { return nil }
            self.quantity = quantity
            self.date = date
            mode = values["mode"]?.text ?? ""
            months = Int32(clamping: values["months"]?.asInt ?? 0)
            starId = values["starId"]?.text ?? ""
            recipients = peerIds(values["recipients"] ?? .null)
            channels = peerIds(values["channels"] ?? .null).filter { $0 != sponsor }
            countries = (values["countries"]?.asList ?? []).map(\.text)
            newSubscribers = values["newSubscribers"]?.isTruthy == true
            showWinners = values["showWinners"]?.isTruthy == true
            prize = values["prize"]?.asString
        }
    }

    private final class Purchase {
        let randomId = Int64.random(in: .min ..< .max)
        let request = MetaDisposable()
        var receivedInvoice = false
        #if APP_STORE
        let lockDelay = MetaDisposable()
        let store = MetaDisposable()
        var lock: ModalViewController?
        #endif

        func dispose() {
            request.dispose()
            #if APP_STORE
            lockDelay.dispose()
            store.dispose()
            lock?.close()
            lock = nil
            #endif
        }
    }
}
