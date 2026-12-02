import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import Localization
import InputDataUI
import CurrencyFormat
import WalletContext
import UniqueGiftRenderer
import InlineStickerLayer
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
struct WalletCollectibleDetailsState: Equatable {
    var collectibles: [WalletContext.Collectible]
    var currentAddress: String
    var collectiblesState: WalletContext.CollectiblesState
    var requestedPage: WalletContext.CollectiblesState.PageId? = nil
    var failedPage: WalletContext.CollectiblesState.PageId? = nil
    var giftTraits: [String: WalletCollectibleGiftTrait] = [:]
    var giftValue: String? = nil
    var uniqueGift: StarGift.UniqueGift? = nil
    var refreshedListing: StarGift.UniqueGift? = nil
    var ownerAddress: String? = nil
    var cardActions: [WalletCollectibleActionRowItem.Action] = []
    var profileVisibility = WalletGiftProfileVisibility()
    var walletPhase: WalletContext.Phase = .empty
    var walletBalance: Int64? = nil
    var explorerUrl: String = ""
    var backdropRevision: Int = 0
    var themeRevision: Int = 0
    var backingScale: CGFloat?

    var listing: StarGift.UniqueGift? {
        guard let gift = refreshedListing ?? collectible?.nft?.gift, gift.isMySale || gift.isListedOnchain else { return nil }
        return gift
    }

    var ownListing: StarGift.UniqueGift? {
        guard let gift = listing else { return nil }
        if gift.isMySale {
            return gift
        }
        guard !gift.canChangeOnchainSalePrice, case let .address(owner) = gift.owner,
              WalletContext.isSelfTransfer(recipient: owner, walletAddress: ownerAddress) else { return nil }
        return gift
    }

    var displayedOnProfile: Bool? {
        return collectible?.giftSlug.flatMap { profileVisibility.displayed($0) }
    }

    var currentIndex: Int {
        collectibles.firstIndex(where: { $0.address == currentAddress }) ?? 0
    }

    var collectible: WalletContext.Collectible? {
        collectibles.indices.contains(currentIndex) ? collectibles[currentIndex] : nil
    }

    mutating func updateCollectiblesState(_ state: WalletContext.CollectiblesState) {
        if let requestedPage = self.requestedPage, state.nextPage != requestedPage || !state.canLoadMore {
            self.requestedPage = nil
            self.failedPage = nil
        }
        self.collectiblesState = state
    }

    mutating func resetFailedPageIfNeeded() {
        if self.failedPage == self.collectiblesState.nextPage {
            self.requestedPage = nil
            self.failedPage = nil
        }
    }
}

public func walletCollectibleLoomEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
    var created = false
    return base.derived {
        var context = created ? base.refresh() : base.context
        created = true
        let accent = walletClassicAccent
        context.theme.colors["accent"] = accent.cgColor
        let fallback = context.theme.images
        var icons: [String: CGImage] = [:]
        let iconNames: [(String, String)] = [
            ("transfer", "Icon_NFT_Transfer"),
            ("wear", "Icon_NFT_Wear"),
            ("sell", "Icon_Nft_Sell"),
            ("manageListing", "Icon_Nft_Sell"),
            ("viewOnFragment", "Icon_Nft_Sell"),
            ("applyColor", "Wallet_Collectible_ApplyColor"),
            ("restrictedColor", "Wallet_Collectible_ApplyColor"),
            ("removeColor", "Wallet_Collectible_RemoveColor"),
            ("addToCard", "Wallet_Collectible_AddToCard"),
            ("removeFromCard", "Wallet_Collectible_RemoveFromCard"),
        ]
        for (key, asset) in iconNames {
            if let image = NSImage(named: asset) {
                icons["icon.walletCollectible.\(key).white"] = image.precomposed(.white)
                icons["icon.walletCollectible.\(key).black"] = image.precomposed(.black)
                icons["icon.walletCollectible.\(key).accent"] = image.precomposed(accent)
            }
        }
        icons["icon.walletCollectible.close.white"] = TelegramThemeHooks.shared.image(.iconPipClose).precomposed(.white)
        icons["icon.walletCollectible.close"] = theme.icons.modalClose
        icons["icon.walletCollectible.more.white"] = TelegramThemeHooks.shared.image(.iconChatActions).precomposed(.white)
        icons["icon.walletCollectible.more"] = theme.icons.chatActionsActive
        icons["icon.walletCollectible.generalNext"] = theme.icons.generalNext
        context.theme.images = { [icons] name in
            icons[name] ?? fallback?(name)
        }
        return context
    }
}

private func walletCollectibleHexColor(_ color: NSColor) -> String {
    guard let srgb = color.usingColorSpace(.sRGB) else {
        return "#2481cc"
    }
    let r = max(0, min(255, Int((srgb.redComponent * 255).rounded())))
    let g = max(0, min(255, Int((srgb.greenComponent * 255).rounded())))
    let b = max(0, min(255, Int((srgb.blueComponent * 255).rounded())))
    return String(format: "#%02x%02x%02x", r, g, b)
}

