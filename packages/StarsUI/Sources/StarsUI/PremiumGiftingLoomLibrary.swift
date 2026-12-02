import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import InputDataUI
import Localization
import PremiumUI
import SceneEffects
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

enum PremiumGiftingLoomLibrary {
    static func make(context: any AccountContextProtocol, peerIds: [PeerId]) -> (libraries: LoomLibraries, images: LoomImageSource, media: LoomNativeControlFactory) {
        let session = Session(context: context)
        let avatars = LoomPeerAvatars(account: context.account, fallback: Self.images(catalog: { session.catalog }), placeholderFont: { _ in .avatar(15) })
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumGifting])
        libraries.implementSource("premiumGifting.catalog") { _, _, update in
            let disposable = session.catalog(peerIds: peerIds).start(next: { catalog in
                session.catalog = catalog
                avatars.update(catalog.recipients)
                update(catalog.value(limits: context.premiumLimits))
            })
            return {
                disposable.dispose()
                session.cancel()
            }
        }
        libraries.implementAction("premiumGifting.purchase") { args, call in
            guard args.count == 2, let months = args[1].asInt else { return }
            session.purchase(months: months, window: (call.origin as? NSView)?.window as? Window ?? context.window) { status in
                call.send(args[0].text, [.string(status)])
            }
        }
        libraries.implementAction("premiumGifting.openPerk") { args, call in
            guard let id = args.first?.asString, let perk = PremiumValue(rawValue: id), let catalog = session.catalog, catalog.perks.contains(perk) else { return }
            session.perkRequested(perk) { call.send("perkClosed", []) }
        }
        libraries.implementAction("premiumGifting.celebrate") { _, call in
            PlayConfetti(for: (call.origin as? NSView)?.window as? Window ?? context.window)
        }
        return (libraries, avatars, { element, _ in
            guard element.kind == .media else { return nil }
            if element.style.image == "premiumGifting:scene" {
                return StarsSceneView.premiumGift(size: element.frame.size)
            }
            if element.style.image.hasPrefix(perkSheetPrefix) {
                return session.perkSheet(for: String(element.style.image.dropFirst(perkSheetPrefix.count)), size: element.frame.size)
            }
            return nil
        })
    }

    private static let perkSheetPrefix = "premiumGifting:perk:"

    private static func images(catalog: @escaping () -> Catalog?) -> LoomImageSource {
        let images = LoomImagePipeline()
        images.register("premium-perk:") { name, _, _, update in
            let perks = catalog()?.perks ?? []
            if let index = perks.indices.first(where: { name == perkImageName(perks[$0], at: $0) }) {
                let perk = perks[index]
                update(perk.icon(index, business: perk.isBusiness, presentation: theme), true)
            } else {
                update(nil, true)
            }
            return nil
        }
        images.register("emoji:premium-boost") { _, size, scale, update in
            guard size.width > 0, size.height > 0, let icon = NSImage(named: "Icon_Boost_Lighting_Small")?.precomposed(theme.colors.accent) else {
                update(nil, true)
                return nil
            }
            let iconSize = NSMakeSize(CGFloat(icon.width) / System.backingScale, CGFloat(icon.height) / System.backingScale)
            let image = generateImage(size, contextGenerator: { size, ctx in
                ctx.clear(NSRect(origin: .zero, size: size))
                ctx.draw(icon, in: NSMakeRect(floorToScreenPixels(scale, (size.width - iconSize.width) / 2), floorToScreenPixels(scale, (size.height - iconSize.height) / 2), iconSize.width, iconSize.height))
            }, scale: scale)
            update(image, true)
            return nil
        }
        return images
    }

    private static func perkImageName(_ perk: PremiumValue, at index: Int) -> String {
        "premium-perk:\(index):\(perk.rawValue)"
    }

    static func buttonTheme() -> ModalViewController.Theme {
        .init(text: theme.colors.text, grayText: theme.colors.grayText, background: .clear, border: .clear, accent: theme.colors.accent, grayForeground: .clear, activeBackground: .clear, activeBorder: theme.colors.border, listBackground: .clear)
    }

    struct Catalog {
        let recipients: [Peer]
        let products: [PremiumGiftProduct]
        let monthlyAmount: Int64
        let boostsPerGift: Int32
        let perks: [PremiumValue]
        let promo: PremiumPromoConfiguration

        func value(limits: PremiumLimitConfig) -> Value {
            .record([
                "ready": .bool(true),
                "recipients": .list(recipients.map { peer in
                    .record([
                        "id": .string(String(peer.id.toInt64())),
                        "avatar": .string(LoomPeerAvatars.name(peer.id)),
                        "name": .string(peer.compactDisplayTitle),
                        "title": .string(peer.displayTitle),
                    ])
                }),
                "products": .list(products.map { product in
                    let (currency, amount) = product.priceCurrencyAndAmount
                    return .record([
                        "months": .int(Int(product.months)),
                        "amount": .int(Int(amount)),
                        "currency": .string(currency),
                        "storeTotal": product.storeProduct.map { .string($0.multipliedPrice(count: recipients.count)) } ?? .null,
                    ])
                }),
                "monthlyAmount": .int(Int(monthlyAmount)),
                "boostsPerGift": .int(Int(boostsPerGift)),
                "perks": .list(perks.enumerated().map { index, perk in
                    .record([
                        "id": .string(perk.rawValue),
                        "title": .string(perk.title(limits)),
                        "detail": .string(perk.info(limits)),
                        "icon": .string(PremiumGiftingLoomLibrary.perkImageName(perk, at: index)),
                    ])
                }),
            ])
        }
    }

    private final class Session {
        let context: any AccountContextProtocol
        var catalog: Catalog?
        private var purchase: Purchase?
        private var perk: PremiumValue?
        private var closePerk: (() -> Void)?
        private var perkController: ViewController?

        init(context: any AccountContextProtocol) {
            self.context = context
        }

        deinit {
            cancel()
            retirePerk()
        }

        func catalog(peerIds: [PeerId]) -> Signal<Catalog, NoError> {
            let recipients = context.account.postbox.transaction { transaction in
                peerIds.compactMap { transaction.getPeer($0) }
            }
            let storeProducts: Signal<[InAppPurchaseProduct], NoError>
            #if APP_STORE
            storeProducts = context.inAppPurchaseManager.availableProducts
            #else
            storeProducts = .single([])
            #endif
            let perks = [.business] + context.premiumOrder.premiumValues.uniqueElements.filter { !$0.isBusiness }
            let boosts = context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: Int32(4))
            return combineLatest(recipients, context.engine.payments.premiumGiftCodeOptions(peerId: nil), storeProducts, context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()))
            |> map { recipients, options, storeProducts, promo in
                let products = options.map { option in
                    PremiumGiftProduct(giftOption: option, storeProduct: storeProducts.first { $0.id == option.storeProductId })
                }
                let monthlyAmount = storeProducts.first { $0.id == "org.telegram.telegramPremium.monthly" }?.priceCurrencyAndAmount.amount
                    ?? options.first { $0.storeProductId == "org.telegram.telegramPremium.threeMonths.code_x1" && $0.months > 0 }.map { $0.amount / Int64($0.months) }
                    ?? 1
                return Catalog(recipients: recipients, products: products, monthlyAmount: monthlyAmount, boostsPerGift: boosts, perks: perks, promo: promo)
            }
            |> deliverOnMainQueue
        }

        func purchase(months: Int, window: Window, reply: @escaping (String) -> Void) {
            guard purchase == nil else { return }
            guard let catalog, !catalog.recipients.isEmpty, let product = catalog.products.first(where: { $0.months == months }) else {
                reply("cancelled")
                return
            }
            let attempt = Purchase()
            purchase = attempt
            let finish: (String) -> Void = { [weak self, weak attempt] status in
                guard let self, let attempt, self.purchase === attempt else { return }
                self.cancel()
                reply(status)
            }
            let recipients = catalog.recipients.map(\.id)
            #if APP_STORE
            if let storeProduct = product.storeProduct {
                buyInApp(product, storeProduct: storeProduct, recipients: recipients, window: window, attempt: attempt, finish: finish)
                return
            }
            #endif
            fetchInvoice(product, recipients: recipients, window: window, attempt: attempt, finish: finish)
        }

        func perkRequested(_ perk: PremiumValue, closed: @escaping () -> Void) {
            retirePerk()
            self.perk = perk
            closePerk = closed
        }

        func perkSheet(for id: String, size: NSSize) -> LoomNativeControl? {
            guard let catalog, let value = PremiumValue(rawValue: id), perk == value else { return nil }
            guard let features = PremiumBoardingFeaturesController(context, presentation: theme, value: value, stickers: [], configuration: catalog.promo, frame: NSRect(origin: .zero, size: size), back: { [weak self] in
                self?.closePerk?()
            }, makeAcceptView: {
                return nil
            }) else { return nil }
            perkController = features
            DispatchQueue.main.async { [weak features] in
                features?.viewDidAppear(true)
            }
            return PerkSheetControl(view: features.view) { [weak self, weak features] in
                guard let self, let features, self.perkController === features else { return }
                self.retirePerk()
            }
        }

        private func retirePerk() {
            perk = nil
            closePerk = nil
            guard let controller = perkController else { return }
            perkController = nil
            controller.viewWillDisappear(true)
            controller.window?.removeAllHandlers(for: controller)
        }

        func cancel() {
            let attempt = purchase
            purchase = nil
            attempt?.dispose()
        }

        private func fetchInvoice(_ product: PremiumGiftProduct, recipients: [PeerId], window: Window, attempt: Purchase, finish: @escaping (String) -> Void) {
            let (currency, amount) = product.priceCurrencyAndAmount
            let option = PremiumGiftCodeOption(users: Int32(recipients.count), months: product.months, storeProductId: nil, storeQuantity: 0, currency: currency, amount: amount)
            let source = BotPaymentInvoiceSource.giftCode(users: recipients, currency: currency, amount: amount, option: option, text: nil, entities: nil)
            let invoice = context.engine.payments.fetchBotPaymentInvoice(source: source)
            |> afterDisposed { [weak attempt] in
                DispatchQueue.main.async { [weak attempt] in
                    if attempt?.didReceiveInvoice == false { finish("cancelled") }
                }
            }
            let context = self.context
            attempt.request.set(showModalProgress(signal: invoice, for: window).start(next: { [weak attempt] invoice in
                guard let attempt else { return }
                attempt.didReceiveInvoice = true
                guard let checkout = AppActions.perform(.featureMakePaymentsCheckoutController, context, (source, invoice, nil, { status in
                    finish(status == .paid ? "paid" : "cancelled")
                })) ?? nil else {
                    finish("cancelled")
                    return
                }
                showModal(with: checkout, for: window)
            }, error: { _ in
                finish("invoiceMissing")
            }))
        }

        #if APP_STORE
        private func buyInApp(_ product: PremiumGiftProduct, storeProduct: InAppPurchaseProduct, recipients: [PeerId], window: Window, attempt: Purchase, finish: @escaping (String) -> Void) {
            let (currency, amount) = product.priceCurrencyAndAmount
            let purpose: AppStoreTransactionPurpose = .giftCode(peerIds: recipients, boostPeer: nil, currency: currency, amount: amount, text: nil, entities: nil)
            let manager = context.inAppPurchaseManager
            var checkedEligibility = false
            let lockModal = LoomScreens.modal("premium.lock", context: context)
            attempt.lockDelay.set(delaySignal(0.2).start(completed: { [weak attempt, weak window] in
                guard let attempt, let window, let lock = lockModal else { return }
                attempt.lock = lock
                showModal(with: lock, for: window)
            }))
            attempt.request.set((context.engine.payments.canPurchasePremium(purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { [weak attempt] allowed in
                guard let attempt else { return }
                checkedEligibility = true
                guard allowed else {
                    finish("cancelled")
                    return
                }
                attempt.storePurchase.set((manager.buyProduct(storeProduct, quantity: product.giftOption.storeQuantity, purpose: purpose) |> take(1) |> deliverOnMainQueue).start(next: { _ in
                    manager.finishAllTransactions()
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
                }, completed: {
                    finish("cancelled")
                }))
            }, completed: {
                if !checkedEligibility { finish("cancelled") }
            }))
        }
        #endif
    }

    private final class Purchase {
        let request = MetaDisposable()
        var didReceiveInvoice = false
        #if APP_STORE
        let storePurchase = MetaDisposable()
        let lockDelay = MetaDisposable()
        var lock: ModalViewController?
        #endif

        func dispose() {
            request.dispose()
            #if APP_STORE
            storePurchase.dispose()
            lockDelay.dispose()
            lock?.close()
            #endif
        }
    }
}

private final class PerkSheetControl: LoomNativeControl {
    let view: NSView
    private let removed: () -> Void

    init(view: NSView, removed: @escaping () -> Void) {
        self.view = view
        self.removed = removed
    }

    deinit {
        removed()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}
