import AppAnalytics
import ChatModeTypes
import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomAppKit; import Colors
import LoomTelegram
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public func PremiumBoardingController(context: any AccountContextProtocol, source: PremiumLogEventsSource = .settings, openFeatures: Bool = false, presentation: TelegramPresentationTheme = theme, focusOnItemTag: PremiumBoardingEntryTag? = nil, analyticsContext: AnalyticsContext? = nil) -> LoomPresentable? {
    LoomScreens.controller("premium.boarding", context: context, native: [
        "source": source, "openFeatures": openFeatures, "theme": presentation,
        "focus": focusOnItemTag as Any, "analytics": analyticsContext as Any,
    ])
}

final class PremiumBoardingSession {
    let context: any AccountContextProtocol
    let source: PremiumLogEventsSource
    let openFeatures: Bool
    let presentation: TelegramPresentationTheme
    let analyticsContext: AnalyticsContext
    private let presented: AnalyticsPresentation?
    private let canMakePayment: Bool
    private var premiumConfiguration = PremiumPromoConfiguration.defaultValue
    private var stickers: [TelegramMediaFile] = []
    private var storeProducts: [InAppPurchaseProduct] = []
    private var preloadedVideos = false
    private weak var screen: LoomScreenController?
    private let disposables = DisposableSet()
    private var openedChat = false
    var close: (() -> Void)?
    var feature: (value: PremiumValue, months: Int?, animated: Bool, back: () -> Void)?
    private var pageController: LoomScreenHost?

    static func configuration(context: any AccountContextProtocol, environment: LoomUIEnvironment, source: PremiumLogEventsSource, openFeatures: Bool, presentation: TelegramPresentationTheme, focus: PremiumBoardingEntryTag?, analyticsContext: AnalyticsContext?) -> LoomScreenConfiguration {
        let session = PremiumBoardingSession(context: context, source: source, openFeatures: openFeatures, presentation: presentation, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext(), presented: analyticsContext?.beginPresentation())
        let libraries = LoomTelegramLibraries.requests { command, args, call in
            session.handle(command, args: args, call: call)
        }
        var meta: [String: Value] = ["analytics": .string(analytics(source).rawValue)]
        if source == .business_standalone { meta["presentation"] = .string("push") }
        let state: [String: Value] = [
            "boardingSource": sourceRecord(source),
            "hostStyle": session.hostStyleRecord(),
            "focus": .string(focus == .toggleAds ? "toggle_ads" : ""),
            "openInitialFeature": .bool(openFeatures),
        ]
        var stickers: [TelegramMediaFile] = []
        if case let .limitedGift(gift) = source { stickers.append(gift.file) }
        return LoomScreenConfiguration(
            environment: periodEnvironment(environment, presentation: presentation),
            title: source == .business_standalone ? L.premiumBoarding.businessTelegramBusiness : nil,
            state: state, stickers: stickers, libraries: libraries, media: { [weak session] element, _ in session?.media(element) },
            images: (context as? LoomUIContextProviding)?.loomImages, meta: meta,
            configure: { controller in
                let screen: LoomScreenController?
                if let modal = controller as? LoomScreenModal {
                    modal.screen.analyticsContext = session.analyticsContext
                    modal.analyticsContext = session.analyticsContext
                    screen = modal.screen
                } else {
                    screen = controller as? LoomScreenController
                }
                if let screen { session.attach(to: screen) }
            }
        )
    }

    private static func sourceRecord(_ source: PremiumLogEventsSource) -> Value {
        let kind: String
        switch source {
        case .deeplink, .profile, .channel_boost: kind = "other"
        default: kind = source.value
        }
        var record: [String: Value] = ["source": .string(kind), "rawSource": .string(source.value)]
        switch source {
        case let .profile(peerId):
            record["peerId"] = .string(String(peerId.toInt64()))
        case let .gift(from, to, days, slug, unclaimed):
            var gift: [String: Value] = ["from": .string(String(from.toInt64())), "to": .string(String(to.toInt64())), "days": .int(Int(days)), "unclaimed": .bool(unclaimed)]
            if let slug { gift["slug"] = .string(slug) }
            record["gift"] = .record(gift)
        case let .limitedGift(gift):
            record["giftId"] = .string(String(gift.file.fileId.id))
            if let limit = gift.perUserLimit { record["giftLimit"] = .int(Int(limit.total)) }
        default:
            break
        }
        return .record(record)
    }

    private static func periodEnvironment(_ base: LoomUIEnvironment, presentation: TelegramPresentationTheme) -> LoomUIEnvironment {
        let selected = generateChatGroupToggleSelected(foregroundColor: presentation.colors.premium, backgroundColor: presentation.colors.underSelectedColor)
        let unselected = generateChatGroupToggleUnselected(foregroundColor: presentation.colors.grayIcon.withAlphaComponent(0.6), backgroundColor: NSColor.black.withAlphaComponent(0.05))
        return base.derived {
            var ctx = base.refresh()
            let fallback = ctx.theme.images
            ctx.theme.images = { name in
                name == "premium-boarding:radio-on" ? selected : name == "premium-boarding:radio-off" ? unselected : fallback?(name)
            }
            return ctx
        }
    }

