import ChatModeTypes
import PlatformServices
import Foundation; import FeatureNavigation
import Colors
import UniqueGiftBackground
import TelegramCore
import SwiftSignalKit
import TelegramEngineBackend
import TelegramScreenBackend
import TelegramTheme
import TelegramContext
import InlineStickerLayer
import TelegramUtils
import InputDataUI
import TelegramMedia
import FoundationUtils
import InputView
import AppAnalytics
import LoomCore
import LoomTelegram
import LoomUI

func giftPurchaseMessage(_ message: Updated_ChatTextInputState?) -> (String?, [MessageTextEntity]?) {
    guard let message, !message.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
        return (nil, nil)
    }
    let entities = message.textInputState().messageTextEntities()
    return (message.string, entities.isEmpty ? nil : entities)
}

extension StarGiftNftSource {
    var screenPresentation: (mode: String, analytics: AnalyticsScreen) {
        switch self {
        case .quickLook: return ("quickLook", .giftsUnique)
        case .preview: return ("preview", .giftsUpgrade)
        case .previewWear: return ("previewWear", .giftsWearPreview)
        case .upgrade: return ("upgrade", .giftsUpgrade)
        case .giftUpgrade: return ("giftUpgrade", .giftsUpgrade)
        case .craftSuccess: return ("craftSuccess", .giftsUnique)
        }
    }
}

public final class GiftPresentation: LoomBoundLibrary, LoomPageBackend {
    public func bind(_ screen: inout LoomScreenConfiguration) {
        screen.state["detailWidth"] = .int(LoomSkinHost.token("giftDetailWidth", screen: "stars.gift.nft") ?? 0)
        screen.layers = { [weak self] in self?.makeHostedLayer($0.style.image) }
        screen.images = backdrops
        screen.meta["analytics"] = .string(state.source.screenPresentation.analytics.rawValue)
    }

    public func attach(_ screen: LoomScreenController) { screen.hostModal?.onAppear = { [weak self] _ in self?.refreshHeader() } }

    struct State: Equatable {
        var source: StarGiftNftSource
        var gift: StarGift
        var nextGift: ProfileGiftsContext.State.StarGift?
        var peerMap: [EnginePeer.Id: EnginePeer] = [:]
        var ignoreUpgradeGifts: Set<StarGiftReference> = []
        var transaction: StarsContext.State.Transaction?
        var converted: Bool = false
        var canUpgradeNext: Bool = false
        var author: EnginePeer?
        var purpose: Star_TransactionPurpose?
        var upgradeForm: BotPaymentForm?
        var attributes: [StarGift.UniqueGift.Attribute]
        var savedToProfileOverride: Bool?
        var acceptsOnchainGift = false
        var isBuyingForAnotherPeer = false
        var isConfirmingOnchainSale = false
        var owner: EnginePeer?
        var ownerName: String?
        var isTonOwner: Bool = false
        var accountPeerId: EnginePeer.Id
        var pinnedInfo: GiftPinnedInfo?
        var pinnedOthers = 0
        var droppedInfo = false

        var takeNextUpgradeGift: ProfileGiftsContext.State.StarGift? { canUpgradeNext ? nextGift : nil }

        var weared: Bool {
            guard let unique = gift.unique, case let .starGift(id, _, _, _, _, _, _, _, _)? = owner?.emojiStatus?.content else {
                return false
            }
            return id == unique.id
        }

        var profileVisibility: (reference: StarGiftReference, saved: Bool)? {
            guard case .quickLook = source, let details = purpose?.giftDetails, let reference = details.reference else {
                return nil
            }
            return (reference, savedToProfileOverride ?? details.savedToProfile)
        }

        var isStandaloneOnchainPreview: Bool {
            guard case .quickLook = source, let gift = gift.unique, gift.giftAddress != nil,
                  gift.hostPeerId == nil, case .address = gift.owner else {
                return false
            }
            return true
        }

        var canManage: Bool { purpose?.giftDetails?.reference != nil }

        func craftUsesDemo(_ gift: StarGift.UniqueGift) -> Bool {
            !canManage || gift.owner?.peerId.map { $0 != accountPeerId } == true
        }
        var dropDetailsStars: Int64? { purpose?.giftDetails?.dropOriginalDetailsStars }

        func canBuyOnchainGift(_ gift: StarGift.UniqueGift, context: any AccountContextProtocol) -> Bool {
            !StarGift.UniqueGift.resaleOnlyForStars && gift.isListedOnchain && (!isBuyingForAnotherPeer || gift.flags.contains(.isFixedSale))
                && AppActions.perform(.starsCanManageOnchainGift, context, gift) != true
        }

        var canManageOwner: Bool {
            guard case let .quickLook(peer, _) = source, canManage, let peer = peer ?? owner else { return false }
            return peer._asPeer().groupAccess.canManageGifts || peer.id == accountPeerId
        }

