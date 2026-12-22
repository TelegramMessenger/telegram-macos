import Foundation; import FeatureNavigation
import LoomAppKit; import Colors
import UniqueGiftBackground
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramContext
import InlineStickerLayer
import TelegramUtils
import InputDataUI
import TelegramMedia
import FoundationUtils
import InputView
import InputTextView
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

func starGiftOriginalDetailsRemovalOutcome(_ removal: Signal<Never, DropStarGiftOriginalDetailsError>) -> Signal<Bool, NoError> {
    return (removal
    |> map { _ -> Bool in }
    |> then(.single(true))
    |> `catch` { _ -> Signal<Bool, NoError> in
        return .single(false)
    }
    |> deliverOnMainQueue)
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

public final class GiftPresentation {
    static func make(
        context: any AccountContextProtocol,
        gift: StarGift,
        source: StarGiftNftSource,
        transaction: StarsContext.State.Transaction? = nil,
        purpose: Star_TransactionPurpose? = nil,
        giftsContext: ProfileGiftsContext? = nil,
        resaleContext: ResaleGiftsContext? = nil,
        pinnedInfo: GiftPinnedInfo? = nil,
        toPeerId: PeerId? = nil,
        acceptsOnchainGift: Bool = false,
        onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)? = nil
    ) -> LoomScreenConfiguration {
        let session = GiftPresentation(
            context: context,
            gift: gift,
            source: source,
            transaction: transaction,
            purpose: purpose,
            giftsContext: giftsContext,
            resaleContext: resaleContext,
            pinnedInfo: pinnedInfo,
            toPeerId: toPeerId,
            acceptsOnchainGift: acceptsOnchainGift,
            onPurchase: onPurchase
        )
        return LoomScreenConfiguration(
            state: ["detailWidth": .int(LoomSkinHost.token("giftDetailWidth", screen: "stars.gift.nft") ?? 0)],
            layers: { session.makeHostedLayer($0.style.image) },
            images: session.backdrops,
            meta: ["analytics": .string(source.screenPresentation.analytics.rawValue)],
            onClose: { session.teardown() },
            configure: { controller in
                guard let modal = controller as? LoomScreenModal else { return }
                _ = modal.screen.hostObject("giftDetails") { session }
                modal.onAppear = { _ in session.refreshHeader() }
            }
        )
    }

    private struct State: Equatable {
        var source: StarGiftNftSource
        var gift: StarGift
        var nextGift: ProfileGiftsContext.State.StarGift?
        var peerMap: [PeerId: EnginePeer] = [:]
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
        var accountPeerId: PeerId
        var pinnedInfo: GiftPinnedInfo?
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
            !StarsHooks.shared.restrictGiftResaleToStars && gift.isListedOnchain && (!isBuyingForAnotherPeer || gift.flags.contains(.isFixedSale))
                && AppActions.perform(.starsCanManageOnchainGift, context, gift) != true
        }

        var canManageOwner: Bool {
            guard case let .quickLook(peer, _) = source, canManage, let peer = peer ?? owner else { return false }
            return peer._asPeer().groupAccess.canManageGifts || peer.id == accountPeerId
        }

        var headerGiftMessage: (text: String, entities: [MessageTextEntity]?, sender: EnginePeer?)? {
            guard case .quickLook = source, gift.unique != nil, let details = purpose?.giftDetails,
                  let text = details.text, !text.isEmpty else {
                return nil
            }
            if details.nameHidden {
                return (text, details.entities, nil)
            }
            return details.sender.map { (text, details.entities, $0) }
        }

    }

    let context: any AccountContextProtocol
    public let toPeerId: PeerId
    public var checkout: GiftCheckout?
    public let giftsContext: ProfileGiftsContext
    weak var resaleContext: ResaleGiftsContext?
    let onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?
    let opensManagedListing: Bool
    public let initialGiftSlug: String?
    let avatars: any LoomPeerAvatarSource
    lazy var backdrops = UniqueGiftLoomImages(context: context, fallback: avatars)

    public let actionsDisposable = DisposableSet()
    private let wearAction = GiftWearAction()

    private var state: State

    private var started = false
    private var removingOriginalInfo = false
    private var observers: [UUID: () -> Void] = [:]
    private let files = LoomStickerFiles()
    private let seed = Int.random(in: 1...0x3fffffff)
    private var modelRev = 0
    private var prefetchedModelIds: Set<Int64> = []

    private weak var screenRef: LoomScreenController?
    private weak var onchainGiftComposer: ModalPresentable?
    private var loadingOnchainGiftRecipient = false
    private var onchainGiftDraft: (slug: String, text: Updated_ChatTextInputState, isPublic: Bool)?
    private var lastAnalyticsScreen: AnalyticsScreen?

    init(
        context: any AccountContextProtocol,
        gift: StarGift,
        source: StarGiftNftSource,
        transaction: StarsContext.State.Transaction?,
        purpose: Star_TransactionPurpose?,
        giftsContext: ProfileGiftsContext?,
        resaleContext: ResaleGiftsContext?,
        pinnedInfo: GiftPinnedInfo?,
        toPeerId: PeerId?,
        acceptsOnchainGift: Bool,
        onPurchase: ((ProfileGiftsContext.State.StarGift) -> Void)?
    ) {
        self.context = context
        let resolvedToPeerId = toPeerId ?? context.peerId
        self.toPeerId = resolvedToPeerId
        self.giftsContext = giftsContext ?? ProfileGiftsContext(account: context.account, peerId: resolvedToPeerId)
        self.resaleContext = resaleContext
        self.onPurchase = onPurchase
        self.initialGiftSlug = gift.unique?.slug
        self.opensManagedListing = purpose == nil && gift.unique.map {
            $0.isListedOnchain && AppActions.perform(.starsCanManageOnchainGift, context, $0) == true
        } == true

        var initial = State(
            source: source,
            gift: gift,
            ignoreUpgradeGifts: [],
            transaction: transaction,
            converted: source.isQuickLook,
            purpose: purpose,
            attributes: source.attributes,
            accountPeerId: context.peerId,
            pinnedInfo: pinnedInfo
        )
        initial.acceptsOnchainGift = acceptsOnchainGift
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
        teardown()
    }

    func teardown() {
        wearAction.setActive(false)
        actionsDisposable.dispose()
        observers.removeAll()
    }

    public func addObserver(_ observer: @escaping () -> Void) -> UUID {
        let id = UUID()
        observers[id] = observer
        return id
    }

    public func removeObserver(_ id: UUID) {
        observers[id] = nil
    }

    private func publish() {
        updateAvatarCache()
        refreshRelated?()
        refreshHeader()
    }

    func refreshHeader() {
        for observer in observers.values { observer() }
    }

    private func updateState(_ transform: (inout State) -> Void) {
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

    public var gift: StarGift { state.gift }
    public var reference: StarGiftReference? { state.purpose?.giftDetails?.reference }
    public var upgradeReference: StarGiftReference? {
        if case let .upgrade(_, _, ref) = state.source { return ref }
        return nil
    }
    public var prepaid: Bool { (state.purpose?.giftDetails?.upgradeStars ?? 0) > 0 }
    public var formId: Int64? { prepaid ? nil : state.upgradeForm?.id }
    public var prepaidInvoice: BotPaymentInvoiceSource? {
        if case let .giftUpgrade(peer, _, hash) = state.source { return .starGiftPrepaidUpgrade(peerId: peer.id, hash: hash) }
        return nil
    }
    public var active: Bool { wearAction.isActive && !state.isConfirmingOnchainSale }
    public var visibility: (StarGiftReference, Bool)? {
        guard !state.acceptsOnchainGift, let item = state.profileVisibility else { return nil }
        return (item.reference, item.saved)
    }
    public var pin: (StarGiftReference, Bool)? { state.pinnedInfo.map { ($0.reference, $0.pinnedInfo) } }
    public var next: ProfileGiftsContext.State.StarGift? {
        guard active, state.canManageOwner else { return nil }
        return state.takeNextUpgradeGift
    }
    public var excluded: Set<StarGiftReference> { state.ignoreUpgradeGifts }
    public var refreshRelated: (() -> Void)?
    public var refreshGift: ((StarGift.UniqueGift, StarGiftOnchainSaleAction?, (() -> Void)?, ((StarGift.UniqueGift) -> Void)?) -> Void)?
    public var resale: ResaleGiftsContext? { resaleContext }

    public func profile(_ unique: StarGift.UniqueGift?, _ next: ProfileGiftsContext.State.StarGift?) {
        updateState { current in
            current.nextGift = next
            if let unique, !opensManagedListing, current.gift.unique?.isMySale != true, case let .quickLook(peer, _) = current.source {
                current.gift = .unique(unique)
                current.source = .quickLook(peer, unique)
                current.attributes = unique.attributes
            }
        }
    }

    public func owner(_ peer: EnginePeer?, name: String?, ton: Bool) {
        updateState { $0.owner = peer; $0.ownerName = name; $0.isTonOwner = ton }
    }

    public func parties(_ peers: [EnginePeer]) {
        updateState { current in
            for peer in peers { current.peerMap[peer.id] = peer }
        }
    }

    public func canHost(_ peer: EnginePeer) -> Bool { peer.id == context.peerId || peer._asPeer().groupAccess.canManageGifts }
    public var manages: (StarGift.UniqueGift) -> Bool { { [context] in AppActions.perform(.starsCanManageOnchainGift, context, $0) == true } }
    public func setAuthor(_ peer: EnginePeer?) { updateState { $0.author = peer } }
    public func setForm(_ form: BotPaymentForm) { updateState { $0.upgradeForm = form } }
    public func setSaved(_ value: Bool) { updateState { $0.savedToProfileOverride = value } }
    public func setPin(_ reference: StarGiftReference, _ value: Bool) { updateState { $0.pinnedInfo = .init(pinnedInfo: value, reference: reference) } }

    public func startIfNeeded() {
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
        let sender = state.headerGiftMessage?.sender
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

    private func resolveWindow(_ call: LoomCall?) -> Window {
        if let screen = resolveScreen(call), let win = screen.window {
            return win
        }
        return context.window
    }

    private func notice(_ kind: String, _ value: Value = .null) {
        _ = screenRef?.handle("notice", [.string(kind), value])
    }

    private func closeModal(noMorph: Bool = false) {
        if noMorph, let modal = screenRef?.hostModal?.modal {
            modal.close(animationType: .noMorph)
        } else {
            _ = screenRef?.handle("closeNow")
        }
    }

    public func trackMode(_ rawValue: String, call: LoomCall) {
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

    public func dismiss(event: String, call: LoomCall) {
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

    public func openCraftAboutFromCurrent(call: LoomCall) {
        guard let gift = state.gift.unique else { return }
        openCraftAbout(gift: gift, window: resolveWindow(call))
    }

    private func openCraftAbout(gift: StarGift.UniqueGift, window: Window) {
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

    private func openCraftWindow(gift: StarGift.UniqueGift, pickFirst: Bool, demo: Bool = false, window: Window, source: LoomModalSource = .automatic) {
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

    private func setOnchainSaleConfirming(_ confirming: Bool) {
        updateState { current in
            current.isConfirmingOnchainSale = confirming
        }
    }

    public func refreshed(_ gift: StarGift.UniqueGift?) {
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

    private func performOnchainGiftAction(_ gift: StarGift.UniqueGift, action: StarGiftOnchainSaleAction, relist: Bool = false, window: Window) {
        AppActions.perform(.starsPerformOnchainGiftAction, context, (window, gift, action, { releaseHold in
            self.refreshGift?(gift, action, releaseHold, { [weak self, weak window] updated in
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
                self?.refreshGift?(gift, nil, nil, nil)
            default: break
            }
        }))
    }

    public func showNext(_ next: ProfileGiftsContext.State.StarGift, _ attributes: StarGiftUpgradePreview, _ form: BotPaymentForm?) {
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

    public func setAccepting(_ value: Bool) { setOnchainSaleConfirming(value) }
    public func acceptanceFailed() { notice("failed") }

    public func primary(event: String, call: LoomCall) {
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
                            guard let lookup = checkout?.peer else { return }
                            _ = (lookup(toPeerId) |> deliverOnMainQueue).startStandalone(next: { [weak self, weak screen, weak window] recipient in
                                guard let self else { return }
                                self.loadingOnchainGiftRecipient = false
                                guard let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                guard let recipient else {
                                    self.notice("failed")
                                    return
                                }
                                let draft = self.onchainGiftDraft?.slug == gift.slug ? self.onchainGiftDraft : nil
                                if let composer = LoomScreens.modal("stars.gift.add_message", context: self.context, state: ["isPublic": .bool(draft?.isPublic ?? false)], native: ["gift": gift, "initialText": draft?.text ?? Updated_ChatTextInputState(), "send": { [weak self, weak screen, weak window] (message: Updated_ChatTextInputState, isPublic: Bool) in
                                    guard let self, let screen, screen.isLoaded(), screen.view.window != nil, self.wearAction.isActive, let window else { return }
                                    self.onchainGiftDraft = (gift.slug, message, isPublic)
                                    let (text, entities) = giftPurchaseMessage(message)
                                    self.performOnchainGiftAction(gift, action: .buy(expectedAmount: price, peerId: recipient.id, hideName: !isPublic, text: text, entities: entities), window: window)
                                }]) {
                                    self.onchainGiftComposer = composer
                                    LoomScreens.present(composer, for: window)
                                }
                            })
                        }
                    } else {
                        refreshGift?(gift, nil, nil, nil)
                    }
                    return
                }

                if !state.canManage, gift.resell != nil, StarsHooks.shared.allowsGiftResaleListing(gift) {
                    guard let checkout else { return }
                    GiftResalePurchase.start(checkout, context: context, gift: gift, toPeerId: toPeerId, window: window, morphSource: morphSource, giftsContext: giftsContext, resaleContext: resaleContext, disposables: actionsDisposable, call: call, onPurchase: onPurchase, onFinish: {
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

    public func prepaidDone() {
        if case let .giftUpgrade(peer, _, _) = state.source { AppActions.perform(.starsOpenChat, context, (peer.id, nil)) }
    }

    public func applyUpgrade(_ converted: ProfileGiftsContext.State.StarGift, reference: StarGiftReference) {
        updateState { current in
            current.gift = converted.gift
            current.purpose = .starGift(
                gift: converted.gift, convertStars: converted.convertStars, text: converted.text, entities: converted.entities,
                nameHidden: converted.nameHidden, savedToProfile: converted.savedToProfile, converted: true, fromProfile: false,
                upgraded: true, prepaidUpgradeHash: nil, transferStars: converted.transferStars, canExportDate: converted.canExportDate,
                reference: converted.reference, sender: nil, saverId: nil, canTransferDate: converted.canTransferDate,
                canResaleDate: converted.canResaleDate, dropOriginalDetailsStars: converted.dropOriginalDetailsStars,
                canUpgrade: converted.canUpgrade, number: converted.number, isRefunded: false, canCraftAt: converted.canCraftAt,
                craftChancePermille: converted.gift.unique?.craftChancePermille, upgradeStars: nil
            )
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

    public var premium: Bool { context.isPremium }
    public var requiredBoost: Int { Int(context.appConfiguration.getExactInt32Value("channel_emoji_status_level_min", orElse: 8)) }
    public func wear(call: LoomCall, apply: (EnginePeer, StarGift.UniqueGift) -> Signal<(String, TelegramChannel?, ChannelBoostStatus?, MyBoostStatus?), NoError>) {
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
        let signal = apply(owner, gift) |> map { status, channel, stats, mine -> GiftWearAction.Outcome in
            if let channel, let stats { return .boostRequired(channel, stats, mine) }
            return status == "applied" ? .applied : status == "premiumRequired" ? .premiumRequired : .failed
        }
        wearAction.perform(signal, call: call, completion: { [weak self] outcome in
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

    public func previewWear() {
        if let gift = state.gift.unique { toggleWear(gift) }
    }

    public func editSale(_ change: Bool, _ call: LoomCall) {
        if let gift = state.gift.unique { performSell(gift, updatePrice: change, window: resolveWindow(call)) }
    }

    public func moveToGifts() {
        let uniqueGift = state.gift.unique
        guard !StarsHooks.shared.restrictGiftResaleToStars, let uniqueGift else { return }
        (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.window, uniqueGift)) ?? nil)?()
    }

    public func offer(_ call: LoomCall) {
        let window = resolveWindow(call)
        guard let uniqueGift = state.gift.unique else { return }
        do {
            if !StarsHooks.shared.restrictGiftResaleToStars, AppActions.perform(.starsCanMakeOnchainGiftOffer, context, uniqueGift) == true {
                StarGiftOnchainOfferFundingForm.present(context, window, uniqueGift)
            } else if let peer = state.owner {
                let restrictsTrading = StarsHooks.shared.restrictGiftResaleToStars
                if let controller = LoomScreens.controller(
                    "stars.gift_offer",
                    context: context,
                    state: [
                        "currency": .string(restrictsTrading ? "XTR" : CurrencyAmount.Currency.stars.stringValue),
                        "restrictsTrading": .bool(restrictsTrading),
                    ],
                    native: [
                        "peer": peer,
                        "gift": uniqueGift,
                    ]
                ) {
                    LoomScreens.present(controller, for: window)
                }
            }
        }
    }

    private func showLockedGiftAction(window: Window, onDeinit: @escaping () -> Void = {}) {
        let title = L.starGift.actionLockedTitle
        let text = L.starGift.actionLockedText
        if StarsHooks.shared.restrictGiftResaleToStars {
            LoomAppUI.info(text, title: title, for: window) { _ in onDeinit() }
        } else {
            LoomAppUI.ask(text, title: title, ok: L.starGift.actionLockedOpen, for: window) { answer in
                if answer.ok {
                    LinkHooks.shared.openExternalLink(L.starGift.actionLockedURL, false)
                }
                onDeinit()
            }
        }
    }

    public func performTransfer(event: String, call: LoomCall, send: @escaping (Bool, PeerId) -> Signal<Never, TransferStarGiftError>?) {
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
            transfer: send,
            transferred: { [weak self] in
                if !event.isEmpty {
                    call.send(event, [])
                } else {
                    self?.closeModal()
                }
            }
        )
    }

    private func performSell(_ gift: StarGift.UniqueGift, updatePrice: Bool, window: Window) {
        if gift.usesOnchainSale {
            guard !state.isConfirmingOnchainSale, !StarsHooks.shared.restrictGiftResaleToStars else { return }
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
            } else if let controller = LoomScreens.modal("stars.gift.sell", context: context, native: ["gift": gift, "reference": StarGiftReference.slug(slug: gift.slug) as Any, "refresh": { [weak self, weak window] in
                if window != nil { self?.refreshGift?(gift, nil, nil, nil) }
            }]) {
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
                if let controller = LoomScreens.modal("stars.gift.sell", context: context, state: ["notice": .string(updatePrice ? "priceUpdated" : "listed")], native: ["gift": gift, "reference": reference as Any, "profile": giftsContext as Any, "confirmation": confirmation as Any]) {
                    LoomScreens.present(controller, for: window)
                }
            }
        }
    }

    private func toggleWear(_ gift: StarGift.UniqueGift) {
        wearAction.reset()
        let weared = state.weared
        let owner = state.owner
        if weared, let owner, let file = gift.file {
            context.reactions.setStatus(file, peer: owner._asPeer(), timestamp: context.timestamp, timeout: nil, fromRect: nil, starGift: gift)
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

    public func theme(_ event: String, _ call: LoomCall, apply: @escaping (PeerId, StarGift.UniqueGift) -> Signal<Void, NoError>) {
        guard let gift = state.gift.unique, let lookup = checkout?.peer else { return }
        let window = resolveWindow(call)
        _ = (AppActions.perform(.starsSelectContact, context, (window, L.selectPeers.titleSelectChat, { [context, weak window] peerIds in
            if gift.themePeerId == peerIds.first {
                return .single(true)
            } else if let themePeerId = gift.themePeerId {
                return lookup(themePeerId)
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
        })) ?? .single([])).start(next: { [weak self] peerIds in
            guard let self, let peerId = peerIds.first else { return }
            let signal = apply(peerId, gift) |> deliverOnMainQueue
            self.actionsDisposable.add(signal.start(completed: { [weak self] in
                guard let self else { return }
                if !event.isEmpty {
                    call.send(event, [])
                } else {
                    self.closeModal()
                }
                AppActions.perform(.starsOpenChat, self.context, (peerId, nil))
            }))
        })
    }

    public func showModels(sectionName: String, call: LoomCall) {
        let window = resolveWindow(call)
        let gift = state.gift
        let rarity = gift.unique?.attributes.first(where: { $0.attributeType == .model })?.rarity
        var onlyCraftedModels = true
        if case .permille = rarity {
            onlyCraftedModels = false
        }
        LoomScreens.present("stars.gift_model_builder", context: context, state: ["sectionName": .string(sectionName), "onlyCrafted": .bool(onlyCraftedModels)], native: ["gift": gift], window: window)
    }

    public func presentValue(_ call: LoomCall) -> (StarGift.Gift, StarGift.UniqueGift.ValueInfo) -> Void {
        let window = resolveWindow(call), morph = LoomModalMorphContext.current
        let unique = state.gift.unique
        return { [context, weak window] gift, value in
            if let window, let unique, let controller = LoomScreens.modal("stars.nft_value", context: context, native: [
                "gift": gift, "uniqueGift": unique, "valueInfo": value
            ]) {
                _ = LoomModalMorphContext.withSource(morph) { LoomScreens.present(controller, for: window) }
            }
        }
    }

    private func openPeer(_ peer: EnginePeer, toChat: Bool) {
        closeModal(noMorph: true)
        if toChat {
            AppActions.perform(.starsOpenChat, context, (peer.id, nil))
        } else {
            AppActions.perform(.starsOpenPeerInfo, context, peer.id)
        }
    }

    public func openSender(call: LoomCall) {
        _ = resolveScreen(call)
        if let sender = state.headerGiftMessage?.sender {
            openPeer(sender, toChat: false)
        }
    }

    public func authorMenu(_ peer: EnginePeer, _ about: EnginePeerCachedInfoItem<String?>, _ call: LoomCall) {
        guard let screen = resolveScreen(call) else { return }
        let avatar = AppActions.perform(.featureMakeGroupCallAvatarMenuItem, context, peer._asPeer()) ?? nil
        screen.showMenu(giftAuthorMenuItems(title: peer._asPeer().displayTitle, username: peer.addressName, about: about, avatar: avatar) { [weak self] in
            self?.openPeer(peer, toChat: true)
        })
    }

    public func openTablePeer(target: String, call: LoomCall) {
        _ = resolveScreen(call)
        if target == "owner", let owner = state.owner {
            openPeer(owner, toChat: false)
        } else if target.hasPrefix("peer:"), let raw = Int64(target.dropFirst(5)), let peer = state.peerMap[PeerId(raw)] {
            openPeer(peer, toChat: false)
        }
    }

    public func deleteOriginalInfo(_ details: Value, call: LoomCall, remove: @escaping (StarGiftReference) -> Signal<Never, DropStarGiftOriginalDetailsError>) {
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
                footer: StarGiftOriginalDetailsFooter.footer(context: self.context, details: details)
            )
            showModalAlert(for: window, data: data, completion: { [weak self, weak window] _ in
                guard let self, window != nil, !self.removingOriginalInfo else { return }
                self.removingOriginalInfo = true
                _ = starGiftOriginalDetailsRemovalOutcome(remove(reference)).startStandalone(next: { [weak self] removed in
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

    public func openOnSale(call: LoomCall) {
        guard let uniqueGift = state.gift.unique else { return }
        let window = resolveWindow(call)
        performSell(uniqueGift, updatePrice: true, window: window)
    }

    public var ownerPeer: EnginePeer? { state.owner }
    public var isWorn: Bool { state.weared }
    public var ownerCreatedGroup: Bool { state.owner?._asPeer().groupAccess.isCreator == true }
    public var restrictsResale: Bool { StarsHooks.shared.restrictGiftResaleToStars }
    public var liquidGlass: Bool { System.liquidGlass }
    public var hasGiftPurpose: Bool {
        if case .starGift = state.purpose { return true }
        return false
    }

    public func allowsMove(_ gift: StarGift.UniqueGift) -> Bool {
        (AppActions.perform(.starsGiftMoveToGiftsAction, context, (context.window, gift)) ?? nil) != nil
    }

    public func allowsOffer(_ gift: StarGift.UniqueGift) -> Bool {
        AppActions.perform(.starsCanMakeOnchainGiftOffer, context, gift) == true
    }

    public var giftInput: Star_TransactionPurpose.GiftDetails? { state.purpose?.giftDetails }
    public var giftMode: (String, String) {
        let presentation = state.source.screenPresentation
        return (presentation.mode, presentation.analytics.rawValue)
    }
    public var giftState: (converted: Bool, accepts: Bool, confirming: Bool, canManage: Bool, next: Bool, dropped: Bool) {
        (state.converted, state.acceptsOnchainGift, state.isConfirmingOnchainSale, state.canManageOwner, state.takeNextUpgradeGift != nil, state.droppedInfo)
    }
    public var upgradePreview: StarGiftUpgradePreview? {
        if case let .upgrade(_, preview, _) = state.source { return preview }
        return nil
    }
    public var hasUpgradeForm: Bool { state.upgradeForm != nil }
    public var transactionTitle: String? { state.transaction?.title }
    public var profileSaved: Bool? { state.profileVisibility?.saved }
    public var sourcePeer: EnginePeer? { state.source.peer }
    public var authorAddress: String? { state.author.map { $0.addressName ?? "" } }
    public var ownerIdentity: (String?, Bool) { (state.ownerName, state.isTonOwner) }
    public var dateSettings: Value { LoomDateSettings.value }
    public func party(_ id: PeerId) -> EnginePeer? { state.peerMap[id] }
    public func allowsListing(_ gift: StarGift.UniqueGift) -> Bool { StarsHooks.shared.allowsGiftResaleListing(gift) }
    public func transferAddress(_ name: String) -> String? { StarsHooks.shared.onchainGiftTransferAddress?(name) }
    public func ownerStatusWidth(_ peer: EnginePeer) -> Int? { PremiumStatusControl.controlSize(peer._asPeer(), false, left: false).map { Int($0.width) } }
    public var headerAssets: LoomRecord {
        let backdrop = state.gift.unique?.backdrop
        let tint = state.isStandaloneOnchainPreview ? backdrop?.last : backdrop?.first
        var assets: LoomRecord = ["assets": previewAssets(), "glassTint": .string(tint.map(StarGiftLoomFormat.hex) ?? ""),
            "craftGlassTint": .string(backdrop?.first.map(StarGiftLoomFormat.hex) ?? ""),
            "tintLightness": .double(Double(tint?.usingColorSpace(.sRGB)?.lightness ?? 1)),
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
        if name.hasPrefix("starGiftNft:status:"), let raw = Int64(name.dropFirst(19)), let peer = avatars.peer(PeerId(raw)) {
            return LoomEmojiStatusLayer(peer: peer, account: context.account, context: context, isBig: false, selected: false)
        }
        return nil
    }
}
