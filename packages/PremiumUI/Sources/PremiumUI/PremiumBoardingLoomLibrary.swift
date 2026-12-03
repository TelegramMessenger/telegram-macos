import AppAnalytics
import Cocoa
import ChatModeTypes
import ColorPalette
import InAppPurchaseManager
import InAppSettings
import InlineStickerLayer
import InlineStickers
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

enum PremiumBoardingLoomLibrary {
    struct Screen {
        let session: PremiumBoardingSession
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let images: LoomImageSource
        let media: LoomNativeControlFactory
        let layers: LoomHostedLayerFactory
        let title: String?
        let state: [String: Value]
        let meta: [String: Value]
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController
    }

    static func make(context: any AccountContextProtocol, environment: LoomUIEnvironment, source: PremiumLogEventsSource, openFeatures: Bool, presentation: TelegramPresentationTheme, focus: PremiumBoardingEntryTag?, analyticsContext: AnalyticsContext?) -> Screen {
        let session = PremiumBoardingSession(context: context, source: source, openFeatures: openFeatures, presentation: presentation, analyticsContext: analyticsContext ?? Analytics.shared.unresolvedContext(), presented: analyticsContext?.beginPresentation())
        let libraries = LoomLibraries([LoomTelegramLibraries.premiumBoarding])
        libraries.implementSource("premiumBoarding.state") { _, _, update in
            session.start(update)
            return { [weak session] in session?.stop() }
        }
        libraries.implementAction("premiumBoarding.appeared") { args, call in
            guard args.count == 2, let event = args[0].asString, let close = args[1].asString else { return }
            session.appeared(close: { call.send(close, []) }) { call.send(event, []) }
        }
        libraries.implementAction("premiumBoarding.openFeature") { args, call in
            guard args.count == 2, let id = args[0].asString, let value = PremiumValue(rawValue: id) else { return }
            session.openFeature(value, months: args[1].asInt, animated: true)
        }
        libraries.implementAction("premiumBoarding.back") { args, call in
            guard let event = args.first?.asString else { return }
            if !session.stackBack(animated: true) { call.send(event, []) }
        }
        libraries.implementAction("premiumBoarding.accept") { args, call in
            guard args.count == 2, let event = args[0].asString else { return }
            session.accept(months: args[1].asInt, window: (call.origin as? NSView)?.window as? Window) { call.send(event, []) }
        }
        libraries.implementAction("premiumBoarding.copyLink") { _, _ in
            session.copyLink()
        }
        libraries.implementAction("premiumBoarding.link") { args, call in
            guard args.count == 2, let event = args[0].asString else { return }
            if session.openLink(args[1].text) { call.send(event, []) }
        }
        libraries.implementAction("premiumBoarding.restore") { _, _ in
            session.restore()
        }
        libraries.implementAction("premiumBoarding.toggleAds") { args, _ in
            _ = context.engine.accountData.updateAdMessagesEnabled(enabled: args.first?.isTruthy == true).startStandalone()
        }
        let images = PremiumBoardingImages(session: session, fallback: (context as? LoomUIContextProviding)?.loomImages)
        var meta: [String: Value] = ["analytics": .string(analytics(source).rawValue)]
        if source == .business_standalone {
            meta["presentation"] = .string("push")
        }
        var state: [String: Value] = [:]
        if focus == .toggleAds {
            state["focus"] = .string("toggle_ads")
        }
        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { screen, interactions, size in
            let modal = LoomModalController(screen, modalInteractions: interactions, size: size)
            screen.analyticsContext = session.analyticsContext
            modal.analyticsContext = session.analyticsContext
            return modal
        }
        return Screen(session: session, environment: periodEnvironment(environment, presentation: presentation), libraries: libraries, images: images, media: { [weak session] element, _ in session?.media(element) }, layers: { [weak session] element in session?.hostedLayer(element) }, title: source == .business_standalone ? L.premiumBoarding.businessTelegramBusiness : nil, state: state, meta: meta, modal: modal)
    }