@available(macOS 10.15, *)
final class WalletCollectibleDetailsSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let cardStage: WalletCollectablesStage?

    let statePromise: ValuePromise<WalletCollectibleDetailsState>
    let stateValue: Atomic<WalletCollectibleDetailsState>
    private let disposables = DisposableSet()
    private let loadMoreDisposable = MetaDisposable()
    private let giftDisposable = MetaDisposable()
    private let artworkDisposable = MetaDisposable()
    private let restoreDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization

    private(set) var isActive = true
    private(set) var artwork = WalletCollectibleArtwork()
    weak var modal: LoomModalController?
    weak var mediaControl: WalletCollectibleHeroMediaControl?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, cardStage: WalletCollectablesStage?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.cardStage = cardStage
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        let walletState = walletContext.stateValue
        let initialCollectibles = walletState.collectibles.items.contains(where: { $0.address == collectible.address })
            ? walletState.collectibles.items
            : [collectible] + walletState.collectibles.items
        let initialState = WalletCollectibleDetailsState(
            collectibles: initialCollectibles,
            currentAddress: collectible.address,
            collectiblesState: walletState.collectibles,
            ownerAddress: walletState.walletAddress,
            walletPhase: walletState.phase,
            walletBalance: walletState.balance.currentValue,
            explorerUrl: WalletConfiguration.with(appConfiguration: context.appConfiguration).explorerUrl
        )
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        disposables.add(artworkDisposable)
        disposables.add(loadMoreDisposable)
        disposables.add(giftDisposable)
        disposables.add(restoreDisposable)
    }

    deinit {
        deactivate()
    }

    var window: Window {
        return walletUIWindow(context, modal)
    }

    func deactivate() {
        isActive = false
        disposables.dispose()
        restoreAuthorization.end()
    }

    func updateState(_ f: (WalletCollectibleDetailsState) -> WalletCollectibleDetailsState) {
        statePromise.set(stateValue.modify(f))
    }

    func updateBackingScale(from window: NSWindow?) {
        guard isActive, let window else { return }
        let scale = window.backingScaleFactor
        updateState { current in
            var current = current
            current.backingScale = scale
            return current
        }
    }

    func start() {
        let backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: nil, queue: .main) { [weak self] notification in
            guard let self, let window = notification.object as? NSWindow, window === modal?.modal?.window else { return }
            updateBackingScale(from: window)
        }
        disposables.add(ActionDisposable {
            NotificationCenter.default.removeObserver(backingObserver)
        })

        disposables.add((context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.App())
        |> deliverOnMainQueue).start(next: { [weak self] configuration in
            guard let self else { return }
            let walletConfig = WalletConfiguration.with(appConfiguration: configuration)
            self.cardStage?.updateConfiguration(walletConfig)
            self.updateState { current in
                var current = current
                current.explorerUrl = walletConfig.explorerUrl
                return current
            }
            self.refreshCardActions()
        }))

        disposables.add((walletContext.state
        |> deliverOnMainQueue).start(next: { [weak self] walletState in
            guard let self else { return }
            var shouldRefetchGift = false
            self.updateState { current in
                var current = current
                let previousNft = current.collectible?.nft
                var items = walletState.collectibles.items
                if !items.contains(where: { $0.address == current.currentAddress }), let selected = current.collectible {
                    items.insert(selected, at: min(current.currentIndex, items.count))
                }
                current.collectibles = items
                let currentNft = current.collectible?.nft
                if currentNft?.gift != previousNft?.gift || currentNft?.ownerAddress != previousNft?.ownerAddress
                    || current.ownerAddress != walletState.walletAddress {
                    current.refreshedListing = nil
                    shouldRefetchGift = true
                }
                current.updateCollectiblesState(walletState.collectibles)
                current.ownerAddress = walletState.walletAddress
                current.walletPhase = walletState.phase
                current.walletBalance = walletState.balance.currentValue
                return current
            }
            if shouldRefetchGift {
                self.fetchGiftTraits()
            } else {
                self.refreshCardActions()
            }
            self.loadMoreIfNeeded()
        }))

        disposables.add((appearanceSignal
        |> deliverOnMainQueue).start(next: { [weak self] _ in
            self?.updateState { current in
                var current = current
                current.themeRevision += 1
                return current
            }
        }))

        fetchGiftTraits()
    }

    func loadMoreIfNeeded() {
        let state = stateValue.with { $0 }
        guard let page = walletCollectiblesPageToRequest(index: state.currentIndex, count: state.collectibles.count, state: state.collectiblesState, requestedPage: state.requestedPage, failedPage: state.failedPage, hasActiveOperation: walletContext.stateValue.activeOperation != nil) else {
            return
        }
        updateState { current in
            var current = current
            current.requestedPage = page
            return current
        }
        loadMoreDisposable.set((walletContext.loadMoreCollectibles()
        |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.updateState { current in
                var current = current
                if current.requestedPage == page {
                    current.failedPage = page
                }
                return current
            }
        }))
    }

    func refreshCardActions() {
        updateState { current in
            var current = current
            current.cardActions = []
            if let gift = current.collectible, let cardStage, cardStage.canCustomizeCard(for: gift.address) {
                let sticker = cardStage.cardSticker(for: gift.address)
                if sticker?.style != nil {
                    current.cardActions.append(.removeColor)
                } else if cardStage.isColorRestricted(for: gift.address) {
                    current.cardActions.append(.restrictedColor)
                } else if cardStage.canApplyColor(for: gift.address) {
                    current.cardActions.append(.applyColor)
                }
                current.cardActions.append(sticker == nil ? .addToCard : .removeFromCard)
            }
            return current
        }
    }

    func fetchGiftTraits() {
        artworkDisposable.set(nil)
        artwork = WalletCollectibleArtwork()
        if let gift = stateValue.with({ $0.collectible }) {
            let address = gift.address
            artworkDisposable.set((WalletCollectibleArtworks.shared.artwork(gift, context: context)
            |> deliverOnMainQueue).start(next: { [weak self] artwork in
                guard let self, self.stateValue.with({ $0.collectible?.address }) == address else { return }
                self.artwork = artwork
                self.mediaControl?.applyArtwork(artwork, for: address)
                self.updateState { current in
                    var current = current
                    current.backdropRevision += 1
                    return current
                }
                self.refreshCardActions()
            }))
        }
        refreshCardActions()
        updateState { current in
            var current = current
            current.giftTraits = [:]
            current.giftValue = nil
            current.uniqueGift = current.collectible?.nft?.gift
            if let gift = current.collectible?.nft?.gift {
                current.profileVisibility.receive(slug: gift.slug, displayed: gift.hostPeerId == context.peerId)
            }
            return current
        }
        let state = stateValue.with { $0 }
        guard let current = state.collectible, current.kind == .gift, let slug = current.giftSlug else {
            giftDisposable.set(nil)
            return
        }
        let collectibleAddress = current.address
        let inventoryNft = current.nft
        let walletAddress = state.ownerAddress
        let remote = context.engine.payments.getUniqueStarGift(slug: slug)
        |> map { (Optional($0), true) }
        |> `catch` { _ -> Signal<(StarGift.UniqueGift?, Bool), NoError> in .single((nil, true)) }
        let cached = context.engine.payments.cachedUniqueStarGift(slug: slug)
        |> map { ($0, false) }
        giftDisposable.set((cached
        |> then(remote)
        |> deliverOnMainQueue).start(next: { [weak self] gift, isRemote in
            guard let self, let gift, gift.slug == slug else { return }
            var traits: [String: WalletCollectibleGiftTrait] = [:]
            for attribute in gift.attributes {
                switch attribute {
                case let .model(name, _, rarity, _): traits["model"] = .init(name: name, rarity: rarity)
                case let .pattern(name, _, rarity): traits["symbol"] = .init(name: name, rarity: rarity)
                case let .backdrop(name, _, _, _, _, _, rarity): traits["backdrop"] = .init(name: name, rarity: rarity)
                default: break
                }
            }
            self.updateState { current in
                var current = current
                guard current.collectible?.giftSlug == slug else { return current }
                if isRemote, gift.isMySale || gift.isListedOnchain,
                   gift.isMySale || inventoryNft?.gift?.isMySale != true,
                   current.collectible?.address == collectibleAddress,
                   current.collectible?.nft?.gift == inventoryNft?.gift,
                   current.collectible?.nft?.ownerAddress == inventoryNft?.ownerAddress,
                   current.ownerAddress == walletAddress {
                    current.refreshedListing = gift
                }
                guard current.uniqueGift != gift || current.giftTraits.isEmpty else { return current }
                current.uniqueGift = gift
                current.giftTraits = traits
                current.profileVisibility.receive(slug: slug, displayed: gift.hostPeerId == self.context.peerId)
                if let amount = gift.valueAmount, let currency = gift.valueCurrency {
                    current.giftValue = "~\(formatCurrencyAmount(amount, currency: currency))"
                } else {
                    current.giftValue = nil
                }
                return current
            }
        }))
    }

    func previous() {
        updateState { current in
            var current = current
            current.resetFailedPageIfNeeded()
            guard current.currentIndex > 0 else { return current }
            current.currentAddress = current.collectibles[current.currentIndex - 1].address
            current.refreshedListing = nil
            return current
        }
        fetchGiftTraits()
    }

    func next() {
        updateState { current in
            var current = current
            current.resetFailedPageIfNeeded()
            guard current.currentIndex + 1 < current.collectibles.count else { return current }
            current.currentAddress = current.collectibles[current.currentIndex + 1].address
            current.refreshedListing = nil
            return current
        }
        fetchGiftTraits()
        loadMoreIfNeeded()
    }

    private func presentTransfer(_ current: WalletContext.Collectible, call: LoomCall, event: String) {
        if let controller = makeWalletRecipientController(context: context, environment: environment, walletContext: walletContext, initialQuery: nil, initialAmount: nil, mode: .collectible(current), onSuccess: {
            call.send(event, [.string(current.address)])
        }) {
            showModal(with: controller, for: window)
        }
    }

    func transfer(call: LoomCall, event: String) {
        let state = stateValue.with { $0 }
        guard isActive, !environment.restrictsCollectibleTrading, state.listing == nil, let current = state.collectible else { return }
        if case let .wallet(info) = walletContext.stateValue.phase,
           let balance = walletContext.stateValue.balance.currentValue, balance < 100_000_000 {
            environment.verifyAlert(for: window, header: L.wallet.transactionControllerNotEnoughGramsTitle, information: L.wallet.transactionControllerCollectibleTopUpInfo, ok: L.wallet.settingsControllerTopUp, cancel: L.wallet.settingsControllerCancel, successHandler: { [weak self] _ in
                self?.openTopUp(walletAddress: info.address)
            })
            return
        }
        switch walletCollectibleTransferRoute(walletContext.stateValue.phase) {
        case .transfer:
            restoreAuthorization.end()
            presentTransfer(current, call: call, event: event)
        case .restoreSigningAccess:
            restoreDisposable.set(walletRestoreSigningAccess(context: context, environment: environment, window: window, walletContext: walletContext, authorization: restoreAuthorization, retry: { [weak self] in
                self?.transfer(call: call, event: event)
            }, next: { [weak self] in
                guard let self else { return }
                let state = self.stateValue.with { $0 }
                guard self.isActive, state.listing == nil, let updated = state.collectible, updated.address == current.address else { return }
                self.presentTransfer(updated, call: call, event: event)
            }, failed: {}))
        case .enterRecoveryPhrase:
            if let controller = WalletImportController(context: context, environment: environment, walletContext: walletContext, mode: .enterRecoveryPhrase, onImported: {}) {
                showModal(with: controller, for: window)
            }
        case .unavailable:
            environment.showModalText(for: window, text: L.wallet.collectibleDetailsControllerStillSyncing)
        }
    }

    func openTopUp(walletAddress: String) {
        guard isActive, case let .wallet(info) = walletContext.stateValue.phase, info.address == walletAddress else { return }
        if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: info.address) {
            showModal(with: controller, for: window)
        }
    }

    func openOwnListing() {
        guard isActive, !environment.restrictsCollectibleTrading, let gift = stateValue.with({ $0.ownListing }) else { return }
        environment.openGiftListing(gift)
    }

    func openTrait(_ key: String) {
        guard isActive, let gift = stateValue.with({ $0.uniqueGift ?? $0.collectible?.nft?.gift }) else { return }
        AppActions.perform(.walletOpenGiftVariants, context, (gift, key))
    }

    func openValue() {
        guard let gift = stateValue.with({ $0.uniqueGift }) else { return }
        environment.openGiftValue(gift)
    }

    func toggleProfile(call: LoomCall, event: String) {
        guard let slug = stateValue.with({ $0.collectible?.giftSlug }) else { return }
        var change: WalletGiftProfileVisibility.Update?
        updateState { current in
            var current = current
            change = current.profileVisibility.begin(slug: slug)
            return current
        }
        guard let change else { return }
        disposables.add((context.engine.payments.displayStarGift(peerId: change.displayed ? context.peerId : nil, slug: slug)
        |> deliverOnMainQueue).start(error: { [weak self] _ in
            self?.updateState { current in
                var current = current
                current.profileVisibility.finish(change, succeeded: false)
                return current
            }
            call.send(event, [.string("error")])
        }, completed: { [weak self] in
            guard let self else { return }
            self.updateState { current in
                var current = current
                current.profileVisibility.finish(change, succeeded: true)
                return current
            }
            call.send(event, [.string(change.displayed ? "shown" : "hidden")])
            if self.stateValue.with({ $0.collectible?.giftSlug }) == slug {
                self.fetchGiftTraits()
            }
        }))
    }

    func performCardAction(color: Bool, call: LoomCall, event: String) {
        guard let gift = stateValue.with({ $0.collectible }) else { return }
        if let source = mediaControl?.morphSourceView, cardStage?.placeFromDetails(gift.address, color: color, source: source) == true {
            source.isHidden = true
            call.send(event, [])
        } else {
            call.send(event, [])
            let stage = cardStage
            let address = gift.address
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                stage?.menuAction(address, color: color)
            }
        }
    }

    func restrictColor(anchorId: String, call: LoomCall, event: String) {
        let loomView = call.origin as? LoomView
        let fallbackAnchor = window.contentView
        let collections = WalletConfiguration.with(appConfiguration: context.appConfiguration).cardBackgroundGiftCollections ?? []
        disposables.add((context.engine.payments.cachedStarGifts()
        |> take(1)
        |> deliverOnMainQueue).start(next: { [weak self, weak loomView, weak fallbackAnchor] gifts in
            guard let self, self.isActive else { return }
            var available: [String: StarGift.Gift] = [:]
            let found = collections.compactMap { collection -> (String, StarGift.Gift)? in
                guard let gift = gifts?.compactMap({ $0.generic }).first(where: { ($0.title ?? "").filter { $0.isLetter || $0.isNumber } == collection }) else { return nil }
                return (collection, gift)
            }
            guard !found.isEmpty else { return }
            let names = NSMutableAttributedString()
            for (index, item) in found.enumerated() {
                let (collection, gift) = item
                if index > 0 {
                    names.append(NSAttributedString(string: index == found.count - 1 ? L.autoDownloadSettings.lastDelimeter : L.autoDownloadSettings.delimeter, font: .normal(.text), textColor: .white))
                }
                available[collection] = gift
                names.append(NSAttributedString(string: L.wallet.stickerColorRestrictedCollection(gift.title ?? collection), attributes: [.font: NSFont.medium(.text), .foregroundColor: NSColor(0x64d2ff), .link: collection]))
            }
            let placeholder = "\u{FFFC}"
            let text = NSMutableAttributedString(string: L.wallet.stickerColorRestricted(placeholder), font: .normal(.text), textColor: .white)
            let placeholderRange = text.mutableString.range(of: placeholder)
            if placeholderRange.location != NSNotFound {
                text.replaceCharacters(in: placeholderRange, with: names)
            } else {
                text.append(names)
            }
            let openCollection: (String) -> Void = { [weak self, weak loomView] key in
                guard let self, let gift = available[key] else { return }
                if let loomView {
                    loomView.handle(event)
                } else {
                    self.modal?.screen.handle(event)
                }
                self.environment.openGiftStore(gift)
            }
            let interactions = TextViewInteractions(processURL: { value in
                if let key = value as? String { openCollection(key) }
            })
            let makeBody: (NSAttributedString, CGFloat) -> NSView? = { text, width in
                LoomPlainTooltip.makeLinked(text: text, maxWidth: width, processLink: openCollection)
            }
            if let loomView, loomView.window != nil {
                let element = anchorId.isEmpty ? nil : loomView.element(id: anchorId)
                let rect = element.map { NSRect(origin: loomView.rect(of: $0).origin, size: $0.frame.size) }
                var followAnchor: ((@escaping (NSPoint) -> Void) -> (() -> Void))?
                if let element {
                    followAnchor = { [weak loomView, weak element] update in
                        guard let loomView, let element else { return {} }
                        let observer = loomView.addScrollObserver { [weak loomView, weak element] scroll in
                            guard let loomView, let element else { return }
                            var parent = element.parent
                            while let current = parent, current !== scroll { parent = current.parent }
                            if parent === scroll { update(loomView.rect(of: element).origin) }
                        }
                        return { [weak loomView] in loomView?.removeScrollObserver(observer) }
                    }
                }
                tooltip(for: loomView, attributedText: text, interactions: interactions, maxWidth: 320, timeout: 8,
                        rect: rect, followAnchor: followAnchor, makeBody: makeBody)
            } else if let anchor = fallbackAnchor {
                tooltip(for: anchor, attributedText: text, interactions: interactions, maxWidth: 320, timeout: 8, makeBody: makeBody)
            }
        }))
    }

    func backdropImage(for name: String, size: CGSize, scale: CGFloat) -> CGImage? {
        let state = stateValue.with { $0 }
        return WalletCollectibleDetailsLoomLibrary.backdropImage(artwork: artwork, showsStatusPill: state.listing != nil, size: size, scale: scale)
    }

    func currentCollectible() -> WalletContext.Collectible? {
        return stateValue.with { $0.collectible }
    }
}

