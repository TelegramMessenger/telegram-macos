import Cocoa
import LoomAppKit
import SwiftSignalKit
import TelegramCore
import TelegramContext
import TelegramTheme
import TelegramUtils
import InputDataUI
import WalletContext
import LoomCore
import LoomTelegram
import Postbox
import LoomUI

@available(macOS 10.15, *)
struct WalletCollectibleDetailsState: Equatable {
    var collectible: WalletContext.Collectible?
    var currentAddress: String { collectible?.address ?? "" }
    var uniqueGift: StarGift.UniqueGift?
    var ownListing: StarGift.UniqueGift?
    var listed = false
    struct Card: Equatable {
        let hasSticker: Bool
        let hasStyle: Bool
        let colorRestricted: Bool
        let canApplyColor: Bool
    }
    var card: Card?
    var backdropRevision: Int = 0
    var heroModelShown: String?
    var heroDeparted: String?
    var themeRevision: Int = 0
    var backingScale: CGFloat?
}

@available(macOS 10.15, *)
public final class WalletCollectibleAssets {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    let cardStage: WalletCollectablesStage?

    let statePromise: ValuePromise<WalletCollectibleDetailsState>
    let stateValue: Atomic<WalletCollectibleDetailsState>
    private var usernameSelection: (address: String, name: String, previous: PeerId?, peers: [PeerId])?
    public let disposables = DisposableSet()
    public let loadMoreDisposable = MetaDisposable()
    private let artworkDisposable = MetaDisposable()
    private let restoreDisposable = MetaDisposable()
    private let valueDisposable = MetaDisposable()
    private let restoreAuthorization: WalletFlowAuthorization