    private static func periodEnvironment(_ base: LoomUIEnvironment, presentation: TelegramPresentationTheme) -> LoomUIEnvironment {
        let selected = generateChatGroupToggleSelected(foregroundColor: presentation.colors.premium, backgroundColor: presentation.colors.underSelectedColor)
        let unselected = generateChatGroupToggleUnselected(foregroundColor: presentation.colors.grayIcon.withAlphaComponent(0.6), backgroundColor: NSColor.black.withAlphaComponent(0.05))
        return base.derived {
            var context = base.refresh()
            let fallback = context.theme.images
            context.theme.images = { name in
                switch name {
                case "premium-boarding:radio-on": return selected
                case "premium-boarding:radio-off": return unselected
                default: return fallback?(name)
                }
            }
            return context
        }
    }

    static func analytics(_ source: PremiumLogEventsSource) -> AnalyticsScreen {
        switch source {
        case .business_standalone: return .settingsBusiness
        case .business: return .premiumBusiness
        default: return .premiumPromo
        }
    }
}

final class PremiumBoardingSession {
    let context: any AccountContextProtocol
    let source: PremiumLogEventsSource
    let openFeatures: Bool
    let presentation: TelegramPresentationTheme
    let analyticsContext: AnalyticsContext
    private let presented: AnalyticsPresentation?

    private var values: [PremiumValue]
    private var businessValues: [PremiumValue]
    private var isPremium: Bool
    private var premiumConfiguration = PremiumPromoConfiguration.defaultValue
    private var stickers: [TelegramMediaFile] = []
    private var canMakePayment: Bool
    private var peer: Peer?
    private var status: PremiumEmojiStatusInfo?
    private var periods: [PremiumPeriod] = []
    private var newPerks: [String]
    private var adsEnabled = false
    private var palette: Int = 0

    private var publish: ((Value) -> Void)?
    private var revision = 0
    private let disposables = DisposableSet()
    private var started = false
    private var loaded: [() -> Void] = []
    private var links: [Any] = []
    private var openedChat = false
    private var close: (() -> Void)?
    private var initialFeaturePending = false
    private var selectedMonths: Int?

    private var pageValue: PremiumValue?
    private var pageAnimated = false
    private var pageController: ViewController?

    init(context: any AccountContextProtocol, source: PremiumLogEventsSource, openFeatures: Bool, presentation: TelegramPresentationTheme, analyticsContext: AnalyticsContext, presented: AnalyticsPresentation?) {
        self.presented = presented
        self.context = context
        self.source = source
        self.openFeatures = openFeatures
        self.presentation = presentation
        self.analyticsContext = analyticsContext
        var canMakePayment = true
        #if APP_STORE || DEBUG
        canMakePayment = context.inAppPurchaseManager.canMakePayments
        #endif
        self.canMakePayment = canMakePayment
        self.isPremium = context.isPremium
        self.newPerks = FastSettings.premiumPerks
        self.businessValues = context.premiumOrder.premiumValues.filter { $0.isBusiness }.uniqueElements
        var rest = context.premiumOrder.premiumValues.filter { !$0.isBusiness }.uniqueElements
        if source != .business && source != .business_standalone {
            rest.insert(.business, at: min(1, rest.count))
        }
        self.values = rest
    }

    deinit {
        disposables.dispose()
        retirePage(animated: false)
        presented?.end()
    }

    #if DEBUG
    var lab: (isPremium: Bool, configuration: PremiumPromoConfiguration)?
    #endif

    func start(_ update: @escaping (Value) -> Void) {
        publish = update
        guard !started else {
            push()
            return
        }
        started = true
        #if DEBUG
        if let lab {
            isPremium = lab.isPremium
            premiumConfiguration = lab.configuration
            periods = PremiumBoardingSession.periods(lab.configuration, products: [])
            push()
            return
        }
        #endif
        subscribe()
    }

    static func periods(_ promo: PremiumPromoConfiguration, products: [InAppPurchaseManager.Product]) -> [PremiumPeriod] {
        promo.premiumProductOptions.compactMap { option in
            guard let value = PremiumPeriod.Period(rawValue: option.months) else { return nil }
            #if APP_STORE
            if products.first(where: { $0.id == option.storeProductId }) == nil {
                return nil
            }
            #endif
            return PremiumPeriod(period: value, options: promo.premiumProductOptions, storeProducts: products, storeProduct: products.first(where: { $0.id == option.storeProductId }), option: option)
        }
    }

    func stop() {
        publish = nil
    }