@available(macOS 10.15, *)
final class WalletCollectibleHeroMediaControl: LoomNativeControl {
    private let mediaView: WalletCollectibleHeroMediaView
    private weak var session: WalletCollectibleDetailsSession?
    private let fixedCollectible: WalletContext.Collectible?
    private let fixedArtwork: WalletCollectibleArtwork?
    private var appliedKey = ""
    private var appliedDark: Bool?

    var view: NSView { mediaView }
    var morphSourceView: NSView { mediaView.morphSourceView }

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, session: WalletCollectibleDetailsSession?, fixedCollectible: WalletContext.Collectible? = nil, fixedArtwork: WalletCollectibleArtwork? = nil) {
        self.mediaView = WalletCollectibleHeroMediaView(context: context, environment: environment)
        self.session = session
        self.fixedCollectible = fixedCollectible
        self.fixedArtwork = fixedArtwork
        session?.mediaControl = self
    }

    func applyArtwork(_ artwork: WalletCollectibleArtwork, for address: String) {
        mediaView.applyArtwork(artwork, for: address)
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let key = element.style.image
        if appliedDark != theme.isDark {
            appliedDark = theme.isDark
            mediaView.updateColors()
        }
        guard key != appliedKey else { return }
        appliedKey = key
        let collectible = session?.currentCollectible() ?? fixedCollectible
        let artwork = session?.artwork ?? fixedArtwork ?? WalletCollectibleArtwork()
        let side = element.frame.width > 0 ? element.frame.width : (element.style.width ?? 136)
        mediaView.update(collectible: collectible, artwork: artwork, side: side)
    }
}