        var headerGiftSender: EnginePeer? {
            guard case .quickLook = source, gift.unique != nil, let details = purpose?.giftDetails,
                  let text = details.text, !text.isEmpty else {
                return nil
            }
            return details.nameHidden ? nil : details.sender
        }

    }

    let context: any AccountContextProtocol
    let toPeerId: EnginePeer.Id
    let giftsContext: ProfileGiftsContext
    weak var resaleContext: ResaleGiftsContext?
    let onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?
    let opensManagedListing: Bool
    let initialGiftSlug: String?
    let avatars: any LoomPeerAvatarSource
    lazy var backdrops = UniqueGiftLoomImages(context: context, fallback: avatars)

    let actionsDisposable = DisposableSet()
    private let wearAction = GiftWearAction()

    private(set) var state: State

    private var started = false
    private var removingOriginalInfo = false
    var observers: [UUID: () -> Void] = [:]
    private let files = LoomStickerFiles()
    private let seed = Int.random(in: 1...0x3fffffff)
    private var modelRev = 0
    private var prefetchedModelIds: Set<Int64> = []

    private weak var screenRef: LoomScreenController?
    private weak var onchainGiftComposer: ModalPresentable?
    private var loadingOnchainGiftRecipient = false
    private var onchainGiftDraft: (slug: String, text: Updated_ChatTextInputState, isPublic: Bool)?
    private var lastAnalyticsScreen: AnalyticsScreen?

    public init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context else { return nil }
        let gift: StarGift, source: StarGiftNftSource
        var purpose: Star_TransactionPurpose? = arguments.native("purpose"), pinnedInfo: GiftPinnedInfo? = arguments.native("pinnedInfo")
        if let profile: ProfileGiftsContext.State.StarGift = arguments.native("profileGift"), let unique = profile.gift.unique, let peer: EnginePeer = arguments.native("peer") {
            (gift, source) = (profile.gift, .quickLook(peer, unique))
            purpose = profileGiftPurpose(profile, sender: profile.fromPeer, refunded: profile.isRefunded)
            pinnedInfo = profile.reference.map { .init(pinnedInfo: profile.pinnedToTop, reference: $0) }
        } else if let value: StarGift = arguments.native("gift"), let origin: StarGiftNftSource = arguments.native("source") ?? value.unique.map({ .quickLook(nil, $0) }) {
            (gift, source) = (value, origin)
        } else {
            return nil
        }
        self.context = context
        let resolvedToPeerId = arguments.peer("toPeerId") ?? context.peerId
        self.toPeerId = resolvedToPeerId
        self.giftsContext = arguments.native("giftsContext") ?? ProfileGiftsContext(account: context.account, peerId: resolvedToPeerId)
        self.resaleContext = arguments.native("resaleContext")
        self.onPurchase = arguments.native("onPurchase")
        self.initialGiftSlug = gift.unique?.slug
        self.opensManagedListing = purpose == nil && gift.unique.map {
            $0.isListedOnchain && AppActions.perform(.starsCanManageOnchainGift, context, $0) == true
        } == true

        var initial = State(
            source: source,
            gift: gift,
            ignoreUpgradeGifts: [],
            transaction: arguments.native("transaction"),
            converted: source.isQuickLook,
            purpose: purpose,
            attributes: source.attributes,
            accountPeerId: context.peerId,
            pinnedInfo: pinnedInfo
        )
        initial.acceptsOnchainGift = arguments.state["acceptsOnchainGift"]?.isTruthy == true
        initial.isBuyingForAnotherPeer = resolvedToPeerId != context.peerId
        self.state = initial