    private func subscribe() {
        let context = self.context
        let source = self.source
        let openFeatures = self.openFeatures
        disposables.add(context.engine.accountData.keepShortcutMessageListUpdated().startStrict())
        disposables.add(context.engine.accountData.keepCachedTimeZoneListUpdated().startStrict())
        disposables.add(context.engine.accountData.refreshBusinessChatLinks().startStrict())
        disposables.add(context.account.viewTracker.peerView(context.peerId, updateData: true).start())
        PremiumLogEvents.promo_screen_show(source).send(context: context)

        disposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.AdsEnabled(id: context.peerId)) |> deliverOnMainQueue).start(next: { [weak self] value in
            self?.adsEnabled = value
            self?.push()
        }))
        disposables.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.palette += 1
            self?.push()
        }))

        let products: Signal<[InAppPurchaseManager.Product], NoError>
        #if APP_STORE
        products = context.inAppPurchaseManager.availableProducts |> map { $0.filter { $0.isSubscription } }
        #else
        products = .single([])
        #endif

        let stickersKey: PostboxViewKey = .orderedItemList(id: Namespaces.OrderedItemList.CloudPremiumStickers)
        let stickers: Signal<[TelegramMediaFile], NoError> = context.account.postbox.combinedView(keys: [stickersKey])
        |> map { views -> [TelegramMediaFile] in
            guard let view = views.views[stickersKey] as? OrderedItemListView else { return [] }
            return view.items.compactMap { $0.contents.get(RecentMediaItem.self)?.media._parse() }
        }
        |> take(1)

        let premiumPromo = context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.PremiumPromo())
        let isPremium = context.account.postbox.peerView(id: context.account.peerId) |> map { view -> Bool in
            view.peers[view.peerId]?.isPremium ?? false
        }

        disposables.add(combineLatest(queue: Queue.mainQueue(), products, premiumPromo, stickers, isPremium, PremiumBoardingSession.peer(context: context, source: source)).start(next: { [weak self] products, promo, stickers, isPremium, peerAndStatus in
            guard let self else { return }
            self.isPremium = isPremium
            self.premiumConfiguration = promo
            self.stickers = stickers
            self.periods = PremiumBoardingSession.periods(promo, products: products)
            if let peer = peerAndStatus.0 {
                self.peer = peer
                self.status = peerAndStatus.1
            }
            self.push()
            var delayValue: Double = 0
            for (_, video) in promo.videos {
                self.disposables.add(((AppActions.perform(.premiumPreloadVideo, context, video) ?? .complete()) |> delay(delayValue, queue: .concurrentBackgroundQueue())).start())
                if openFeatures {
                    delayValue += 1
                }
            }
        }))
    }

    private static func peer(context: any AccountContextProtocol, source: PremiumLogEventsSource) -> Signal<(Peer?, PremiumEmojiStatusInfo?), NoError> {
        switch source {
        case let .profile(peerId):
            return context.account.postbox.transaction { $0.getPeer(peerId) }
            |> mapToSignal { peer -> Signal<(Peer?, PremiumEmojiStatusInfo?), NoError> in
                guard let peer, let status = peer.emojiStatus else {
                    return .single((peer, nil))
                }
                return context.inlinePacksContext.load(fileId: status.fileId) |> mapToSignal { file -> Signal<(Peer?, PremiumEmojiStatusInfo?), NoError> in
                    guard let file, let reference = file.emojiReference else {
                        return .single((peer, nil))
                    }
                    if isDefaultStatusesPackId(reference) {
                        return .single((peer, .init(status: status, file: file, info: nil, items: [])))
                    }
                    return context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> map { pack -> (Peer?, PremiumEmojiStatusInfo?) in
                        switch pack {
                        case let .result(info, items, _):
                            return (peer, PremiumEmojiStatusInfo(status: status, file: file, info: info._parse(), items: items))
                        default:
                            return (peer, nil)
                        }
                    } |> filter { $0.1 != nil } |> take(1)
                }
            }
        case let .gift(from, to, _, _, _):
            return context.account.postbox.transaction { ($0.getPeer(from == context.peerId ? to : from), nil) }
        default:
            return .single((nil, nil))
        }
    }

    private func push() {
        revision += 1
        guard !periods.isEmpty else { return }
        let value = record()
        publish?(value)
        openInitialFeature()
        if !loaded.isEmpty {
            let replies = loaded
            loaded = []
            DispatchQueue.main.async {
                replies.forEach { $0() }
            }
        }
    }

    private var sourceKind: String {
        switch source {
        case .business: return "business"
        case .business_standalone: return "business_standalone"
        default: return "other"
        }
    }

    private var slug: String? {
        if case let .gift(_, _, _, slug, _) = source { return slug }
        return nil
    }

    private var activateForFree: Bool {
        if case let .gift(_, toId, _, slug, unclaimed) = source, slug != nil, unclaimed {
            return context.peerId == toId
        }
        return false
    }

    private func buttonTitle(_ period: PremiumPeriod) -> String {
        if activateForFree {
            return L.premiumBoarding.activateForFree
        }
        if !canMakePayment {
            return L.premium.boardingPaymentNotAvailalbe
        }
        return source == .grace_period ? period.renewString : period.buyString
    }

    private func record() -> Value {
        links = []
        let limits = context.premiumLimits
        let theme = presentation
        let perk: (PremiumValue, Int) -> Value = { value, index in
            .record([
                "id": .string(value.rawValue),
                "title": .string(value.title(limits)),
                "detail": .string(value.info(limits)),
                "icon": .string("premium-boarding-perk:\(self.palette):\(index):\(value.rawValue)"),
                "isNew": .bool(self.newPerks.contains(value.rawValue)),
            ])
        }
        var giftLink: Value = .null
        if case let .gift(fromId, _, _, slug, unclaimed) = source, fromId != context.peerId, let slug, unclaimed {
            giftLink = .string(String(decoding: (context.meUrlDisplayPrefix + "giftcode/\(slug.prefixWithDots(20))").utf16.prefix(16_384), as: UTF16.self))
        }
        let status = AppActions.perform(.premiumApplyMessageEntities, context, (premiumConfiguration.statusEntities, premiumConfiguration.status, 11.5, { [weak self] peerId, _, _, action in
            self?.openInfo(peerId, action)
        }, theme.colors.listGrayText, theme.colors.isDark, theme.bubbled)) ?? NSAttributedString()
        return .record([
            "ready": .bool(!periods.isEmpty),
            "revision": .int(revision),
            "source": .string(sourceKind),
            "isPremium": .bool(isPremium),
            "activateForFree": .bool(activateForFree),
            "canPay": .bool(canMakePayment),
            "premiumColor": .string(hex(theme.colors.premium)),
            "header": header(),
            "giftLink": giftLink,
            "periods": .list(periods.map { period in
                .record([
                    "months": .int(Int(period.period.rawValue)),
                    "title": .string(period.titleString),
                    "price": .string(period.priceString),
                    "discount": .int(period.discountString),
                    "button": .string(buttonTitle(period)),
                ])
            }),
            "business": .list(businessValues.enumerated().map { perk($0.element, $0.offset) }),
            "perks": .list(values.uniqueElements.enumerated().map { perk($0.element, $0.offset) }),
            "moreBusiness": .string(L.premiumBoarding.moreBusinessHeader(values.count)),
            "status": spans(status, defaultColor: theme.colors.listGrayText),
            "adsEnabled": .bool(adsEnabled),
            "page": pageRecord,
            "dim": .string(hex(theme.colors.blackTransparent)),
        ])
    }

    private var pageRecord: Value {
        guard let value = pageValue else { return .null }
        return .record(["id": .string(value.rawValue), "animated": .bool(pageAnimated)])
    }

    private enum SceneKind {
        case coin
        case star
        case gift(StarGift.Gift)
    }

    private var sceneKind: SceneKind {
        if case let .limitedGift(gift) = source {
            return .gift(gift)
        } else if source == .business_standalone || source == .business {
            return .coin
        }
        return .star
    }

    private func header() -> Value {
        let theme = presentation
        let markdownValues = MarkdownTemplateValues()
        let title: NSAttributedString
        let info = NSMutableAttributedString()
        let context = self.context
        let analyticsContext = self.analyticsContext
        let attributes = MarkdownAttributes(body: MarkdownAttributeSet(font: .medium(.header), textColor: theme.colors.text), bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text), link: MarkdownAttributeSet(font: .medium(.header), textColor: theme.colors.peerAvatarVioletBottom), linkAttribute: { contents in
            return (NSAttributedString.Key.link.rawValue, contents)
        })
        switch sceneKind {
        case let .gift(gift):
            title = .initialize(string: L.premium.starGiftTitle, color: theme.colors.text, font: .medium(.header))
            _ = info.append(string: L.premium.starGiftInfo(Int(gift.perUserLimit?.total ?? 0)), color: theme.colors.text, font: .normal(.text))
            info.detectBoldColorInString(with: .medium(.text))
        case .coin:
            title = .initialize(string: L.premiumBoarding.businessTelegramBusiness, color: theme.colors.text, font: .medium(.header))
            _ = info.append(string: isPremium ? L.premiumBoarding.businessTelegramBusinessHeaderInfo1 : L.premiumBoarding.businessTelegramBusinessHeaderInfo2, color: theme.colors.text, font: .normal(.text))
        case .star where source == .grace_period:
            title = .initialize(string: L.premium.boardingGraceTitle, color: theme.colors.text, font: .medium(.header))
            _ = info.append(string: L.premium.boardingGraceText, color: theme.colors.text, font: .normal(.text))
            info.detectBoldColorInString(with: .medium(.text))
        case .star:
            if let peer {
                if case let .gift(from, _, days, _, _) = source {
                    let text = from == context.peerId
                        ? L.premium.boardingPeerGiftYouTitleUpdated(markdownValues.insert(peer.displayTitle), "\(timeIntervalString(Int(days) * 60 * 60 * 24))")
                        : L.premium.boardingPeerGiftTitleUpdated(markdownValues.insert(peer.displayTitle), "\(timeIntervalString(Int(days) * 60 * 60 * 24))")
                    title = markdownValues.render(text, attributes: attributes)
                } else if let status {
                    if let info = status.info {
                        let packFile: TelegramMediaFile = status.items.first?.file._parse() ?? status.file
                        let attr = markdownValues.render(L.premium.boardingPeerStatusCustomTitle(markdownValues.insert(peer.displayTitle), markdownValues.insert(info.title)), attributes: MarkdownAttributes(body: MarkdownAttributeSet(font: .medium(.header), textColor: theme.colors.text), bold: MarkdownAttributeSet(font: .bold(.text), textColor: theme.colors.text), link: MarkdownAttributeSet(font: .medium(.header), textColor: theme.colors.peerAvatarVioletBottom), linkAttribute: { _ in
                            return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                                PremiumAppActions.showStickerPackPreviewObserved(context, info.shortName, analyticsContext: analyticsContext)
                            }))
                        })).mutableCopy() as! NSMutableAttributedString
                        let range = attr.string.nsstring.range(of: clown)
                        if range.location != NSNotFound {
                            attr.addAttribute(TextInputAttributes.embedded, value: "\(packFile.fileId.id)", range: range)
                        }
                        title = attr
                    } else {
                        title = .initialize(string: L.premium.boardingPeerStatusDefaultTitle(peer.displayTitle), color: theme.colors.text, font: .medium(.header))
                    }
                } else {
                    title = markdownValues.render(L.premium.boardingPeerTitle(markdownValues.insert(peer.displayTitle)), attributes: attributes)
                }
                let text: String
                if case let .gift(from, _, _, slug, _) = source {
                    text = from == context.peerId ? L.premium.boardingPeerGiftYouInfo : (slug != nil ? L.premium.boardingPeerGiftLinkInfo : L.premium.boardingPeerGiftInfo)
                } else if peer.emojiStatus != nil {
                    text = L.premium.boardingPeerStatusInfo
                } else {
                    text = L.premium.boardingPeerInfo
                }
                _ = info.append(string: text, color: theme.colors.text, font: .normal(.text))
                info.detectBoldColorInString(with: .medium(.text))
            } else {
                title = .initialize(string: isPremium ? L.premium.boardingGotTitle : L.premium.boardingTitle, color: theme.colors.text, font: .medium(.header))
                if isPremium {
                    info.append(AppActions.perform(.premiumApplyMessageEntities, context, (premiumConfiguration.statusEntities, premiumConfiguration.status, 13, { [weak self] peerId, _, _, action in
                        self?.openInfo(peerId, action)
                    }, nil, theme.colors.isDark, theme.bubbled)) ?? NSAttributedString())
                } else {
                    _ = info.append(string: L.premium.boardingInfo, color: theme.colors.text, font: .normal(.text))
                    info.detectBoldColorInString(with: .medium(.text))
                }
            }
        }
        let media: String
        let sticker: Bool
        switch sceneKind {
        case .gift:
            media = "premiumBoarding:gift"
            sticker = true
        case .coin:
            media = "premiumBoarding:scene:coin"
            sticker = false
        case .star:
            if peer?.emojiStatus != nil {
                media = "premiumBoarding:status"
                sticker = true
            } else {
                media = "premiumBoarding:scene:star"
                sticker = false
            }
        }
        return .record([
            "media": .string(media),
            "sticker": .bool(sticker),
            "lift": .bool(peer?.emojiStatus != nil),
            "title": spans(title, defaultColor: theme.colors.text),
            "info": spans(info, defaultColor: theme.colors.text),
            "label": .string(TGUIKitAccessibility.spokenText(title)),
            "detail": .string(TGUIKitAccessibility.spokenText(info)),
        ])
    }

    private func spans(_ text: NSAttributedString, defaultColor: NSColor) -> Value {
        var out: [Value] = []
        text.enumerateAttributes(in: NSRange(location: 0, length: text.length)) { attrs, range, _ in
            let font = attrs[.font] as? NSFont ?? .normal(.text)
            var span: [String: Value] = [
                "text": .string(text.attributedSubstring(from: range).string),
                "size": .double(Double(font.pointSize)),
                "weight": .string(weight(font)),
            ]
            if let color = attrs[.foregroundColor] as? NSColor, color != defaultColor {
                span["color"] = .string(hex(color))
            }
            if let fileId = attrs[TextInputAttributes.embedded] as? String {
                span["emoji"] = .string(fileId)
            }
            if let link = attrs[.link] {
                span["link"] = .string("link:\(links.count)")
                links.append(link)
            }
            out.append(.record(span))
        }
        return .list(Array(out.prefix(LoomSpans.maxSpans)))
    }

    private func weight(_ font: NSFont) -> String {
        let traits = font.fontDescriptor.object(forKey: .traits) as? [NSFontDescriptor.TraitKey: Any]
        let w = (traits?[.weight] as? CGFloat) ?? 0
        if w >= NSFont.Weight.bold.rawValue - 0.01 { return "bold" }
        if w >= NSFont.Weight.semibold.rawValue - 0.01 { return "semibold" }
        if w >= NSFont.Weight.medium.rawValue - 0.01 { return "medium" }
        return "regular"
    }

    private func hex(_ color: NSColor) -> String {
        let c = color.usingColorSpace(.sRGB) ?? color
        let parts = [c.redComponent, c.greenComponent, c.blueComponent, c.alphaComponent].map { Int(($0 * 255).rounded()) }
        return "#" + parts.map { String(format: "%02x", max(0, min(255, $0))) }.joined()
    }

    private func openInfo(_ peerId: PeerId, _ action: ChatInitialAction?) {
        var updated = action
        if case let .start(parameter, _) = action {
            updated = .start(parameter: parameter, behavior: .automatic)
        }
        PremiumAppActions.openChatObserved(context, peerId, updated, analyticsContext: analyticsContext)
        openedChat = true
    }

    func openLink(_ target: String) -> Bool {
        guard target.hasPrefix("link:"), let index = Int(target.dropFirst("link:".count)), index < links.count else { return false }
        openedChat = false
        LinkHooks.shared.globalLinkExecutor().processURL(links[index])
        return openedChat
    }

    func appeared(close: @escaping () -> Void, loaded: @escaping () -> Void) {
        self.close = close
        initialFeaturePending = openFeatures
        if !periods.isEmpty {
            openInitialFeature()
            DispatchQueue.main.async(execute: loaded)
        } else {
            self.loaded.append(loaded)
        }
    }

    private func openInitialFeature() {
        guard initialFeaturePending, !periods.isEmpty else { return }
        initialFeaturePending = false
        if let value = source.features {
            openFeature(value, months: nil, animated: false)
        }
    }

    func openFeature(_ value: PremiumValue, months: Int?, animated: Bool) {
        if let months {
            selectedMonths = months
        }
        FastSettings.dismissPremiumPerk(value.rawValue)
        if source == .business_standalone {
            PremiumAppActions.openBusinessFeatureObserved(context, value, analyticsContext: analyticsContext)
            return
        }
        guard pageValue == nil else { return }
        pageValue = value
        pageAnimated = animated
        newPerks.removeAll(where: { $0 == value.rawValue })
        push()
    }

    func page(size: CGSize) -> LoomNativeControl? {
        guard let value = pageValue, pageController == nil else { return nil }
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        guard let controller = PremiumBoardingFeaturesController(context, presentation: self.presentation, value: value, stickers: stickers, configuration: premiumConfiguration, frame: NSRect(origin: .zero, size: size), back: { [weak self] in
            _ = self?.stackBack(animated: true)
        }, makeAcceptView: { [weak self] in
            self?.makeAcceptView()
        }) else { return nil }
        controller.analyticsContext = analyticsContext
        pageController = controller
        let animated = pageAnimated
        DispatchQueue.main.async { [weak controller] in
            controller?.viewDidAppear(animated)
        }
        return PremiumFeatureNativeControl(controller.view)
    }

    @discardableResult
    func stackBack(animated: Bool) -> Bool {
        guard pageValue != nil else { return false }
        pageValue = nil
        retirePage(animated: animated)
        push()
        return true
    }

    private func retirePage(animated: Bool) {
        guard let controller = pageController else { return }
        pageController = nil
        controller.viewWillDisappear(animated)
        controller.window?.removeAllHandlers(for: controller)
    }

    private func makeAcceptView() -> PremiumFeaturesAccept? {
        if !isPremium, let period = periods.first(where: { Int($0.period.rawValue) == selectedMonths }) ?? periods.first {
            return PremiumFeaturesAccept(title: buttonTitle(period), enabled: canMakePayment || activateForFree, kind: .subscribe, perform: { [weak self] window in
                self?.accept(months: nil, window: window, close: { [weak self] in self?.close?() })
            })
        }
        return PremiumFeaturesAccept(title: L.modal.ok, enabled: true, kind: .ok, perform: { [weak self] _ in
            _ = self?.stackBack(animated: true)
        })
    }

    func accept(months: Int?, window: Window?, close: @escaping () -> Void) {
        if let months {
            selectedMonths = months
        }
        let context = self.context
        let analyticsContext = self.analyticsContext
        let window = window ?? context.window
        if activateForFree, let slug {
            if isPremium {
                showModalText(for: window, text: L.premiumBoarding.activateForFreeAlready)
            } else {
                _ = context.engine.payments.applyPremiumGiftCode(slug: slug).start()
                PlayConfetti(for: window)
                showModalText(for: window, text: L.giftLink.useSuccess)
                close()
            }
            return
        }
        context.engine.accountData.addAppLogEvent(type: PremiumLogEvents.promo_screen_accept.value)
        let period = periods.first(where: { Int($0.period.rawValue) == selectedMonths }) ?? periods.first
        let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?) -> Void = { [weak self] peerId, _, _, action in
            self?.openInfo(peerId, action)
            close()
        }
        let buyNonStore = { [source] in
            let url = context.appConfiguration.getStringValue("premium_manage_subscription_url", orElse: "https://t.me/premiumbot?start=status")
            if source == .grace_period {
                PremiumAppActions.openLinkObserved(context, url, openInfo, analyticsContext: analyticsContext)
                close()
                return
            }
            if let slug = PremiumBuyConfig(appConfiguration: context.appConfiguration).invoiceSlug {
                premiumInvoiceCheckout(context: context, slug: slug, analyticsContext: analyticsContext, paid: close)
            } else if let url = period?.option.botUrl {
                PremiumAppActions.openLinkObserved(context, url, openInfo, analyticsContext: analyticsContext)
                close()
            }
        }
        #if APP_STORE
        let url = context.appConfiguration.getStringValue("premium_manage_subscription_url", orElse: "https://apps.apple.com/account/subscriptions")
        if source == .grace_period {
            PremiumAppActions.openLinkObserved(context, url, openInfo, analyticsContext: analyticsContext)
            close()
            return
        }
        guard let product = period?.storeProduct else {
            buyNonStore()
            return
        }
        premiumStorePurchase(context: context, product: product, analyticsContext: analyticsContext, paid: close)
        #else
        buyNonStore()
        #endif
    }

    func copyLink() {
        guard let slug else { return }
        copyToClipboard(context.meUrlDisplayPrefix + "giftcode/\(slug)")
    }

    func restore() {
        premiumStoreRestore(context: context, analyticsContext: analyticsContext)
    }

    func image(_ name: String, scale: CGFloat) -> CGImage? {
        let parts = name.split(separator: ":").map(String.init)
        switch parts.first {
        case "premium-boarding-perk":
            guard parts.count == 4, let index = Int(parts[2]), let value = PremiumValue(rawValue: parts[3]) else { return nil }
            return value.icon(index, business: value.isBusiness, presentation: presentation)
        default:
            return nil
        }
    }

    func media(_ element: Element) -> LoomNativeControl? {
        guard element.kind == .media, !element.frame.isEmpty else { return nil }
        let sceneFrame = CGRect(origin: .zero, size: element.frame.size)
        switch element.style.image {
        case "premiumBoarding:page":
            return page(size: element.frame.size)
        case "premiumBoarding:scene:star":
            return PremiumBoardingSceneControl(scene: PremiumStarSceneView(frame: sceneFrame))
        case "premiumBoarding:scene:coin":
            return PremiumBoardingSceneControl(scene: PremiumCoinSceneView(frame: sceneFrame))
        default:
            return nil
        }
    }

    func hostedLayer(_ element: Element) -> LoomHostedLayer? {
        guard element.kind == .media else { return nil }
        switch element.style.image {
        case "premiumBoarding:gift":
            guard case let .limitedGift(gift) = source else { return nil }
            return PremiumBoardingStickerHost(account: context.account, inlinePacksContext: context.inlinePacksContext, fileId: gift.file.fileId.id, file: gift.file)
        case "premiumBoarding:status":
            guard let status = peer?.emojiStatus else { return nil }
            return PremiumBoardingStickerHost(account: context.account, inlinePacksContext: context.inlinePacksContext, fileId: status.fileId, file: nil)
        default:
            return nil
        }
    }
}