@available(macOS 10.15, *)
private final class WalletCollectibleHeroMediaView: View {
    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    private let placeholderView = View(frame: .zero)
    private let imageView = TransformImageView(frame: .zero)
    private let lottieView = Control(frame: .zero)
    private let giftView = ImageView()
    private let giftControl = Control()
    private var giftPlayer: InlineStickerItemLayer?
    private var giftModelId: MediaId?
    private var currentAddress = ""
    private var currentLottieId: MediaResourceId?
    private var displaysGift = false
    private var mediaSide: CGFloat = 136
    private var artwork = WalletCollectibleArtwork()
    private let imageFetchDisposable = MetaDisposable()
    private let fetchDisposable = MetaDisposable()
    private let lottieDisposable = MetaDisposable()

    var morphSourceView: NSView {
        if displaysGift {
            return giftPlayer?.contents != nil ? giftControl : giftView
        }
        return lottieView.isHidden ? imageView : lottieView
    }

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment) {
        self.context = context
        self.environment = environment
        super.init(frame: .zero)
        giftView.isEventLess = true
        giftView.isAccessibilityDecorative = true
        giftControl.setAccessibilityLabel(L.wallet.collectibleDetailsControllerReplayGiftAnimation)
        placeholderView.layer?.cornerRadius = 16
        lottieView.layer?.cornerRadius = 16
        lottieView.layer?.masksToBounds = true
        lottieView.isAccessibilityDecorative = true
        addSubview(placeholderView)
        addSubview(imageView)
        addSubview(lottieView)
        addSubview(giftView)
        addSubview(giftControl)
        giftControl.set(handler: { [weak self] _ in
            self?.giftPlayer?.playAgain()
        }, for: .Click)
        updateColors()
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        imageFetchDisposable.dispose()
        fetchDisposable.dispose()
        lottieDisposable.dispose()
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        updateColors()
    }

    func updateColors() {
        placeholderView.backgroundColor = theme.colors.grayForeground
    }

    func update(collectible: WalletContext.Collectible?, artwork: WalletCollectibleArtwork, side: CGFloat) {
        guard let collectible else { return }
        let isGift = collectible.kind == .gift
        let image = walletCollectibleWebFile(collectible.image)
        let lottie = walletCollectibleWebFile(collectible.lottie)
        let changedItem = currentAddress != collectible.address || displaysGift != isGift
        let changedLottie = changedItem || currentLottieId != lottie?.resource.id
        currentAddress = collectible.address
        currentLottieId = lottie?.resource.id
        displaysGift = isGift
        mediaSide = side

        imageFetchDisposable.set(nil)
        imageView.clear()
        imageView.isHidden = true
        if !isGift, let image {
            imageView.isHidden = false
            imageView.set(arguments: TransformImageArguments(corners: ImageCorners(radius: 16), imageSize: NSMakeSize(side, side), boundingSize: NSMakeSize(side, side), intrinsicInsets: NSEdgeInsetsZero))
            imageView.setSignal(environment.webFilePhoto(photo: image, scale: backingScaleFactor, useActualDimensions: true))
            imageFetchDisposable.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: image.resource)).start())
        }

        if changedLottie {
            fetchDisposable.set(nil)
            lottieDisposable.set(nil)
            environment.setCollectibleAnimation(in: lottieView, contents: nil, key: "", size: NSMakeSize(side, side))
            lottieView.isHidden = true
            if !isGift, let lottie {
                let address = collectible.address
                fetchDisposable.set(fetchedMediaResource(mediaBox: context.account.postbox.mediaBox, userLocation: .other, userContentType: .other, reference: MediaResourceReference.standalone(resource: lottie.resource)).start())
                lottieDisposable.set((context.account.postbox.mediaBox.resourceData(lottie.resource, attemptSynchronously: true)
                |> filter { $0.complete }
                |> take(1)
                |> deliverOnMainQueue).start(next: { [weak self] data in
                    guard let self,
                          self.currentAddress == address,
                          self.currentLottieId == lottie.resource.id,
                          data.size <= Int64(5 * 1024 * 1024),
                          let fileData = data.read(),
                          let contents = walletCollectibleLottieData(fileData) else {
                        return
                    }
                    self.environment.setCollectibleAnimation(in: self.lottieView, contents: contents, key: "wallet_collectible_hero_\(address)_\(contents.hashValue)", size: NSMakeSize(self.mediaSide, self.mediaSide))
                    self.lottieView.isHidden = false
                }))
            }
        }

        if changedItem {
            giftPlayer?.removeFromSuperlayer()
            giftPlayer = nil
            giftModelId = nil
        }

        giftControl.isHidden = !isGift
        placeholderView.isHidden = isGift
        giftView.isHidden = true
        if isGift {
            applyArtwork(artwork, for: collectible.address)
        } else {
            self.artwork = WalletCollectibleArtwork()
        }
        needsLayout = true
    }

    func applyArtwork(_ artwork: WalletCollectibleArtwork, for address: String) {
        guard displaysGift, currentAddress == address else { return }
        self.artwork = artwork
        giftView.image = artwork.art
        if let data = artwork.modelFile, let file = walletDecodedMediaFile(data), giftModelId != file.fileId {
            giftPlayer?.removeFromSuperlayer()
            giftModelId = file.fileId
            let size = NSMakeSize(mediaSide, mediaSide)
            let player = InlineStickerItemLayer(account: context.account, file: file, size: size, playPolicy: .onceEnd, ignorePreview: true)
            player.contentDidUpdate = { [weak self, weak player] _ in
                guard let self, let player, self.giftPlayer === player else { return }
                self.giftView.isHidden = true
            }
            giftPlayer = player
            player.superview = giftControl
            giftControl.layer?.addSublayer(player)
            player.isPlayable = true
        }
        giftView.isHidden = artwork.art == nil || giftPlayer?.contents != nil
        needsLayout = true
    }

    override func layout() {
        super.layout()
        placeholderView.frame = bounds
        imageView.frame = bounds
        lottieView.frame = bounds
        giftView.frame = bounds
        giftControl.frame = bounds
        giftPlayer?.frame = giftControl.bounds
        giftView.isHidden = !displaysGift || artwork.art == nil || giftPlayer?.contents != nil
    }
}

