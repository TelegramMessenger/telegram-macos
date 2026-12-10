import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import InAppSettings
import TelegramTheme
import TelegramContext
import TelegramUtils
import FeatureNavigation
import InputDataUI
import SceneEffects
import ShortPeerRow
import LoomCore
import LoomTelegram
import LoomUI

enum PremiumGiftingLoomLibrary {
    static func make(context: any AccountContextProtocol, peerIds: [PeerId]) -> (libraries: LoomLibraries, images: LoomImageSource, media: LoomNativeControlFactory) {
        let session = Session(context: context)
        let avatars = LoomPeerAvatars(account: context.account, fallback: Self.images(), placeholderFont: { _ in .avatar(15) })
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
            guard let id = args.first?.asString, let perk = PremiumValue(rawValue: id), let catalog = session.catalog,
                  !StarsHooks.shared.premiumValueIsBusiness(perk), perk == .business || catalog.perks.contains(perk) else { return }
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

    private static func images() -> LoomImageSource {
        let images = LoomImagePipeline()
        images.register("premium-perk:") { name, _, _, update in
            let parts = name.split(separator: ":")
            guard parts.count == 3, let index = Int(parts[1]), index >= 0,
                  let perk = PremiumValue(rawValue: String(parts[2])), !StarsHooks.shared.premiumValueIsBusiness(perk) else {
                update(nil, true)
                return nil
            }
            update(StarsHooks.shared.premiumValueIcon(perk, index), true)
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

    static func buttonTheme() -> ModalViewController.Theme {
        .init(text: theme.colors.text, grayText: theme.colors.grayText, background: .clear, border: .clear, accent: theme.colors.accent, grayForeground: .clear, activeBackground: .clear, activeBorder: theme.colors.border, listBackground: .clear)
    }

    struct Catalog {
        let recipients: [Peer]
        let products: [PremiumGiftProduct]
        let storeMonthlyAmount: Int64?
        let boostsPerGift: Int32
        let perks: [PremiumValue]
        let promo: PremiumPromoConfiguration

        func value(limits: PremiumLimitConfig) -> Value {
            .record([
                "ready": .bool(true),
                "recipients": .list(recipients.map(Self.recipientValue)),
                "products": .list(products.map { product in
                    let (currency, amount) = product.priceCurrencyAndAmount
                    return .record([
                        "months": .int(Int(product.months)),
                        "amount": .int(Int(amount)),
                        "currency": .string(currency),
                        "optionAmount": .int(Int(product.giftOption.amount)),
                        "storeProductId": product.giftOption.storeProductId.map(Value.string) ?? .null,
                        "storeTotal": product.storeProduct.map { .string($0.multipliedPrice(count: recipients.count)) } ?? .null,
                    ])
                }),
                "storeMonthlyAmount": storeMonthlyAmount.map { .int(Int($0)) } ?? .null,
                "boostsPerGift": .int(Int(boostsPerGift)),
                "perks": .list(perks.map { perk in
                    .record([
                        "id": .string(perk.rawValue),
                        "business": .bool(StarsHooks.shared.premiumValueIsBusiness(perk)),
                    ])
                }),
                "limits": .record([
                    "channels": .int(limits.channels_limit_premium),
                    "folders": .int(limits.dialog_filters_limit_premium),
                    "pins": .int(limits.dialog_pinned_limit_premium),
                    "publicLinks": .int(limits.channels_public_limit_premium),
                    "uploadBytes": .int(limits.upload_max_fileparts_default),
                ]),
            ])
        }

        private static func recipientValue(_ peer: Peer) -> Value {
            var fields: [String: Value] = ["id": .string(String(peer.id.toInt64()))]
            switch peer {
            case let user as TelegramUser:
                fields["user"] = .record([
                    "firstName": user.firstName.map(Value.string) ?? .null,
                    "lastName": user.lastName.map(Value.string) ?? .null,
                    "phone": user.phone.map(Value.string) ?? .null,
                    "anonymous": .bool(user.id.isAnonymousSavedMessages),
                ])
            case let group as TelegramGroup:
                fields["title"] = .string(group.title)
            case let channel as TelegramChannel:
                fields["title"] = .string(channel.title)
            case let community as TelegramCommunity:
                fields["title"] = .string(community.title)
            case let filter as TelegramFilterCategory:
                fields["filterCategory"] = .int(Int(filter.category.rawValue))
            case is TelegramStoryRepostPeerObject:
                fields["storyRepost"] = .bool(true)
            default:
                break
            }
            return .record(fields)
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
            let recipients = context.engine.premiumGiftRecipients(peerIds)
            let storeProducts: Signal<[InAppPurchaseProduct], NoError>
            #if APP_STORE
            storeProducts = context.inAppPurchaseManager.availableProducts
            #else
            storeProducts = .single([])
            #endif
            let perks = context.premiumOrder.premiumValues
            let boosts = context.appConfiguration.getGeneralValue("boosts_per_sent_gift", orElse: Int32(4))
            return combineLatest(recipients, context.engine.payments.premiumGiftCodeOptions(peerId: nil), storeProducts, context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo()))
            |> map { recipients, options, storeProducts, promo in
                let products = options.map { option in
                    PremiumGiftProduct(giftOption: option, storeProduct: storeProducts.first { $0.id == option.storeProductId })
                }
                let storeMonthlyAmount = storeProducts.first { $0.id == "org.telegram.telegramPremium.monthly" }?.priceCurrencyAndAmount.amount
                return Catalog(recipients: recipients, products: products, storeMonthlyAmount: storeMonthlyAmount, boostsPerGift: boosts, perks: perks, promo: promo)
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
            guard let features = StarsHooks.shared.makePremiumBoardingFeaturesController(context, value, catalog.promo, NSRect(origin: .zero, size: size), { [weak self] in
                self?.closePerk?()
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

private extension TelegramEngine {
    func premiumGiftRecipients(_ peerIds: [PeerId]) -> Signal<[Peer], NoError> {
        account.postbox.transaction { transaction in
            peerIds.compactMap { transaction.getPeer($0) }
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