private final class PremiumBoardingImages: LoomImageSource {
    private weak var session: PremiumBoardingSession?
    private let fallback: LoomImageSource?

    init(session: PremiumBoardingSession, fallback: LoomImageSource?) {
        self.session = session
        self.fallback = fallback
    }

    private func owns(_ name: String) -> Bool {
        name.hasPrefix("premium-boarding-perk:")
    }

    func handles(_ name: String) -> Bool {
        owns(name) || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !owns(name) && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(session?.image(name, scale: scale), false)
            return nil
        }
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        if owns(name) {
            update(session?.image(name, scale: scale), false)
            return nil
        }
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        fallback?.inlineMedia(id, size: size, tint: tint)
    }
}

private final class PremiumBoardingSceneControl: LoomNativeControl {
    private let scene: PremiumSceneView & NSView
    private var timer: SwiftSignalKit.Timer?
    var view: NSView { scene }
    var followsAncestorMotion: Bool { true }

    init(scene: PremiumSceneView & NSView) {
        self.scene = scene
        scene.updateLayout(size: scene.frame.size, transition: .immediate)
        let timer = SwiftSignalKit.Timer(timeout: 5.0, repeat: true, completion: { [weak self] in
            self?.scene.playAgain()
        }, queue: .mainQueue())
        timer.start()
        self.timer = timer
    }