    static func analytics(_ source: PremiumLogEventsSource) -> AnalyticsScreen {
        switch source {
        case .business_standalone: return .settingsBusiness
        case .business: return .premiumBusiness
        default: return .premiumPromo
        }
    }

    init(context: any AccountContextProtocol, source: PremiumLogEventsSource, openFeatures: Bool, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext, presented: AnalyticsPresentation?) {
        self.presented = presented; self.context = context; self.source = source
        self.openFeatures = openFeatures; self.presentation = presentation; self.analyticsContext = analyticsContext
        #if APP_STORE || DEBUG
        canMakePayment = context.inAppPurchaseManager.canMakePayments
        #else
        canMakePayment = true
        #endif
    }

    deinit {
        disposables.dispose()
        retirePage(animated: false)
        presented?.end()
    }

    private func hostStyleRecord() -> Value {
        let colors = presentation.colors
        return .record([
            "canPay": .bool(canMakePayment),
            "premiumColor": .string(LoomColorHex.clampedSRGB(colors.premium.srgba)),
            "monochrome": .bool(colors.parent.isMonochrome),
            "dim": .string(LoomColorHex.clampedSRGB(colors.blackTransparent.srgba)),
        ])
    }

    func attach(to screen: LoomScreenController) {
        self.screen = screen
        let media = screen.hostObject("premium.media") { Promise<(PremiumPromoConfiguration, [TelegramMediaFile])>() }
        disposables.add((media.get() |> deliverOnMainQueue).start(next: { [weak self] promo, stickers in
            guard let self else { return }
            self.premiumConfiguration = promo
            self.stickers = stickers
            guard !self.preloadedVideos else { return }
            self.preloadedVideos = true
            var delayValue: Double = 0
            for (_, video) in promo.videos {
                self.disposables.add(((AppActions.perform(.premiumPreloadVideo, self.context, video) ?? .complete()) |> delay(delayValue, queue: .concurrentBackgroundQueue())).start())
                if self.openFeatures { delayValue += 1 }
            }
        }))
        #if APP_STORE
        let productsPromise = screen.hostObject("premium.storeProducts") { Promise<[(id: String, amount: Int64, currency: String)]>() }
        disposables.add((context.inAppPurchaseManager.availableProducts |> map { $0.filter(\.isSubscription) } |> deliverOnMainQueue).start(next: { [weak self] products in
            self?.storeProducts = products
            productsPromise.set(.single(products.map { ($0.id, $0.priceCurrencyAndAmount.amount, $0.priceCurrencyAndAmount.currency) }))
        }))
        #endif
        disposables.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            guard let self else { return }
            self.screen?.set("hostStyle", self.hostStyleRecord())
        }))
    }

    private func handle(_ command: String, args: [Value], call: LoomCall) {
        switch command {
        case "appeared":
            if args.count >= 2, let event = args[0].asString, let closeEvent = args[1].asString {
                close = { call.send(closeEvent, []) }
                DispatchQueue.main.async { call.send(event, []) }
            }
            call.reply(.null)
        case "openFeature":
            if args.count >= 3, let id = args[0].asString, let value = PremiumValue(rawValue: id) {
                feature = (value, args[1].asInt, args[2].isTruthy, { call.send("featureBack", []) })
            }
            call.reply(.null)
        case "openBusinessFeature":
            if let id = args.first?.asString, let value = PremiumValue(rawValue: id) {
                PremiumAppActions.openBusinessFeatureObserved(context, value, analyticsContext: analyticsContext)
            }
            call.reply(.null)
        case "closeFeature":
            retirePage(animated: true)
            call.reply(.null)
        case "accept":
            guard args.count >= 2, let event = args[0].asString else { return call.reply(.null) }
            accept(months: args[1].asInt, window: call.ownerScreen?.window, call: call) { call.send(event, []) }
        case "link":
            if args.count >= 2, let event = args[0].asString, let target = args[1].asString, openLink(target) {
                call.send(event, [])
            }
            call.reply(.null)
        case "restore":
            premiumStoreRestore(context: context, analyticsContext: analyticsContext)
            call.reply(.null)
        default:
            call.reply(.null)
        }
    }

    private func openInfo(_ peerId: PeerId, _ action: ChatInitialAction?) {
        var updated = action
        if case let .start(parameter, _) = action { updated = .start(parameter: parameter, behavior: .automatic) }
        PremiumAppActions.openChatObserved(context, peerId, updated, analyticsContext: analyticsContext)
        openedChat = true
    }

    private func openLink(_ target: String) -> Bool {
        guard target.hasPrefix("status:"), let offset = Int(target.dropFirst(7)),
              let link = AppActions.perform(.messageEntityLink, context, (premiumConfiguration.statusEntities, premiumConfiguration.status, offset, { [weak self] peerId, _, _, action in
                  self?.openInfo(peerId, action)
              })) ?? nil else { return false }
        openedChat = false
        LinkHooks.shared.globalLinkExecutor().processURL(link)
        return openedChat
    }

    func page(_ element: Element) -> LoomNativeControl? {
        guard let feature, pageController == nil else { return nil }
        let presentationScope = analyticsContext.beginPresentation()
        defer { presentationScope.end() }
        let controller = PremiumBoardingFeaturesController(context, presentation: presentation, value: feature.value,
            stickers: stickers, configuration: premiumConfiguration, frame: NSRect(origin: .zero, size: element.frame.size),
            back: feature.back, makeAcceptView: {
                (element.style.embedState, { [weak self] window, call in
                    guard let self else { return call.reply(.null) }
                    if case let .gift(_, toId, _, slug?, true) = self.source, toId == self.context.peerId, !slug.isEmpty {
                        self.screen?.handle("buy")
                        return call.reply(.null)
                    }
                    guard self.canMakePayment else { return call.reply(.null) }
                    self.accept(months: feature.months, window: window, call: call) { [weak self] in self?.close?() }
                })
            })
        guard let controller else { return nil }
        controller.analyticsContext = analyticsContext
        pageController = controller
        DispatchQueue.main.async { [weak self, weak controller] in
            if self?.pageController === controller { controller?.viewDidAppear(feature.animated) }
        }
        return LoomViewSlot(controller.view)
    }

    func retirePage(animated: Bool) {
        feature = nil
        guard let controller = pageController else { return }
        pageController = nil
        controller.viewWillDisappear(animated)
        controller.window?.removeAllHandlers(for: controller)
    }

    private func option(for months: Int?) -> PremiumPromoConfiguration.PremiumProductOption? {
        let supported = premiumConfiguration.premiumProductOptions.filter { [1, 6, 12, 24].contains($0.months) }
        return supported.first { Int($0.months) == months } ?? supported.first
    }

    func accept(months: Int?, window: Window?, call: LoomCall, close: @escaping () -> Void) {
        var answered = false
        defer { if !answered { call.reply(.null) } }
        let context = self.context, analyticsContext = self.analyticsContext
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { [weak self] peerId, _, _, action in
            self?.openInfo(peerId, action); close()
        }
        if source == .grace_period {
            #if APP_STORE
            let fallback = "https://apps.apple.com/account/subscriptions"
            #else
            let fallback = "https://t.me/premiumbot?start=status"
            #endif
            let url = context.appConfiguration.getStringValue("premium_manage_subscription_url", orElse: fallback)
            PremiumAppActions.openLinkObserved(context, url, openInfo, analyticsContext: analyticsContext)
            close()
            return
        }
        let selected = option(for: months)
        #if APP_STORE
        if let productId = selected?.storeProductId, let product = storeProducts.first(where: { $0.id == productId }) {
            premiumStorePurchase(context: context, product: product, analyticsContext: analyticsContext, paid: close)
            return
        }
        #endif
        if let slug = PremiumBuyConfig(appConfiguration: context.appConfiguration).invoiceSlug {
            answered = true
            premiumInvoiceCheckout(context: context, slug: slug, analyticsContext: analyticsContext, call: call, paid: close)
        } else if let url = selected?.botUrl {
            PremiumAppActions.openLinkObserved(context, url, openInfo, analyticsContext: analyticsContext)
            close()
        }
    }

    func media(_ element: Element) -> LoomNativeControl? {
        guard element.kind == .media, !element.frame.isEmpty else { return nil }
        let sceneFrame = CGRect(origin: .zero, size: element.frame.size)
        switch element.style.image {
        case "premiumBoarding:page": return page(element)
        case "premiumBoarding:scene:star": return makeSceneSlot(PremiumStarSceneView(frame: sceneFrame))
        case "premiumBoarding:scene:coin": return makeSceneSlot(PremiumCoinSceneView(frame: sceneFrame))
        default: return nil
        }
    }

    private func makeSceneSlot(_ scene: PremiumRotatingSceneView) -> LoomViewSlot {
        LoomViewSlot(scene.sceneView, owner: PremiumSceneTimerHolder(scene: scene))
    }
}

private final class PremiumSceneTimerHolder {
    private let scene: PremiumRotatingSceneView
    private var timer: SwiftSignalKit.Timer?

    init(scene: PremiumRotatingSceneView) {
        self.scene = scene
        scene.updateLayout(size: scene.sceneView.frame.size, transition: .immediate)
        let timer = SwiftSignalKit.Timer(timeout: 5.0, repeat: true, completion: { [weak self] in self?.scene.playAgain() }, queue: .mainQueue())
        timer.start()
        self.timer = timer
    }

    deinit { timer?.invalidate() }
}