        let fallback = (context as? LoomUIContextProviding)?.loomImages
        self.avatars = LoomPeerAvatars.make(account: context.account, fallback: fallback)
        avatars.inlineEmoji = { [weak context, files] id, size, tint in
            guard let context else { return nil }
            guard let file = files.file(id) else { return LoomAnimatedEmoji.make(id, size: size, tint: tint, context: context) }
            let sticker = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext,
                emoji: .init(fileId: file.fileId.id, file: file, emoji: clown, color: nil), size: size, playPolicy: .loop, textColor: .white)
            return LoomAnimatedEmoji(sticker, respectsLiteMode: false)
        }

        updateAvatarCache()
    }

    deinit {
        close()
    }

    public func close() {
        wearAction.setActive(false)
        actionsDisposable.dispose()
        observers.removeAll()
    }

    private func publish() {
        updateAvatarCache()
        refreshRelated?()
        refreshHeader()
    }

    func refreshHeader() {
        for observer in observers.values { observer() }
    }

    func updateState(_ transform: (inout State) -> Void) {
        let previous = state
        transform(&state)
        if state == previous {
            return
        }
        if state.converted != previous.converted || state.attributes.count != previous.attributes.count || state.gift.unique?.backdrop != previous.gift.unique?.backdrop {
            modelRev += 1
        }
        publish()
    }

    var reference: StarGiftReference? { state.purpose?.giftDetails?.reference }
    var prepaid: Bool { (state.purpose?.giftDetails?.upgradeStars ?? 0) > 0 }
    var active: Bool { wearAction.isActive && !state.isConfirmingOnchainSale }
    var refreshRelated: (() -> Void)?
    var refreshing: MetaDisposable?

    func profile(_ items: ProfileGiftsContext.State?, _ next: ProfileGiftsContext.State.StarGift?) {
        updateState { current in
            current.nextGift = next
            guard let items else { return }
            if let pin = current.pinnedInfo {
                current.pinnedOthers = items.gifts.lazy.filter { $0.pinnedToTop && $0.reference != pin.reference }.count
            }
            if let unique = items.gifts.lazy.compactMap(\.gift.unique).first(where: { $0.slug == self.initialGiftSlug }),
               !opensManagedListing, current.gift.unique?.isMySale != true, case let .quickLook(peer, _) = current.source {
                current.gift = .unique(unique)
                current.source = .quickLook(peer, unique)
                current.attributes = unique.attributes
            }
        }
    }

    func canHost(_ peer: EnginePeer) -> Bool { peer.id == context.peerId || peer._asPeer().groupAccess.canManageGifts }
    var manages: (StarGift.UniqueGift) -> Bool { { [context] in AppActions.perform(.starsCanManageOnchainGift, context, $0) == true } }

    func startIfNeeded() {
        guard !started else { return }
        started = true
        wearAction.setActive(true)
        var initialAppearance = true
        actionsDisposable.add((appearanceSignal |> deliverOnMainQueue).startStrict(next: { [weak self] _ in
            if initialAppearance {
                initialAppearance = false
                return
            }
            self?.publish()
        }))

    }

    private struct PreviewAssets: Encodable {
        struct Colors: Encodable {
            let center, edge, pattern: UInt32
        }
        let seed, revision: Int
        var models: [String] = []
        var colors: [Colors] = []
        var patterns: [String] = []
    }

    private func previewAssets() -> Value {
        var assets = PreviewAssets(seed: seed, revision: modelRev)
        var palette: UniqueGiftColors?
        var patterns: [TelegramMediaFile] = []
        for attribute in state.attributes {
            switch attribute {
            case let .model(_, file, _, _):
                assets.models.append(files.register(file))
                if prefetchedModelIds.insert(file.fileId.id).inserted {
                    _ = freeMediaFileInteractiveFetched(context: context, fileReference: .standalone(media: file)).start()
                }
            case let .pattern(_, file, _):
                patterns.append(file)
            case let .backdrop(_, _, inner, outer, pattern, _, _):
                let colors = UniqueGiftColors(center: inner, edge: outer, pattern: pattern)
                palette = colors
                let shown = UniqueGiftBackgroundContent(colors: colors, pattern: nil).colors
                assets.colors.append(.init(center: shown.center, edge: shown.edge, pattern: shown.pattern))
            case .originalInfo: break
            }
        }
        if let palette {
            for file in patterns {
                _ = backdrops.register(.init(colors: palette, pattern: .file(file)))
                assets.patterns.append(String(file.fileId.id))
            }
        }
        return (try? LoomValueEncoder.encode(assets)) ?? .null
    }

    private func updateAvatarCache() {
        let sender = state.headerGiftSender
        let wearer = state.source.isWearing ? state.source.peer : nil
        avatars.update([state.owner, sender, wearer].compactMap { $0?._asPeer() })
    }

    private func resolveScreen(_ call: LoomCall?) -> LoomScreenController? {
        if let screen = call?.ownerScreen {
            screenRef = screen
            return screen
        }
        return screenRef
    }

    private func resolveWindow(_ call: LoomCall?) -> PlatformWindow {
        if let screen = resolveScreen(call), let win = screen.window {
            return win
        }
        return context.hostWindow
    }

    func notice(_ kind: String, _ value: Value = .null) {
        _ = screenRef?.handle("notice", [.string(kind), value])
    }

    private func closeModal(noMorph: Bool = false) {
        if noMorph, let modal = screenRef?.hostModal?.modal {
            modal.close(animationType: .noMorph)
        } else {
            _ = screenRef?.handle("closeNow")
        }
    }

    func trackMode(_ rawValue: String, call: LoomCall) {
        guard let screen = resolveScreen(call),
              let analytics = AnalyticsScreen(rawValue: rawValue),
              lastAnalyticsScreen != analytics else { return }
        lastAnalyticsScreen = analytics
        if screen.analyticsScreen != analytics {
            screen.analyticsScreen = analytics
            if screen.isLoaded(), screen.view.window != nil {
                Analytics.shared.screens.show(ObjectIdentifier(screen), screen: analytics)
            }
        }
    }

    func dismiss(event: String, call: LoomCall) {
        _ = resolveScreen(call)
        switch state.source {
        case let .previewWear(owner, gift):
            wearAction.reset()
            updateState { current in
                current.source = .quickLook(owner, gift)
                current.converted = true
            }
        default:
            call.send(event, [])
        }
    }

    func openCraftAboutFromCurrent(call: LoomCall) {
        guard let gift = state.gift.unique else { return }
        openCraftAbout(gift: gift, window: resolveWindow(call))
    }

    private func openCraftAbout(gift: StarGift.UniqueGift, window: PlatformWindow) {
        if state.craftUsesDemo(gift) {
            guard gift.craftChancePermille != nil else { return }
            openCraftWindow(gift: gift, pickFirst: false, demo: true, window: window, source: screenRef?.loomView.map { .element("craftMorphSource", in: $0) } ?? .automatic)
            return
        }
        if !gift.canStartCraft(context) {
            notice("craftFirstSlot")
            return
        }
        openCraftWindow(gift: gift, pickFirst: false, window: window)
    }

    private func openCraftWindow(gift: StarGift.UniqueGift, pickFirst: Bool, demo: Bool = false, window: PlatformWindow, source: LoomModalSource = .automatic) {
        let giftsContext = demo && self.giftsContext.peerId != context.peerId
            ? ProfileGiftsContext(account: context.account, peerId: context.peerId)
            : self.giftsContext
        openGiftCraft(context: context, gift: gift, profile: giftsContext, pickFirst: pickFirst, demo: demo, screen: screenRef, window: window, source: source) { [weak self] crafted in
            guard let crafted else { self?.closeModal(); return }
            self?.updateState { current in
                current.source = .craftSuccess(crafted)
                current.gift = .unique(crafted)
                current.attributes = crafted.attributes
            }
        }
    }

    func setOnchainSaleConfirming(_ confirming: Bool) {
        updateState { current in
            current.isConfirmingOnchainSale = confirming
        }
    }

    func refreshed(_ gift: StarGift.UniqueGift?) {
        guard let gift else {
            if screenRef?.window != nil { notice("transactionPending") }
            return
        }
        updateState { current in
            current.gift = .unique(gift)
            current.attributes = gift.attributes
            switch current.source {
            case let .quickLook(peer, _): current.source = .quickLook(peer, gift)
            case let .previewWear(peer, _): current.source = .previewWear(peer, gift)
            default: break
            }
        }
    }

    private func performOnchainGiftAction(_ gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction, relist: Bool = false, window: PlatformWindow) {
        AppActions.perform(.starsPerformOnchainGiftAction, context, (window, gift, action, { releaseHold in
            self.refreshGift(gift, action, releaseHold, { [weak self, weak window] updated in
                guard let self, let window else { return }
                switch action {
                case let .buy(_, recipient, _, _, _), let .buyStarsListing(_, recipient, _, _, _):
                    self.notice("purchase", .bool(recipient != nil && recipient != self.context.peerId))
                    self.closeModal()
                case .list: self.notice("listed")
                case .changePrice: self.notice("priceChanged")
                case .cancel:
                    if relist, self.screenRef?.window != nil {
                        showFragmentGiftPrice(context: self.context, window: window, initialAmount: gift.resell(.ton)?.amount.value) { [weak self, weak window] amount in
                            guard let self, let window else { return }
                            self.performOnchainGiftAction(updated, action: .list(amount: amount), window: window)
                        }
                    } else { self.notice("unlisted") }
                }
            })
        }, { [weak self, weak window] error in
            guard window != nil else { return }
            switch error {
            case .priceChanged, .notForSale, .saleActive, .saleInactive, .notOwner, .itemNotFound:
                self?.refreshGift(gift, nil, nil, nil)
            default: break
            }
        }))
    }

    func showNext(_ next: ProfileGiftsContext.State.StarGift, _ attributes: StarGiftUpgradePreview, _ form: BotPaymentForm?) {
        guard let reference = next.reference, case let .quickLook(peer, _) = state.source, let owner = peer ?? state.owner else { return }
        updateState { current in
            current.gift = next.gift
            current.source = .upgrade(owner, attributes, reference)
            current.attributes = attributes.attributes
            current.purpose = nil
            current.converted = false
            current.upgradeForm = form
            current.canUpgradeNext = false
        }
    }

    func primary(event: String, call: LoomCall) {
        let screen = resolveScreen(call)
        let window = resolveWindow(call)
        guard wearAction.isActive, !state.isConfirmingOnchainSale else { return }
        do {
            let morphSource = LoomModalMorphContext.current
            switch state.source {
            case let .quickLook(_, gift):
                if gift.usesOnchainSale {
                    if !state.canBuyOnchainGift(gift, context: context) {
                        call.send(event, [])
                    } else if let price = gift.resell(.ton)?.amount.value, price > 0 {
                        if toPeerId == context.peerId {
                            performOnchainGiftAction(gift, action: .buy(expectedAmount: price, peerId: nil, hideName: true, text: nil, entities: nil), window: window)
                        } else if onchainGiftComposer == nil, !loadingOnchainGiftRecipient {
                            loadingOnchainGiftRecipient = true
                            _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: toPeerId)) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak screen, weak window] recipient in
                                guard let self else { return }
                                self.loadingOnchainGiftRecipient = false
                                guard let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                guard let recipient else {
                                    self.notice("failed")
                                    return
                                }
                                let draft = self.onchainGiftDraft?.slug == gift.slug ? self.onchainGiftDraft : nil
                                if let composer = giftMessageComposer(gift, context: self.context, text: draft?.text ?? .init(), isPublic: draft?.isPublic ?? false, send: { [weak self, weak screen, weak window] message, isPublic in
                                    guard let self, let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                    self.onchainGiftDraft = (gift.slug, message, isPublic)
                                    let (text, entities) = giftPurchaseMessage(message)
                                    self.performOnchainGiftAction(gift, action: .buy(expectedAmount: price, peerId: recipient.id, hideName: !isPublic, text: text, entities: entities), window: window)
                                }) {
                                    self.onchainGiftComposer = composer
                                    LoomScreens.present(composer, for: window)
                                }
                            })
                        }
                    } else {
                        refreshGift(gift, nil, nil, nil)
                    }
                    return
                }

                if !state.canManage, gift.resell != nil, gift.allowsResaleListing() {
                    GiftResalePurchase.start(context: context, gift: gift, toPeerId: toPeerId, window: window, morphSource: morphSource, giftsContext: giftsContext, resaleContext: resaleContext, disposables: actionsDisposable, call: call, onPurchase: onPurchase, onFinish: {
                        call.send(event, [])
                    })
                } else {
                    call.send(event, [])
                }
            case .preview, .previewWear, .upgrade, .giftUpgrade:
                break
            case let .craftSuccess(crafted):
                openCraftWindow(gift: crafted, pickFirst: true, window: window)
            }
        }
    }

    func applyUpgrade(_ converted: ProfileGiftsContext.State.StarGift, reference: StarGiftReference) {
        updateState { current in
            current.gift = converted.gift
            current.purpose = .starGift(.init(
                gift: converted.gift, convertStars: converted.convertStars, text: converted.text, entities: converted.entities,
                nameHidden: converted.nameHidden, savedToProfile: converted.savedToProfile, converted: true, fromProfile: false,
                upgraded: true, prepaidUpgradeHash: nil, transferStars: converted.transferStars, canExportDate: converted.canExportDate,
                reference: converted.reference, sender: nil, saverId: nil, canTransferDate: converted.canTransferDate,
                canResaleDate: converted.canResaleDate, dropOriginalDetailsStars: converted.dropOriginalDetailsStars,
                canUpgrade: converted.canUpgrade, number: converted.number, isRefunded: false, canCraftAt: converted.canCraftAt,
                craftChancePermille: converted.gift.unique?.craftChancePermille, upgradeStars: nil
            ))
            current.canUpgradeNext = true
            current.converted = true
            current.upgradeForm = nil
            current.ignoreUpgradeGifts.insert(reference)
            if case let .unique(uniqueGift) = converted.gift {
                current.source = .quickLook(nil, uniqueGift)
                current.attributes = uniqueGift.attributes
            }
        }
    }

    func wear(call: LoomCall) {
        let window = resolveWindow(call)
        guard wearAction.isActive, case let .previewWear(peer, gift) = state.source else {
            call.reply(.string("unavailable"))
            return
        }
        guard let owner = state.owner, owner.id == peer.id, state.gift.unique?.id == gift.id else {
            call.fail(.string("failed"))
            return
        }
        let morphSource = LoomModalMorphContext.current
        wearAction.perform(wearSignal(owner, gift), call: call, completion: { [weak self] outcome in
            guard let self else { return }
            switch outcome {
            case .applied:
                self.updateState { current in
                    current.source = .quickLook(peer, gift)
                    current.converted = true
                }
                call.reply(.string("applied"))
            case .failed:
                call.fail(.string("failed"))
            case .premiumRequired:
                call.fail(.string("premiumRequired"))
            case let .boostRequired(channel, stats, myStatus):
                LoomModalMorphContext.withSource(morphSource) {
                    LoomScreens.present("boosts.overview", context: self.context, native: ["peer": channel, "boosts": stats, "myStatus": myStatus as Any, "source": BoostChannelSource.wearStatus], window: window)
                }
                call.reply(.string("boostRequired"))
            }
        })
    }

    func editSale(_ change: Bool, _ call: LoomCall) {
        if let gift = state.gift.unique { performSell(gift, updatePrice: change, window: resolveWindow(call)) }
    }

    func moveToGifts() {
        let uniqueGift = state.gift.unique
        guard !StarGift.UniqueGift.resaleOnlyForStars, let uniqueGift else { return }
        (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.hostWindow, uniqueGift)) ?? nil)?()
    }

    func offer(_ call: LoomCall) {
        let window = resolveWindow(call)
        guard let uniqueGift = state.gift.unique else { return }
        do {
            if !StarGift.UniqueGift.resaleOnlyForStars, AppActions.perform(.starsCanMakeOnchainGiftOffer, context, uniqueGift) == true {
                StarGiftOnchainOfferFundingForm.present(context, window, uniqueGift)
            } else if let peer = state.owner {
                let restrictsTrading = StarGift.UniqueGift.resaleOnlyForStars
                if let controller = LoomScreens.controller(
                    "stars.gift_offer",
                    context: context,
                    state: [
                        "currency": .string(restrictsTrading ? "XTR" : CurrencyAmount.Currency.stars.stringValue),
                        "restrictsTrading": .bool(restrictsTrading),
                        "details": [
                            "giftTitle": .string(uniqueGift.title), "giftNumber": .int(Int(uniqueGift.number)),
                            "peerTitle": .string(peer._asPeer().displayTitle), "compactPeerTitle": .string(peer._asPeer().compactDisplayTitle),
                            "peerId": .string(String(peer.id.toInt64())), "slug": .string(uniqueGift.slug),
                            "minOfferStars": uniqueGift.minOfferStars.map { .int(Int($0)) } ?? .null, "debug": .bool(context.debug),
                        ],
                    ]
                ) {
                    LoomScreens.present(controller, for: window)
                }
            }
        }
    }

    private func showLockedGiftAction(window: PlatformWindow, onDeinit: @escaping () -> Void = {}) {
        let title = L.starGift.actionLockedTitle
        let text = L.starGift.actionLockedText
        if StarGift.UniqueGift.resaleOnlyForStars {
            LoomAppUI.info(text, title: title, for: window) { _ in onDeinit() }
        } else {
            LoomAppUI.ask(text, title: title, ok: L.starGift.actionLockedOpen, for: window) { answer in
                if answer.ok {
                    LinkHooks.openExternalLink(L.starGift.actionLockedURL, false)
                }
                onDeinit()
            }
        }
    }

    func performTransfer(event: String, call: LoomCall) {
        let window = resolveWindow(call)
        let inherited = screenRef?.analyticsContext
        let captured = { [context] in
            Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: inherited ?? Analytics.shared.unresolvedContext())
        }
        if let gift = state.gift.unique, gift.hostPeerId != nil, gift.giftAddress != nil {
            let lockedPresentation = captured().beginPresentation()
            showLockedGiftAction(window: window, onDeinit: { lockedPresentation.end() })
            return
        }

        let details = state.purpose?.giftDetails
        if let canTransferDate = details?.canTransferDate, canTransferDate > context.timestamp {
            let unavailablePresentation = captured().beginPresentation()
            LoomAppUI.info(L.gift.transferUnavailableText(stringForFullDate(timestamp: canTransferDate)), title: L.gift.transferUnavailableTitle, for: window) { _ in unavailablePresentation.end() }
            return
        }

        guard let reference = details?.reference, let unique = state.gift.unique else { return }
        presentGiftTransfer(
            context: context, window: window, analyticsPeerId: context.peerId, inherited: inherited,
            gift: unique, reference: reference, giftsContext: giftsContext,
            canExportDate: details?.canExportDate, transferStars: details?.transferStars,
            transfer: { [giftsContext] in giftsContext.transferStarGift(prepaid: $0, reference: reference, peerId: $1) },
            transferred: { [weak self] in
                if !event.isEmpty {
                    call.send(event, [])
                } else {
                    self?.closeModal()
                }
            }
        )
    }

    private func performSell(_ gift: StarGift.UniqueGift, updatePrice: Bool, window: PlatformWindow) {
        if gift.usesOnchainSale {
            guard !state.isConfirmingOnchainSale, !StarGift.UniqueGift.resaleOnlyForStars else { return }
            guard AppActions.perform(.starsCanManageOnchainGift, context, gift) == true else {
                showLockedGiftAction(window: window)
                return
            }
            if gift.isListedOnchain {
                if gift.canChangeOnchainSalePrice, updatePrice {
                    let title = L.starGift.nftControllerChangePrice
                    showFragmentGiftPrice(context: context, window: window, initialAmount: gift.resell(.ton)?.amount.value, title: title, isChangingPrice: true) { [weak self, weak window] amount in
                        guard let self, let window, amount != gift.resell(.ton)?.amount.value else { return }
                        self.performOnchainGiftAction(gift, action: .changePrice(amount: amount), window: window)
                    }
                } else {
                    performOnchainGiftAction(gift, action: .cancel, relist: updatePrice, window: window)
                }
            } else {
                let title = L.starGift.nftControllerListOnBlockchain
                showFragmentGiftPrice(context: context, window: window, initialAmount: nil, title: title) { [weak self, weak window] amount in
                    guard let self, let window else { return }
                    self.performOnchainGiftAction(gift, action: .list(amount: amount), window: window)
                }
            }
            return
        }

        if AppActions.perform(.starsCanManageOnchainGift, context, gift) == true {
            if gift.resell != nil, !updatePrice {
                screenRef?.handle("confirmUnlist")
            } else if let controller = LoomScreens.modal("stars.gift.sell", context: context, native: ["request": GiftSaleRequest(gift: gift, reference: .slug(slug: gift.slug), profile: nil, refresh: { [weak self, weak window] in
                if window != nil { self?.refreshGift(gift, nil, nil, nil) }
            }, confirmation: nil)]) {
                LoomScreens.present(controller, for: window)
            }
            return
        }

        guard state.canManage else { return }
        if let unique = state.gift.unique, unique.hostPeerId != nil, unique.giftAddress != nil {
            showLockedGiftAction(window: window)
            return
        }

        if let details = state.purpose?.giftDetails {
            let reference = details.reference
            let canResaleDate = details.canResaleDate
            if gift.resellStars(context) != nil, !updatePrice, reference != nil {
                screenRef?.handle("confirmUnlist")
            } else if let reference {
                if let canResaleDate, canResaleDate > context.timestamp {
                    notice("resaleUnavailable", .int(Int(canResaleDate)))
                    return
                }
                let giftsContext = self.giftsContext
                let confirmation: ((CurrencyAmount) -> ModalAlertData)? = updatePrice ? nil : { [context] value in
                    ModalAlertData(
                        title: nil,
                        info: L.gift.sellConfirmText(gift.title, value.fullyFormatted),
                        description: nil,
                        ok: L.gift.sellConfirmTitle,
                        options: [],
                        mode: .confirm(text: L.modal.cancel, isThird: false),
                        header: TransferUniqueGiftHeader.header(gift: gift, toPeer: .init(context.myPeer!), context: context, transferType: .sell),
                        footer: makeStarGiftAttributesFooter(gift: gift)
                    )
                }
                if let controller = LoomScreens.modal("stars.gift.sell", context: context, state: ["notice": .string(updatePrice ? "priceUpdated" : "listed")], native: ["request": GiftSaleRequest(gift: gift, reference: reference, profile: giftsContext, refresh: {}, confirmation: confirmation)]) {
                    LoomScreens.present(controller, for: window)
                }
            }
        }
    }

    func toggleWear(_ gift: StarGift.UniqueGift) {
        wearAction.reset()
        let weared = state.weared
        let owner = state.owner
        if weared, let owner, let file = gift.file {
            context.sayIfRefused(context.reactions.setStatus(file, peer: owner._asPeer(), timestamp: context.timestamp, timeout: nil, fromRect: nil, starGift: gift))
        } else if let owner {
            updateState { current in
                switch current.source {
                case .previewWear:
                    current.source = .quickLook(owner, gift)
                    current.converted = true
                default:
                    if current.weared {
                        current.source = .quickLook(owner, gift)
                        current.converted = true
                    } else {
                        current.source = .previewWear(owner, gift)
                        current.converted = false
                    }
                }
            }
        }
    }

    func theme(_ event: String, _ call: LoomCall) {
        guard let gift = state.gift.unique else { return }
        let window = resolveWindow(call)
        _ = LoomPeerPicker.present(window: context.window, context: context, title: L.selectPeers.titleSelectChat, limit: 1, confirmation: { [context, weak window] peerIds in
            if gift.themePeerId == peerIds.first {
                return .single(true)
            } else if let themePeerId = gift.themePeerId {
                return context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: themePeerId))
                |> deliverOnMainQueue
                |> mapToSignal { [weak window] peer in
                    guard let peer, let window else { return .single(false) }
                    return LoomAppUI.confirmed(
                        L.chatTheme.uniqueGiftReplaceConfirm(peer._asPeer().displayTitle),
                        title: nil,
                        ok: L.modal.yes,
                        header: TransferUniqueGiftHeader.header(gift: gift, toPeer: peer, context: context, transferType: .resetTheme),
                        for: window
                    )
                }
            } else {
                return .single(true)
            }
        }).start(next: { [weak self] peerIds in
            guard let self, let peerId = peerIds.first else { return }
            let signal = context.engine.themes.setChatTheme(peerId: peerId, chatTheme: .gift(.unique(gift), [])) |> deliverOnMainQueue
            self.actionsDisposable.add(signal.start(completed: { [weak self] in
                guard let self else { return }
                if !event.isEmpty {
                    call.send(event, [])
                } else {
                    self.closeModal()
                }
                self.context.pushChat(peerId)
            }))
        })
    }

    func showModels(sectionName: String, call: LoomCall) {
        let window = resolveWindow(call)
        let gift = state.gift
        let rarity = gift.unique?.attributes.first(where: { $0.attributeType == .model })?.rarity
        var onlyCraftedModels = true
        if case .permille = rarity {
            onlyCraftedModels = false
        }
        LoomScreens.present("stars.gift_model_builder", context: context, state: ["sectionName": .string(sectionName), "onlyCrafted": .bool(onlyCraftedModels)], native: ["gift": gift], window: window)
    }

    func showValue(_ event: String, _ call: LoomCall) {
        guard let unique = state.gift.unique else { return call.send(event, []) }
        let window = resolveWindow(call), morph = LoomModalMorphContext.current, payments = context.engine.payments
        let source = combineLatest(payments.cachedStarGifts() |> take(1), payments.getUniqueStarGiftValueInfo(slug: unique.slug))
        _ = (source |> take(1) |> deliverOnMainQueue).startStandalone(next: { [context, weak window] gifts, value in
            guard let value, let gift = gifts?.lazy.compactMap(\.generic).first(where: { $0.id == unique.giftId }), let window,
                  let controller = LoomScreens.modal("stars.nft_value", context: context, native: ["gift": gift, "uniqueGift": unique, "valueInfo": value]) else { return }
            _ = LoomModalMorphContext.withSource(morph) { LoomScreens.present(controller, for: window) }
        }, completed: { call.send(event, []) })
    }

    private func openPeer(_ peer: EnginePeer, toChat: Bool) {
        closeModal(noMorph: true)
        if toChat {
            context.pushChat(peer.id)
        } else {
            context.openProfile(peer.id)
        }
    }

    func openSender(call: LoomCall) {
        _ = resolveScreen(call)
        if let sender = state.headerGiftSender {
            openPeer(sender, toChat: false)
        }
    }

    func authorMenu(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ call: LoomCall) {
        guard let screen = resolveScreen(call) else { return }
        let avatar = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer) ?? nil
        screen.loomView?.showMenu(giftAuthorMenuItems(title: peer._asPeer().displayTitle, username: peer.addressName, about: about, avatar: avatar) { [weak self] in
            self?.openPeer(peer, toChat: true)
        })
    }

    func openTablePeer(target: String, call: LoomCall) {
        _ = resolveScreen(call)
        if target == "owner", let owner = state.owner {
            openPeer(owner, toChat: false)
        } else if target.hasPrefix("peer:"), let raw = Int64(target.dropFirst(5)), let peer = state.peerMap[EnginePeer.Id(raw)] {
            openPeer(peer, toChat: false)
        }
    }

    func deleteOriginalInfo(_ details: Value, call: LoomCall) {
        guard !removingOriginalInfo, let price = state.dropDetailsStars, let reference else { return }
        let window = resolveWindow(call)
        do {
            let data = ModalAlertData(
                title: L.starGift.removeDescriptionTitle,
                info: L.starGift.removeDescriptionInfo,
                description: nil,
                ok: L.starGift.removeDescriptionConfirm(L.star.listItemCount(Int(price))),
                options: [],
                mode: .confirm(text: L.modal.cancel, isThird: false),
                footer: .init(id: "footer", loom: .init(source: .bundled(id: "stars.gift.remove_original_details_footer", bundle: .module), state: ["info": details], account: context))
            )
            showModalAlert(for: window, data: data, completion: { [weak self, weak window] _ in
                guard let self, window != nil, !self.removingOriginalInfo else { return }
                self.removingOriginalInfo = true
                _ = starGiftOriginalDetailsRemovalOutcome(self.context.engine.payments.dropStarGiftOriginalDetails(reference: reference)).startStandalone(next: { [weak self] removed in
                    guard let self else { return }
                    self.removingOriginalInfo = false
                    guard removed else {
                        self.notice("failed")
                        return
                    }
                    self.updateState { current in
                        current.droppedInfo = true
                    }
                    self.notice("originalInfoDeleted")
                })
            })
        }
    }

    var hasGiftPurpose: Bool {
        if case .starGift = state.purpose { return true }
        return false
    }

    var upgradePreview: StarGiftUpgradePreview? {
        if case let .upgrade(_, preview, _) = state.source { return preview }
        return nil
    }
    var headerAssets: LoomRecord {
        let backdrop = state.gift.unique?.backdrop
        let tint = state.isStandaloneOnchainPreview ? backdrop?.last : backdrop?.first
        var assets: LoomRecord = ["assets": previewAssets(), "glassTint": .string(tint.map(StarGiftLoomFormat.hex) ?? ""),
            "craftGlassTint": .string(backdrop?.first.map(StarGiftLoomFormat.hex) ?? ""),
            "tintLightness": .double(Double(tint?.sRGB.lightness ?? 1)),
            "backdropLightness": backdrop?.first.map { .double(Double($0.lightness)) } ?? .null]
        if let generic = state.gift.generic, generic.upgradeVariantsCount != nil, upgradePreview != nil {
            assets["variants"] = ["emoji": .string(files.register(generic.file))]
        }
        if case let .giftUpgrade(peer, _, _) = state.source { assets["infoPeerName"] = .string(peer._asPeer().compactDisplayTitle) }
        return assets
    }

    func makeHostedLayer(_ name: String) -> LoomHostedLayer? {
        if let file = files.file(name) {
            return GiftStickerHost(account: context.account, file: file, playPolicy: .loop)
        }
        if name.hasPrefix("starGiftNft:status:"), let raw = Int64(name.dropFirst(19)), let peer = avatars.peer(EnginePeer.Id(raw)) {
            return LoomEmojiStatusLayer(peer: peer, account: context.account, context: context, isBig: false, selected: false)
        }
        return nil
    }
}