    public private(set) var isActive = true
    private(set) var artwork = WalletCollectibleArtwork()
    public var colorCollectionGifts: [String: StarGift.Gift] = [:]
    weak var modal: LoomScreenModal?
    private weak var giftModel: WalletCollectibleModelHost?
    private var giftModelAddress: String?
    private var artworkAddress: String?
    weak var lottiePlayer: WalletCollectibleLottieLayer?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, cardStage: WalletCollectablesStage?) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.cardStage = cardStage
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        let initialState = WalletCollectibleDetailsState(collectible: collectible)
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        [artworkDisposable, loadMoreDisposable, restoreDisposable, valueDisposable].forEach { disposables.add($0) }
    }

    deinit { deactivate() }

    var window: Window { walletUIWindow(context, modal) }

    func deactivate() {
        isActive = false
        disposables.dispose()
        restoreAuthorization.end()
    }

    func updateState(_ mutate: (inout WalletCollectibleDetailsState) -> Void) {
        statePromise.set(stateValue.modify { current in
            var updated = current
            mutate(&updated)
            return updated
        })
    }

    func updateBackingScale(from window: NSWindow?) {
        guard isActive, let window else { return }
        let scale = window.backingScaleFactor
        updateState { $0.backingScale = scale }
    }

    func start() {
        let backingObserver = NotificationCenter.default.addObserver(forName: NSWindow.didChangeBackingPropertiesNotification, object: nil, queue: .main) { [weak self] notification in
            guard let self, let window = notification.object as? NSWindow, window === modal?.modal?.window else { return }
            updateBackingScale(from: window)
        }
        disposables.add(ActionDisposable { NotificationCenter.default.removeObserver(backingObserver) })

        disposables.add((appearanceSignal |> deliverOnMainQueue).start(next: { [weak self] _ in self?.updateState { $0.themeRevision += 1 } }))
    }

    public var selection: ((Int?) -> Void)?
    public var selected: WalletContext.Collectible? { stateValue.with { $0.collectible } }
    public var visualAssets: Signal<LoomRecord, NoError> {
        statePromise.get() |> map { [weak self] state -> LoomRecord in
            guard let self else { return [:] }
            let scale = state.backingScale ?? modal?.modal?.window.backingScaleFactor ?? System.backingScale
            let gift = state.uniqueGift ?? state.collectible?.nft?.gift
            return ["hasChance": .bool((gift?.craftChancePermille ?? state.collectible?.nft?.gift?.craftChancePermille) != nil),
                    "minted": .bool(gift?.giftAddress != nil), "mintedFirst": .bool(context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false)),
                    "themeRevision": .int(state.themeRevision), "backdropRevision": .int(state.backdropRevision),
                    "hasBackdrop": .bool(artwork.styleSource != nil), "hasArt": .bool(artwork.art != nil),
                    "modelAddress": state.heroModelShown.map(Value.string) ?? .null, "departedAddress": state.heroDeparted.map(Value.string) ?? .null,
                    "hasPhoto": .bool(state.collectible.map { walletCollectibleWebFile($0.image) != nil } ?? false),
                    "style": walletCollectibleStyleColors(artwork), "contentFilter": walletContentFilterRecord(theme.contentFilter),
                    "tradingRestricted": .bool(environment.restrictsCollectibleTrading), "scale": .double(Double(scale)),
                    "card": state.card.map { ["hasSticker": .bool($0.hasSticker), "hasStyle": .bool($0.hasStyle),
                        "colorRestricted": .bool($0.colorRestricted), "canApplyColor": .bool($0.canApplyColor)] } ?? .null]
        }
    }

    public func configure(_ config: WalletConfiguration) {
        cardStage?.updateConfiguration(config)
        refreshCardActions()
    }

    public func display(_ item: WalletContext.Collectible, gift: StarGift.UniqueGift?, listed: Bool, own: StarGift.UniqueGift?, reload: Bool) {
        updateState {
            if $0.currentAddress != item.address {
                $0.heroModelShown = nil
                $0.heroDeparted = nil
            }
            $0.collectible = item
            $0.uniqueGift = gift
            $0.listed = listed
            $0.ownListing = own
        }
        if reload { fetchArtwork() } else { refreshCardActions() }
    }

    func refreshCardActions() {
        updateState { current in
            if let gift = current.collectible, let cardStage, cardStage.canCustomizeCard(for: gift.address) {
                let sticker = cardStage.cardSticker(for: gift.address)
                current.card = .init(hasSticker: sticker != nil, hasStyle: sticker?.style != nil,
                                     colorRestricted: cardStage.isColorRestricted(for: gift.address), canApplyColor: cardStage.canApplyColor(for: gift.address))
            } else {
                current.card = nil
            }
        }
    }

    private func fetchArtwork() {
        artworkDisposable.set(nil)
        artwork = WalletCollectibleArtwork()
        artworkAddress = nil
        if let gift = selected {
            let address = gift.address
            artworkDisposable.set((WalletCollectibleArtworks.shared.artwork(gift, context: context)
            |> deliverOnMainQueue).start(next: { [weak self] artwork in
                guard let self, self.selected?.address == address else { return }
                self.artwork = artwork
                self.artworkAddress = address
                if self.giftModelAddress == address, let data = artwork.modelFile, let file = walletDecodedMediaFile(data) {
                    self.giftModel?.set(file)
                }
                self.updateState { $0.backdropRevision += 1 }
                self.refreshCardActions()
            }))
        }
        refreshCardActions()
    }

    private func presentTransfer(_ current: WalletContext.Collectible, call: LoomCall, event: String) {
        LoomScreens.present("wallet.recipient", context: context, native: ["wallet": walletContext, "environment": environment, "mode": WalletRecipientMode.collectible(current), "success": {
            call.send(event, [.string(current.address)])
        } as () -> Void], window: window)
    }

    public func transfer(call: LoomCall, event: String) {
        let state = stateValue.with { $0 }
        guard isActive, !environment.restrictsCollectibleTrading, !state.listed, let current = state.collectible else { return }
        if case .wallet = walletContext.stateValue.phase,
           let balance = walletContext.stateValue.balance.currentValue, balance < 100_000_000 {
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
                guard self.isActive, !state.listed, let updated = state.collectible, updated.address == current.address else { return }
                self.presentTransfer(updated, call: call, event: event)
            }, failed: {}))
        case .enterRecoveryPhrase:
            LoomScreens.present("wallet.import", context: context, native: ["wallet": walletContext, "mode": WalletImportMode.enterRecoveryPhrase], window: window)
        case .unavailable:
            break
        }
    }

    public func openTopUp(walletAddress: String) {
        guard isActive, case let .wallet(info) = walletContext.stateValue.phase, info.address == walletAddress else { return }
        LoomScreens.present("wallet.receive", context: context, state: ["address": .string(info.address)], native: ["environment": environment, "wallet": walletContext], window: window)
    }

    public func openOwnListing() {
        guard isActive, !environment.restrictsCollectibleTrading, let gift = stateValue.with({ $0.ownListing }) else { return }
        environment.openGiftListing(gift)
    }

    public func openTrait(_ key: String) {
        guard isActive, ["model", "backdrop", "symbol"].contains(key), let gift = stateValue.with({ $0.uniqueGift ?? $0.collectible?.nft?.gift }) else { return }
        LoomScreens.open("stars.gift_model_builder", context: context, state: ["sectionName": .string(key)], native: ["gift": StarGift.unique(gift)], presentation: .modal)
    }

    public func openValue(call: LoomCall, event: String) {
        let shown = { call.send(event, []) }
        guard let gift = stateValue.with({ $0.uniqueGift }) else { return shown() }
        valueDisposable.set(environment.openGiftValue(gift, shown: shown))
    }

    public func performCardAction(color: Bool, delay: Double, call: LoomCall, event: String) {
        guard let gift = stateValue.with({ $0.collectible }) else { return }
        if let source = call.origin as? LoomView, let hero = source.element(id: "collectible_model"),
           cardStage?.placeFromDetails(gift.address, color: color, source: source, sourceRect: source.rect(of: hero)) == true {
            updateState { $0.heroDeparted = gift.address }
            call.send(event, [])
        } else {
            call.send(event, [])
            let stage = cardStage
            let address = gift.address
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) {
                stage?.menuAction(address, color: color)
            }
        }
    }

    public func openColorCollection(_ key: String) {
        guard let gift = colorCollectionGifts[key] else { return }
        environment.openGiftStore(gift)
    }

    func makeGiftModel(address: String) -> WalletCollectibleModelHost? {
        guard let collectible = selected, collectible.kind == .gift, collectible.address == address else { return nil }
        let model = WalletCollectibleModelHost(account: context.account, preservesPlaybackOnResize: true)
        model.contentShown = { [weak self] model in
            guard let self, self.giftModel === model else { return }
            self.updateState { state in
                if state.currentAddress == address { state.heroModelShown = address }
            }
        }
        giftModel = model
        giftModelAddress = address
        if artworkAddress == address { model.set(artwork.modelFile.flatMap(walletDecodedMediaFile)) }
        return model
    }

    func replayGiftModel(address: String) {
        if giftModelAddress == address { giftModel?.replay() }
    }

    func artImage(for name: String) -> CGImage? {
        let address = stateValue.with { $0.currentAddress }
        guard name.hasPrefix("walletCollectible:art:\(address):"), let inset = name.split(separator: ":").last.flatMap({ Double($0) }) else { return nil }
        return artwork.artInset == inset ? artwork.art : WalletCollectibleArtworks.shared.art(address, inset: inset)
    }

    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, collectible: WalletContext.Collectible, cardStage: WalletCollectablesStage?) -> (layers: LoomHostedLayerFactory, images: LoomImageSource, modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal, deactivate: () -> Void) {
        let session = WalletCollectibleAssets(context: context, environment: environment, walletContext: walletContext, collectible: collectible, cardStage: cardStage)
        let images = LoomImagePipeline()
        images.register("walletCollectible:backdrop:") { [weak session] name, size, scale, deliver in
            let center = name.split(separator: ":").dropFirst(2).first.flatMap { Double($0) }
            deliver(session.flatMap { session in center.flatMap { walletCollectibleBackdropImage(artwork: session.artwork, centerY: CGFloat($0), size: size, scale: scale) } }, false)
            return nil
        }

        images.register("walletCollectible:art:", baking: { [weak session] name, _, _, _, deliver in
            deliver(session?.artImage(for: name), true)
            return nil
        })
        images.register("walletCollectible:photo:") { [weak session] _, size, scale, deliver in
            guard let session, let collectible = session.selected, collectible.kind != .gift, let file = walletCollectibleWebFile(collectible.image) else {
                deliver(nil, true)
                return nil
            }
            return walletCollectiblePhoto(file, context: context, environment: environment, size: size, scale: scale, corners: LoomImageOptions(), actualDimensions: true, deliver: deliver)
        }

        let layers: LoomHostedLayerFactory = { [weak session] element in
            let prefix = "walletCollectible:model:"
            if element.style.image.hasPrefix(prefix) {
                return session?.makeGiftModel(address: String(element.style.image.dropFirst(prefix.count)))
            }
            guard let session, let current = session.selected, current.kind != .gift,
                  let file = walletCollectibleWebFile(current.lottie),
                  element.style.image == "walletCollectible:lottie:\(current.address):\(file.resource.id.stringRepresentation)" else { return nil }
            let address = current.address
            let host = WalletCollectibleLottieLayer(context: context, file: file, synchronous: true, cacheKey: { data in
                "wallet_collectible_hero_\(address)_\(data.hashValue)"
            })
            session.lottiePlayer = host
            return host
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomScreenModal = { [weak session] screen, interactions, size in
            let modal = LoomScreenModal(screen, modalInteractions: interactions, size: size)
            if let session { _ = screen.hostObject("collectible") { session } }
            session?.modal = modal
            screen.onEvent = { [weak session] event, args in
                if event == "replayCollectibleGift", let address = args.first?.text { session?.replayGiftModel(address: address) }
                if event == "replayCollectibleLottie" { session?.lottiePlayer?.replay() }
            }
            modal.onAppear = { [weak session] modal in
                session?.updateBackingScale(from: modal.modal?.window)
            }
            return modal
        }

        session.start()
        return (layers, images, modal, { session.deactivate() })
    }
}