    deinit {
        timer?.invalidate()
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}

    func frame(for rect: CGRect) -> CGRect {
        CGRect(x: rect.midX - scene.frame.width / 2, y: rect.minY, width: scene.frame.width, height: rect.height)
    }
}

private final class PremiumBoardingStickerHost: LoomHostedLayer {
    let layer = CALayer()
    private let account: Account
    private let inlinePacksContext: InlineStickersContext?
    private let fileId: Int64
    private let file: TelegramMediaFile?
    private weak var view: NSView?
    private var sticker: InlineStickerItemLayer?
    private var size: CGSize = .zero
    private var playable = false

    var playsMedia: Bool { true }

    init(account: Account, inlinePacksContext: InlineStickersContext?, fileId: Int64, file: TelegramMediaFile?) {
        self.account = account
        self.inlinePacksContext = inlinePacksContext
        self.fileId = fileId
        self.file = file
    }

    func hosted(in view: NSView?) {
        self.view = view
        sticker?.superview = view
    }

    func setPlayable(_ playable: Bool) {
        self.playable = playable
        sticker?.isPlayable = playable
    }

    func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
        guard size.width > 0, size.height > 0, size != self.size else { return }
        sticker?.removeFromSuperlayer()
        let current = InlineStickerItemLayer(account: account, inlinePacksContext: inlinePacksContext, emoji: .init(fileId: fileId, file: file, emoji: ""), size: size)
        current.superview = view
        current.isPlayable = playable
        current.frame = CGRect(origin: .zero, size: size)
        layer.addSublayer(current)
        sticker = current
        self.size = size
    }
}