@available(macOS 10.15, *)
enum WalletCollectibleDetailsLoomLibrary {
    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, cardStage: WalletCollectablesStage?) -> (libraries: LoomLibraries, media: LoomNativeControlFactory, images: LoomImageSource, textRegistry: LoomHostText, modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController, deactivate: () -> Void) {
        let libraries = LoomLibraries([LoomTelegramLibraries.wallet, LoomTelegramLibraries.walletCollectible])
        let session = WalletCollectibleDetailsSession(context: context, environment: environment, walletContext: walletContext, collectible: collectible, cardStage: cardStage)
        let textRegistry = LoomHostText(limit: 3 + WalletCollectibleActionRowItem.Action.allCases.count, keepsTextForRegistration: true)

        libraries.implementAction("wallet.confirm") { [weak session] args, call in
            guard let session, args.count >= 5 else { return }
            let event = args[0].text
            environment.verifyAlert(for: session.window, header: args[1].text, information: args[2].text, ok: args[3].text, cancel: args[4].text, successHandler: { _ in
                call.send(event, [])
            })
        }
        libraries.implementAction("wallet.openUrl") { args, _ in
            guard let url = args.first?.text, !url.isEmpty else { return }
            environment.openExternalURL(url)
        }

        libraries.implementSource("walletCollectible.state") { args, _, update in
            let width = CGFloat(args.first?.asDouble ?? 400)
            let disposable = session.statePromise.get().start(next: { [weak session] state in
                guard let session else { return }
                let scale = state.backingScale ?? session.modal?.modal?.window.backingScaleFactor ?? System.backingScale
                update(WalletCollectibleDetailsLoomLibrary.record(state, artwork: session.artwork, environment: session.environment,
                                                                 textRegistry: textRegistry, contentWidth: width, scale: scale))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("walletCollectible.previous") { [weak session] _, _ in
            session?.previous()
        }
        libraries.implementAction("walletCollectible.next") { [weak session] _, _ in
            session?.next()
        }
        libraries.implementAction("walletCollectible.transfer") { [weak session] args, call in
            guard let session, let event = args.first?.text else { return }
            session.transfer(call: call, event: event)
        }
        libraries.implementAction("walletCollectible.openTopUp") { [weak session] args, _ in
            guard let session, let address = args.first?.text else { return }
            session.openTopUp(walletAddress: address)
        }
        libraries.implementAction("walletCollectible.openOwnListing") { [weak session] _, _ in
            session?.openOwnListing()
        }
        libraries.implementAction("walletCollectible.openTrait") { [weak session] args, _ in
            guard let session, let key = args.first?.text else { return }
            session.openTrait(key)
        }
        libraries.implementAction("walletCollectible.openValue") { [weak session] _, _ in
            session?.openValue()
        }
        libraries.implementAction("walletCollectible.toggleProfile") { [weak session] args, call in
            guard let session, let event = args.first?.text else { return }
            session.toggleProfile(call: call, event: event)
        }
        libraries.implementAction("walletCollectible.performCardAction") { [weak session] args, call in
            guard let session, args.count >= 2 else { return }
            session.performCardAction(color: args[0].isTruthy, call: call, event: args[1].text)
        }
        libraries.implementAction("walletCollectible.restrictColor") { [weak session] args, call in
            guard let session, args.count >= 2 else { return }
            session.restrictColor(anchorId: args[0].text, call: call, event: args[1].text)
        }
        libraries.implementAction("walletCollectible.copy") { args, _ in
            guard let text = args.first?.text else { return }
            environment.copyToClipboard(text)
        }
        libraries.implementAction("walletCollectible.shareLink") { [weak session] args, _ in
            guard let session, let url = args.first?.text, !url.isEmpty else { return }
            AppActions.perform(.featureShareLink, context, (session.window, url))
        }

        let images = LoomImagePipeline()
        images.register("walletCollectible:backdrop:") { [weak session] name, size, scale, deliver in
            guard let session else {
                deliver(nil, false)
                return nil
            }
            deliver(session.backdropImage(for: name, size: size, scale: scale), false)
            return nil
        }

        let media: LoomNativeControlFactory = { [weak session] element, _ in
            guard element.style.image.hasPrefix("walletCollectible:artwork:") else { return nil }
            return WalletCollectibleHeroMediaControl(context: context, environment: environment, session: session)
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { [weak session] screen, interactions, size in
            screen.scrollElasticity = .none
            let modal = WalletLoomModalController(screen, modalInteractions: interactions, size: size)
            session?.modal = modal
            modal.onAppear = { [weak session] modal in
                session?.updateBackingScale(from: modal.modal?.window)
            }
            return modal
        }

        session.start()
        return (libraries, media, images, textRegistry, modal, { session.deactivate() })
    }

    static func backdropImage(artwork: WalletCollectibleArtwork, showsStatusPill: Bool, size: CGSize, scale: CGFloat) -> CGImage? {
        guard let source = artwork.styleSource, size.width > 0, size.height > 0 else { return nil }
        let giftCenterY: CGFloat = showsStatusPill ? 83 : 88
        return UniqueGiftBackgroundRenderer.makeImage(
            geometry: .header(size: size, patternCenterY: giftCenterY),
            colors: UniqueGiftColors(center: source.inner, edge: source.outer, pattern: source.pattern).mapped { theme.contentFilter.apply(rgb: $0) },
            glyph: artwork.pattern.flatMap { UniqueGiftGlyph(image: $0)?.mask },
            scale: scale
        )
    }

    private static func titleSpans(_ name: String, isGift: Bool) -> [Value] {
        guard let range = name.range(of: "#[0-9]+$", options: .regularExpression) else {
            return [.record(["text": .string(name), "size": .int(20), "weight": .string("medium"), "color": .string(isGift ? "white" : "text")])]
        }
        var spans: [Value] = []
        let prefix = String(name[..<range.lowerBound])
        if !prefix.isEmpty {
            spans.append(.record(["text": .string(prefix), "size": .int(20), "weight": .string("medium"), "color": .string(isGift ? "white" : "text")]))
        }
        let suffix = String(name[range])
        let number = Int(name[range].dropFirst()) ?? 0
        let suffixSize = (isGift && number >= 1000) ? 15 : 20
        spans.append(.record(["text": .string(suffix), "size": .int(suffixSize), "weight": .string("medium"), "color": .string(isGift ? "white@0.6" : "secondary")]))
        return spans
    }

    private static func addressSpans(_ address: String) -> [Value] {
        var spans: [Value] = []
        for (position, group) in walletAddressGroups(address).enumerated() {
            let column = position % 4
            if position > 0 {
                spans.append(.record(["text": .string(column == 0 ? "\n" : " "), "color": .string("text")]))
            }
            let isPrimary = (position / 4 + column).isMultiple(of: 2)
            spans.append(.record(["text": .string(group), "color": .string(isPrimary ? "text" : "secondary")]))
        }
        return spans
    }

    private struct TableRowInput {
        let id: String
        let label: String
        let value: String
        let isAddress: Bool
        let badge: (text: String, color: NSColor?)?
        let actionTitle: String?
        let tapKind: String
        let tapArg: String
    }

    private static func measuredTable(_ rows: [TableRowInput], modalWidth: CGFloat = 400, scale: CGFloat = System.backingScale) -> (columnWidth: CGFloat, values: [Value]) {
        let blockWidth = modalWidth - 40
        let horizontalPadding = WalletDetailsTableRowItem.horizontalPadding
        let verticalPadding = WalletDetailsTableRowItem.verticalPadding
        let badgeHorizontalInset = WalletDetailsTableRowItem.badgeHorizontalInset
        let badgeVerticalInset = WalletDetailsTableRowItem.badgeVerticalInset
        let badgeSpacing = WalletDetailsTableRowItem.badgeSpacing
        let actionHorizontalInset = WalletDetailsTableRowItem.actionHorizontalInset
        let actionHeight = WalletDetailsTableRowItem.actionHeight

        let labelSizes = rows.map { row in
            let label = NSAttributedString.initialize(string: row.label, color: theme.colors.text, font: .normal(.text))
            return WalletDetailsLoomLibrary.measure(label, width: 160, lineLimit: 1).size
        }
        let labelColumnWidth = min(160, (labelSizes.map(\.width).max() ?? 0) + horizontalPadding * 2)

        var records: [Value] = []
        for (row, labelSize) in zip(rows, labelSizes) {
            var availableWidth = blockWidth - labelColumnWidth - horizontalPadding * 2
            var badgeSize = NSSize.zero
            var badgeColorToken = ""
            if let badge = row.badge {
                let title = NSAttributedString.initialize(string: badge.text, color: badge.color ?? walletClassicAccent, font: .normal(.small))
                let size = WalletDetailsLoomLibrary.measure(title, width: availableWidth, lineLimit: 1).size
                badgeSize = NSMakeSize(size.width + badgeHorizontalInset * 2, size.height + badgeVerticalInset * 2)
                availableWidth -= badgeSize.width + badgeSpacing
                badgeColorToken = badge.color.map(walletCollectibleHexColor) ?? "accent"
            }
            var actionSize = NSSize.zero
            if let title = row.actionTitle {
                let label = NSAttributedString.initialize(string: title, color: walletClassicAccent, font: .normal(.small))
                let size = WalletDetailsLoomLibrary.measure(label, width: availableWidth, lineLimit: 1).size
                let width = size.width + actionHorizontalInset * 2
                actionSize = NSMakeSize(max(width, actionHeight), actionHeight)
                availableWidth -= actionSize.width + badgeSpacing
            }
            let value = row.isAddress
                ? walletAddressGrid(row.value, font: .code(.text))
                : NSAttributedString.initialize(string: row.value, color: theme.colors.text, font: .normal(.text))
            let valueSize = WalletDetailsLoomLibrary.measure(value, width: availableWidth).size

            var contentHeight = valueSize.height
            if badgeSize != .zero {
                contentHeight = max(contentHeight, badgeSize.height)
            }
            if actionSize != .zero {
                contentHeight = max(contentHeight, actionSize.height)
            }
            let rowHeight = max(labelSize.height, contentHeight) + verticalPadding * 2
            let firstLineHeight = min(valueSize.height, 22)
            let badgeOffset = badgeSize != .zero ? floorToScreenPixels(scale, (firstLineHeight - badgeSize.height) / 2) : 0
            let actionOffset = actionSize != .zero ? floorToScreenPixels(scale, (firstLineHeight - actionSize.height) / 2) : 0

            records.append(.record([
                "id": .string(row.id),
                "label": .string(row.label),
                "value": .string(row.value),
                "isAddress": .bool(row.isAddress),
                "valueSpans": .list(row.isAddress ? addressSpans(row.value) : []),
                "valueWidth": .double(max(0, availableWidth)),
                "height": .double(rowHeight),
                "badgeText": .string(row.badge?.text ?? ""),
                "badgeColor": .string(badgeColorToken),
                "badgeWidth": .double(badgeSize.width),
                "badgeHeight": .double(badgeSize.height),
                "badgeOffset": .double(badgeOffset),
                "actionTitle": .string(row.actionTitle ?? ""),
                "actionWidth": .double(actionSize.width),
                "actionOffset": .double(actionOffset),
                "tapKind": .string(row.tapKind),
                "tapArg": .string(row.tapArg),
            ]))
        }
        return (labelColumnWidth, records)
    }

    static func record(_ state: WalletCollectibleDetailsState, artwork: WalletCollectibleArtwork, environment: WalletUIEnvironment, textRegistry: LoomHostText, contentWidth: CGFloat, scale: CGFloat = System.backingScale) -> Value {
        guard let collectible = state.collectible else {
            textRegistry.removeAll()
            return .record([
                "ready": .bool(true),
                "hasCollectible": .bool(false),
                "isGift": .bool(false),
                "allowsTrading": .bool(false),
                "hasListing": .bool(false),
                "ownListing": .bool(false),
                "usesGlass": .bool(System.liquidGlass),
                "address": .string(""),
                "displayAddress": .string(""),
                "ownerDisplayAddress": .string(""),
                "walletAddress": .string(state.ownerAddress ?? ""),
                "needsTopUp": .bool(false),
                "transferRoute": .string("unavailable"),
                "titleSpans": .list([]),
                "titleSpoken": .string(""),
                "subtitle": .string(""),
                "subtitleSpans": .list([]),
                "giftStatusSpoken": .string(""),
                "giftStatusTextHeight": .double(0),
                "giftStatusTint": .list([]),
                "collectionUrl": .string(""),
                "description": .string(""),
                "descriptionSpans": .list([]),
                "giftLink": .string(""),
                "fragmentUrl": .string(""),
                "explorerUrl": .string(""),
                "displayedOnProfile": .null,
                "backdropImage": .string(""),
                "mediaKey": .string(""),
                "mediaSide": .int(136),
                "mediaY": .int(20),
                "titleTop": .double(0),
                "heroHeight": .double(0),
                "actionHeight": .double(60),
                "headerTint": .string(""),
                "actionTint": .string(""),
                "giftActionDarkInk": .bool(false),
                "actions": .list([]),
                "cardActions": .list([]),
                "tableColumnWidth": .double(0),
                "rows": .list([]),
            ])
        }

        let isGift = collectible.kind == .gift
        let listing = state.listing
        let ownListing = state.ownListing
        let showsStatusPill = listing != nil
        let allowsTrading = !environment.restrictsCollectibleTrading

        let subtitle: String?
        if let listing {
            if let price = listing.resellAmounts?.first(where: { $0.currency == .ton })?.amount.value, price > 0 {
                subtitle = L.star.nftOnSaleFor(formatGramsText(price, maxDecimalPositions: 9))
            } else {
                subtitle = L.wallet.collectibleDetailsControllerOnSale
            }
        } else {
            subtitle = collectible.kind == .other ? collectible.collectionName : nil
        }
        let trimmedSubtitle = subtitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let trimmedDescription = !isGift ? (collectible.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "") : ""

        let listingAction: WalletCollectibleActionRowItem.Action? = listing.map { _ in
            ownListing != nil ? .manageListing : .viewOnFragment
        }
        let actions: [WalletCollectibleActionRowItem.Action]
        if !allowsTrading {
            actions = state.cardActions
        } else if isGift {
            if let listingAction {
                actions = [listingAction] + state.cardActions
            } else {
                actions = state.cardActions.isEmpty ? [.transfer, .sell] : [.transfer] + state.cardActions
            }
        } else {
            actions = state.cardActions.isEmpty ? [.transfer, .sell] : [.transfer] + state.cardActions
        }

        let modalWidth: CGFloat = 400
        let mediaSide: CGFloat = isGift ? (showsStatusPill ? 122 : 136) : 164
        let giftCenterY: CGFloat = showsStatusPill ? 83 : 88
        let mediaY: Int = isGift ? Int(giftCenterY - mediaSide / 2) : 56
        let titleAttributed = walletCollectibleNameAttributedString(collectible.name, font: .medium(20))
        let captionWidth = max(1, contentWidth - 88)
        var giftTitleSpans: Value = .list([])
        var titleTop: CGFloat = 0
        var giftSubtitleHeight: CGFloat = 0
        var giftStatusSpans: Value = .list([])
        var giftStatusSpoken = ""
        if isGift {
            let giftTitle = NSMutableAttributedString(attributedString: titleAttributed)
            giftTitle.addAttribute(.foregroundColor, value: NSColor.white, range: NSRange(location: 0, length: giftTitle.length))
            if let range = collectible.name.range(of: "#[0-9]+$", options: .regularExpression) {
                let nsRange = NSRange(range, in: collectible.name)
                giftTitle.addAttribute(.foregroundColor, value: NSColor.white.withAlphaComponent(0.6), range: nsRange)
                if Int(collectible.name[range].dropFirst()) ?? 0 >= 1000 {
                    giftTitle.addAttribute(.font, value: NSFont.medium(15), range: nsRange)
                }
            }
            let titleLayout = WalletDetailsLoomLibrary.shape(giftTitle, width: captionWidth, lineLimit: 2, alignment: .center)
            if let titleLayout {
                giftTitleSpans = textRegistry.registerWalletSpans(titleLayout, id: "collectible-title")
            } else {
                textRegistry.unregister("collectible-title")
                if !collectible.name.isEmpty {
                    giftTitleSpans = .list(titleSpans(collectible.name, isGift: true))
                }
            }
            let titleCenterY: CGFloat = showsStatusPill ? 164 : 190
            titleTop = floorToScreenPixels(scale, titleCenterY - (titleLayout?.size.height ?? 0) / 2)
            if !trimmedSubtitle.isEmpty {
                let font: NSFont = showsStatusPill ? .normal(.short) : .normal(.text)
                let color: NSColor = showsStatusPill ? .white : .white.withAlphaComponent(0.6)
                let subtitle = NSAttributedString.initialize(string: trimmedSubtitle, color: color, font: font)
                giftStatusSpoken = TGUIKitAccessibility.spokenText(subtitle)
                if let layout = WalletDetailsLoomLibrary.shape(subtitle, width: captionWidth, lineLimit: showsStatusPill ? nil : 1, alignment: .center) {
                    giftStatusSpans = textRegistry.registerWalletSpans(layout, id: "collectible-subtitle")
                    giftSubtitleHeight = layout.size.height
                } else {
                    textRegistry.unregister("collectible-subtitle")
                }
            } else {
                textRegistry.unregister("collectible-subtitle")
            }
            textRegistry.unregister("collectible-description")
        }

        func plainSpans(_ text: NSAttributedString, id: String, lineLimit: Int? = nil, fallback: [Value] = []) -> Value {
            guard let layout = WalletDetailsLoomLibrary.shape(text, width: captionWidth, lineLimit: lineLimit, alignment: .center) else {
                textRegistry.unregister(id)
                return .list(fallback)
            }
            return textRegistry.registerWalletSpans(layout, id: id)
        }

        let tint = artwork.styleSource.map { theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.outer) & 0xffffff)) }
        let actionTint = artwork.styleSource.map { theme.contentFilter.apply(NSColor(rgb: UInt32(bitPattern: $0.inner) & 0xffffff)) }
        let resolvedActionTint = actionTint ?? walletClassicAccent
        let giftStatusColor = resolvedActionTint.usingColorSpace(.sRGB)
        let giftStatusTint = giftStatusColor.map { color in
            [color.redComponent, color.greenComponent, color.blueComponent, 0.55].map { Value.double(Double($0)) }
        } ?? []
        let giftActionDarkInk = resolvedActionTint.lightness > 0.8
        let headerTintHex = isGift ? walletCollectibleHexColor(tint ?? walletClassicAccent) : ""
        let actionTintHex = walletCollectibleHexColor(resolvedActionTint)

        let foreground: NSColor = isGift ? (giftActionDarkInk ? .black : .white) : walletClassicAccent
        let actionWidth = WalletCollectibleActionLayout.width(for: actions.count, at: contentWidth, gift: isGift)
        let actionLayouts = actions.map {
            WalletCollectibleActionLayout(title: $0.title, width: actionWidth, iconSize: $0.image?.size ?? .zero, gift: isGift, foreground: foreground)
        }
        let actionHeight = isGift ? max(60, actionLayouts.map(\.preferredGiftHeight).max() ?? 0) : 76
        var heroHeight: CGFloat = 0
        if isGift {
            heroHeight = showsStatusPill ? max(222, 199 + giftSubtitleHeight) : (trimmedSubtitle.isEmpty ? 220 : 248)
            if !actions.isEmpty {
                heroHeight += actionHeight + 10
            }
        }

        for action in WalletCollectibleActionRowItem.Action.allCases where !actions.contains(action) {
            textRegistry.unregister(WalletCollectibleActionLayout.registrationKey(id: action.rawValue))
        }
        let iconSuffix = isGift ? (giftActionDarkInk ? "black" : "white") : "accent"
        let actionRecords = zip(actions, actionLayouts).enumerated().map { index, pair in
            let (action, layout) = pair
            return layout.record(index: index, id: action.rawValue, icon: "icon.walletCollectible.\(action.rawValue).\(iconSuffix)", restricted: action == .restrictedColor,
                          gift: isGift, height: actionHeight, scale: scale, registry: textRegistry)
        }

        let displayAddress = WalletContext.transferAddress(from: collectible.address) ?? collectible.address
        var ownerDisplayAddress = ""
        var tableInputs: [TableRowInput] = [
            TableRowInput(id: "type", label: L.wallet.collectibleDetailsControllerType, value: walletCollectibleKindText(collectible.kind), isAddress: false, badge: nil, actionTitle: nil, tapKind: "", tapArg: ""),
            TableRowInput(id: "address", label: L.wallet.collectibleDetailsControllerAddress, value: displayAddress, isAddress: true, badge: nil, actionTitle: nil, tapKind: "copyAddress", tapArg: ""),
        ]
        if let collectionName = collectible.collectionName, !collectionName.isEmpty {
            let hasUrl = collectible.collectionUrl.map { !$0.isEmpty } ?? false
            tableInputs.append(TableRowInput(id: "collection", label: L.wallet.collectibleDetailsControllerCollection, value: collectionName, isAddress: false, badge: nil, actionTitle: nil, tapKind: hasUrl ? "openCollection" : "", tapArg: ""))
        }
        if isGift {
            let ownerAddress: String?
            if let ownListing {
                ownerAddress = (ownListing.isMySale ? collectible.nft?.ownerAddress : nil) ?? state.ownerAddress
            } else if case let .address(address) = listing?.owner {
                ownerAddress = address
            } else {
                ownerAddress = listing == nil ? state.ownerAddress : nil
            }
            if let ownerAddress {
                let address = WalletContext.transferAddress(from: ownerAddress) ?? ownerAddress
                ownerDisplayAddress = address
                let label = ownListing != nil ? L.wallet.collectibleDetailsControllerSellerAddress : L.wallet.collectibleDetailsControllerOwner
                tableInputs.append(TableRowInput(id: "owner", label: label, value: address, isAddress: true, badge: nil, actionTitle: nil, tapKind: "copyOwner", tapArg: ""))
            }
        }
        var remainingAttributeKeys = Set(collectible.attributes.keys)
        if isGift {
            let traitLabels: [String: String] = [
                "model": L.wallet.collectibleDetailsControllerModel,
                "symbol": L.wallet.collectibleDetailsControllerSymbol,
                "backdrop": L.wallet.collectibleDetailsControllerBackdrop,
            ]
            let canOpenTrait = state.uniqueGift != nil || collectible.nft?.gift != nil
            for key in walletCollectibleGiftTraitKeys {
                remainingAttributeKeys.remove(key)
                let trait = state.giftTraits[key]
                let value = trait?.name ?? collectible.attributes[key] ?? "—"
                let badge = trait?.rarity.map { environment.rarityBadge($0) }
                tableInputs.append(TableRowInput(id: "trait_\(key)", label: traitLabels[key] ?? key.capitalized, value: value, isAddress: false, badge: badge, actionTitle: nil, tapKind: canOpenTrait ? "openTrait" : "", tapArg: key))
            }
        }
        for key in remainingAttributeKeys.sorted() {
            tableInputs.append(TableRowInput(id: "attr_\(key)", label: key.capitalized, value: collectible.attributes[key] ?? "—", isAddress: false, badge: nil, actionTitle: nil, tapKind: "", tapArg: ""))
        }
        if isGift, let gift = state.uniqueGift {
            let formatter = NumberFormatter()
            formatter.numberStyle = .decimal
            let issued = formatter.string(from: NSNumber(value: gift.availability.issued)) ?? "\(gift.availability.issued)"
            let total = formatter.string(from: NSNumber(value: gift.availability.total)) ?? "\(gift.availability.total)"
            tableInputs.append(TableRowInput(id: "availability", label: L.gift.uniqueAvailability, value: L.gift.uniqueIssued("\(issued)/\(total)"), isAddress: false, badge: nil, actionTitle: nil, tapKind: "", tapArg: ""))
            if let value = state.giftValue {
                tableInputs.append(TableRowInput(id: "value", label: L.starGift.valueRowLabel, value: value, isAddress: false, badge: nil, actionTitle: L.generic.errorMoreInfo, tapKind: "openValue", tapArg: ""))
            }
        }
        let table = measuredTable(tableInputs, modalWidth: modalWidth, scale: scale)

        let needsTopUp: Bool
        if case .wallet = state.walletPhase, let balance = state.walletBalance, balance < 100_000_000 {
            needsTopUp = true
        } else {
            needsTopUp = false
        }
        let routeString: String
        switch walletCollectibleTransferRoute(state.walletPhase) {
        case .transfer: routeString = "transfer"
        case .restoreSigningAccess: routeString = "restoreSigningAccess"
        case .enterRecoveryPhrase: routeString = "enterRecoveryPhrase"
        case .unavailable: routeString = "unavailable"
        }

        let giftLink = (isGift ? collectible.giftSlug.map { "https://t.me/nft/\($0)" } : nil) ?? ""
        let fragmentUrl = walletCollectibleFragmentUrl(collectible) ?? ""
        let explorerUrl = walletCollectibleExplorerUrl(explorerUrl: state.explorerUrl, address: collectible.address) ?? ""
        let backdropImage = isGift && artwork.styleSource != nil
            ? "walletCollectible:backdrop:\(collectible.address):\(showsStatusPill ? 1 : 0):\(state.backdropRevision):\(state.themeRevision)"
            : ""
        let mediaKey = "walletCollectible:artwork:\(collectible.address):\(isGift ? 1 : 0):\(Int(mediaSide)):\(state.backdropRevision)"

        return .record([
            "ready": .bool(true),
            "hasCollectible": .bool(true),
            "isGift": .bool(isGift),
            "allowsTrading": .bool(allowsTrading),
            "hasListing": .bool(listing != nil),
            "ownListing": .bool(ownListing != nil),
            "usesGlass": .bool(System.liquidGlass),
            "address": .string(collectible.address),
            "displayAddress": .string(displayAddress),
            "ownerDisplayAddress": .string(ownerDisplayAddress),
            "walletAddress": .string(state.ownerAddress ?? ""),
            "needsTopUp": .bool(needsTopUp),
            "transferRoute": .string(routeString),
            "titleSpans": isGift ? giftTitleSpans : plainSpans(
                titleAttributed, id: "collectible-title", lineLimit: 2, fallback: collectible.name.isEmpty ? [] : titleSpans(collectible.name, isGift: false)
            ),
            "titleSpoken": .string(collectible.name),
            "subtitle": .string(trimmedSubtitle),
            "subtitleSpans": isGift ? giftStatusSpans : plainSpans(
                .initialize(string: trimmedSubtitle, color: theme.colors.grayText, font: .normal(.text)),
                id: "collectible-subtitle", lineLimit: 1
            ),
            "giftStatusSpoken": .string(giftStatusSpoken),
            "giftStatusTextHeight": .double(Double(giftSubtitleHeight)),
            "giftStatusTint": .list(giftStatusTint),
            "collectionUrl": .string(collectible.collectionUrl ?? ""),
            "description": .string(trimmedDescription),
            "descriptionSpans": isGift ? .list([]) : plainSpans(
                .initialize(string: trimmedDescription, color: theme.colors.grayText, font: .normal(.text)),
                id: "collectible-description"
            ),
            "giftLink": .string(giftLink),
            "fragmentUrl": .string(fragmentUrl),
            "explorerUrl": .string(explorerUrl),
            "displayedOnProfile": state.displayedOnProfile.map(Value.bool) ?? .null,
            "backdropImage": .string(backdropImage),
            "mediaKey": .string(mediaKey),
            "mediaSide": .int(Int(mediaSide)),
            "mediaY": .int(mediaY),
            "titleTop": .double(titleTop),
            "heroHeight": .double(heroHeight),
            "actionHeight": .double(actionHeight),
            "headerTint": .string(headerTintHex),
            "actionTint": .string(actionTintHex),
            "giftActionDarkInk": .bool(giftActionDarkInk),
            "actions": .list(actionRecords),
            "cardActions": .list(state.cardActions.map { .string($0.rawValue) }),
            "tableColumnWidth": .double(table.columnWidth),
            "rows": .list(table.values),
        ])
    }
}