@available(macOS 10.15, *)
extension WalletCollectibleAssets {
    private struct Target: LoomEncodableRecord { let id, title: String }
    private struct Targets: LoomEncodableRecord {
        let current: String?
        let profile: String
        let chats, bots: [Target]
    }

    public func usernameTargets(_ username: String, _ call: LoomCall) {
        guard isActive, !environment.restrictsCollectibleTrading,
              let item = self.selected, item.kind == .username, !username.isEmpty,
              [username.lowercased(), username.lowercased() + ".t.me"].contains(item.name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()) else { return call.reply(.null) }
        usernameSelection = nil
        let peers = context.engine.peers
        disposables.add((combineLatest(peers.getCollectibleUsernameInfo(username: username), peers.adminedPublicChannels(), peers.getPossibleStarRefBotTargets())
        |> take(1) |> deliverOnMainQueue).start(next: { [weak self] info, channels, users in
            guard let self, self.isActive, let info, self.selected?.address == item.address else { return call.reply(.null) }
            let profile = self.context.peerId
            let bots = info.isBotAllowed ? users.filter { ($0._asPeer() as? TelegramUser)?.botInfo != nil } : []
            let chats = channels.map(\.peer)
            self.usernameSelection = (item.address, username, info.assignedToPeerId, [profile] + (chats + bots).map(\.id))
            func target(_ peer: EnginePeer) -> Target { Target(id: String(peer.id.toInt64()), title: self.environment.peerTitle(peer._asPeer(), compact: false)) }
            call.reply(Targets(current: info.assignedToPeerId.map { String($0.toInt64()) } ?? (info.isAssignedToMyWallet ? "wallet" : nil),
                               profile: String(profile.toInt64()), chats: chats.map(target), bots: bots.map(target)))
        }))
    }

    public func assignUsername(_ username: String, _ target: String, _ call: LoomCall) {
        guard isActive, let usernameSelection, usernameSelection.name == username, self.selected?.address == usernameSelection.address else { return call.reply(.null) }
        let peer = usernameSelection.peers.first { String($0.toInt64()) == target }
        guard target == "wallet" || peer != nil else { return call.reply(.null) }
        self.usernameSelection = nil
        call.waiveTimeout()
        disposables.add((self.context.engine.peers.assignCollectibleUsername(username: username, to: peer, previousPeerId: usernameSelection.previous)
        |> deliverOnMainQueue).start(next: { [weak self] result in
            switch result {
            case .assigned: call.reply("assigned")
            case let .wallet(address, payload, amount):
                guard let self, peer == nil, self.isActive, self.selected?.address == usernameSelection.address,
                      WalletContext.isSelfTransfer(recipient: address, walletAddress: usernameSelection.address) else { return call.reply(.null) }
                let wallet = self.walletContext
                self.disposables.add((wallet.whenIdle { wallet.prepareUsernameBinding(nftAddress: address, payload: payload, amount: amount, applicationName: "@" + username, domain: "fragment.com") }
                |> deliverOnMainQueue).start(next: { [weak self] prepared in
                    guard let self, self.isActive, self.selected?.address == usernameSelection.address else {
                        wallet.discardUsernameBinding(prepared)
                        return call.reply(.null)
                    }
                    var submitted = false
                    var approvalDismiss: (() -> Void)?
                    func cancel() {
                        guard !submitted else { return }
                        submitted = true
                        wallet.discardUsernameBinding(prepared)
                        call.reply("cancelled")
                    }
                    guard let approval = WalletTonConnectController(context: self.context, environment: self.environment, walletContext: wallet, subject: .operation(prepared.request), approve: { [weak self] finish in
                        guard let self, self.isActive, self.selected?.address == usernameSelection.address else {
                            cancel()
                            approvalDismiss?()
                            return
                        }
                        guard !submitted else { return }
                        submitted = true
                        _ = (wallet.submitUsernameBinding(prepared) |> deliverOnMainQueue).startStandalone(error: { error in
                            finish(.failure(error))
                            approvalDismiss?()
                            call.reply(error == .authorizationCancelled ? "cancelled" : "failed")
                        }, completed: {
                            finish(.success(()))
                            call.reply("submitted")
                        })
                    }, cancelled: cancel, closed: cancel) else { return cancel() }
                    approvalDismiss = approval.1
                    LoomScreens.present(approval.0, for: self.window)
                }, error: { _ in call.reply(.null) }))
            }
        }, error: { error in
            switch error {
            case .activeLimitReached: call.reply("limit")
            case .floodWait: call.reply("flood")
            case .generic: call.reply(.null)
            }
        }))
    }

    public func craftCollectible(_ address: String, _ call: LoomCall) {
        guard isActive, !environment.restrictsCollectibleTrading else { return }
        let state = stateValue.with { $0 }
        guard let item = state.collectible, item.kind == .gift, item.address == address, !state.listed,
              let gift = state.uniqueGift ?? item.nft?.gift, gift.slug == item.giftSlug,
              let chance = gift.craftChancePermille ?? item.nft?.gift?.craftChancePermille,
              gift.giftAddress == nil || context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false) else { return }
        let window = self.window, context = self.context
        moveCraftGift(context: context, environment: environment, wallet: walletContext, collectible: item, gift: gift.withCraftChancePermille(chance), window: window) { updated in
            call.send("craftReady", [])
            AppActions.perform(.walletOpenGiftCraft, context, (updated, window))
        }
    }
}
