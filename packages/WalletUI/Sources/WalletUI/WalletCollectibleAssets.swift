import Foundation; import PlatformServices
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
    var usernameInfo: TelegramCollectibleItemInfo?
    var assignedTitle: String?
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
public final class WalletCollectibleAssets: LoomScreenLibrary {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    public let walletContext: WalletContext
    let cardStage: WalletCollectablesStage?

    let statePromise: ValuePromise<WalletCollectibleDetailsState>
    let stateValue: Atomic<WalletCollectibleDetailsState>
    private let paymentObserver = MetaDisposable()
    private var usernameSelection: (address: String, name: String, previous: PeerId?, peers: [PeerId], bots: Set<PeerId>, botAllowed: Bool)?
    public let disposables = DisposableSet()
    public let loadMoreDisposable = MetaDisposable()
    private let usernameLookup = MetaDisposable()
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

    init?(_ arguments: LoomScreenArguments) {
        guard let context = arguments.context, let walletContext: WalletContext = arguments.native("wallet"),
              let environment: WalletUIEnvironment = arguments.native("environment"), let collectible: WalletContext.Collectible = arguments.native("collectible") else { return nil }
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        cardStage = arguments.native("stage")
        self.restoreAuthorization = WalletFlowAuthorization(walletContext: walletContext, reason: walletRestoreFlowReason)

        let initialState = WalletCollectibleDetailsState(collectible: collectible)
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        [paymentObserver, usernameLookup, artworkDisposable, loadMoreDisposable, restoreDisposable, valueDisposable].forEach { disposables.add($0) }
    }

    deinit { close() }

    var window: Window { walletUIWindow(context, modal) }

    public func close() {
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

    func updateBackingScale(from window: PlatformWindow?) {
        guard isActive, let window else { return }
        let scale = window.backingScaleFactor
        updateState { $0.backingScale = scale }
    }

    func start() {
        let backingObserver = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.windowDidChangeBacking), object: nil, queue: .main) { [weak self] notification in
            guard let self, let window = notification.object as? PlatformWindow, window === modal?.modal?.window else { return }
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
            let scale = state.backingScale ?? (modal?.modal?.window as PlatformWindow?)?.backingScaleFactor ?? System.backingScale
            let gift = state.uniqueGift ?? state.collectible?.nft?.gift
            let info = state.usernameInfo
            let colors = info?.backdrop.map { backdrop in
                [backdrop.centerColor, backdrop.edgeColor, backdrop.patternColor].map { Value.string(String(format: "#%06X", $0 & 0xffffff)) }
            }
            let destination = info?.assignedToPeerId.map { String($0.toInt64()) } ?? (info?.isAssignedToMyWallet == true ? "wallet" : nil)
            return ["purchaseDate": info.map { .int(Int($0.purchaseDate)) } ?? .null,
                    "cryptoAmount": info.map { .string(String($0.cryptoCurrencyAmount)) } ?? .null,
                    "fiatAmount": info.map { .string(String($0.currencyAmount)) } ?? .null, "ownerAddress": info?.ownerAddress.map(Value.string) ?? .null,
                    "currency": info.map { .string($0.currency) } ?? .null, "cryptoCurrency": info.map { .string($0.cryptoCurrency) } ?? .null,
                    "current": destination.map(Value.string) ?? .null, "currentTitle": state.assignedTitle.map(Value.string) ?? .null,
                    "usernameColors": colors.map(Value.list) ?? .null, "isViewer": false, "profile": .string(String(self.context.peerId.toInt64())),
                    "hasChance": .bool((gift?.craftChancePermille ?? state.collectible?.nft?.gift?.craftChancePermille) != nil),
                    "minted": .bool(gift?.giftAddress != nil), "mintedFirst": .bool(context.appConfiguration.getBoolValue("stargifts_craft_minted_first_source", orElse: false)),
                    "revision": .int(artwork.revision),
                    "hasBackdrop": .bool(artwork.styleSource != nil), "hasArt": .bool(artwork.art != nil),
                    "modelAddress": state.heroModelShown.map(Value.string) ?? .null, "departedAddress": state.heroDeparted.map(Value.string) ?? .null,
                    "hasPhoto": .bool(state.collectible.map { walletCollectibleWebFile($0.image) != nil } ?? false),
                    "style": ((try? LoomValueEncoder.encode(artwork.shades)) ?? .null), "contentFilter": ((try? LoomValueEncoder.encode(theme.contentFilter)) ?? .null),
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
                $0.usernameInfo = nil
                $0.assignedTitle = nil
                $0.heroModelShown = nil
                $0.heroDeparted = nil
            }
            $0.collectible = item
            $0.uniqueGift = gift
            $0.listed = listed
            $0.ownListing = own
        }
        if reload { fetchArtwork(); loadUsername(item) } else { refreshCardActions() }
    }

    private func loadUsername(_ item: WalletContext.Collectible) {
        usernameLookup.set(nil)
        guard item.kind == .username else { return }
        var name = item.name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@"))
        if name.lowercased().hasSuffix(".t.me") { name.removeLast(5) }
        guard !name.isEmpty else { return }
        let engine = context.engine, username = name
        WalletUsernameBotPayments.resume(context: context, username: username)
        usernameLookup.set((engine.peers.getCollectibleUsernameInfo(username: username)
        |> mapToSignal { info -> Signal<(TelegramCollectibleItemInfo?, EnginePeer?), NoError> in
            guard let id = info?.assignedToPeerId else { return .single((info, nil)) }
            return engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: id))
            |> mapToSignal { peer -> Signal<(TelegramCollectibleItemInfo?, EnginePeer?), NoError> in
                if let peer { return .single((info, peer)) }
                return engine.peers.resolvePeerByName(name: username, referrer: nil)
                |> map { result in
                    if case let .result(found) = result, found?.id == id { return (info, found) }
                    return (info, nil)
                }
            }
        } |> deliverOnMainQueue).start(next: { [weak self] info, peer in
            guard let self, self.isActive, self.selected?.address == item.address else { return }
            let title = peer.map { self.environment.peerTitle($0._asPeer(), compact: false) }
            self.updateState { $0.usernameInfo = info; $0.assignedTitle = title }
        }))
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
        } as () -> Void], source: (call.origin as? LoomView).map { .element("action_transfer", in: $0) } ?? .automatic, window: window)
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

    public func bind(_ screen: inout LoomScreenConfiguration) {
        let images = LoomImagePipeline()
        let item: (String) -> WalletContext.Collectible? = { [weak self] address in self?.selected.flatMap { $0.address == address ? $0 : nil } }
        WalletCollectibleImages.register(images, context: context, environment: environment, item: item)

        let layers: LoomHostedLayerFactory = { [weak self] element in
            let prefix = "walletCollectible:model:"
            if element.style.image.hasPrefix(prefix) {
                return self?.makeGiftModel(address: String(element.style.image.dropFirst(prefix.count)))
            }
            guard let self, let host = WalletCollectibleImages.lottie(element, context: context, synchronous: true, item: item) else { return nil }
            lottiePlayer = host
            return host
        }

        start()
        (screen.layers, screen.images) = (layers, images)
    }


    public func attach(_ screen: LoomScreenController) {
        _ = screen.hostObject("collectible") { self }
        modal = screen.hostModal
        screen.onEvent = { [weak self, weak screen, context, environment, walletContext] event, args in
            if event == "openUsernameRecipient", let item = self?.selected, item.kind == .username {
                LoomScreens.present("wallet.recipient", context: context, native: ["environment": environment, "wallet": walletContext, "collectible": item], source: screen?.loomView.map { .element(args.first?.text ?? "action_assignUsername", in: $0) } ?? .automatic, onResult: { [weak screen] result in
                    if let values = result.asList { screen?.handle("refreshAssignment", values) }
                })
            }
            if event == "replayCollectibleGift", let address = args.first?.text { self?.replayGiftModel(address: address) }
            if event == "replayCollectibleLottie" { self?.lottiePlayer?.replay() }
        }
        modal?.onAppear = { [weak self] in self?.updateBackingScale(from: $0.modal?.window) }
    }
}

@available(macOS 10.15, *)
extension WalletCollectibleAssets {
    private struct Target: LoomEncodableRecord {
        let id, title, avatar: String
        let group: Bool
        let count: Int?
        let username: String?
    }
    private struct Targets: LoomEncodableRecord {
        let current, currentTitle, pending: String?
        let profile, profileTitle, profileAvatar, walletAddress: String
        let botAllowed: Bool
        let chats, bots: [Target]
    }

    private func observePayment(_ payment: WalletUsernameBotPayments?, address: String, call: LoomCall) {
        guard let payment else { return }
        paymentObserver.set((payment.results |> take(1)).start(next: { [weak self] result in
            guard let self, self.isActive, self.selected?.address == address else { return }
            if result == "assigned" { self.selection?(nil) }
            call.send("usernameResolved", [.string(result), .string(payment.username), .string(payment.bot)])
        }))
    }

    public func usernameTargets(_ username: String, _ call: LoomCall) {
        guard isActive, !environment.restrictsCollectibleTrading,
              let item = self.selected, item.kind == .username, !username.isEmpty,
              [username.lowercased(), username.lowercased() + ".t.me"].contains(item.name.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()) else { return call.reply(.null) }
        usernameSelection = nil
        let peers = context.engine.peers, profile = context.peerId
        let personal = context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: profile))
        disposables.add((combineLatest(peers.getCollectibleUsernameInfo(username: username), peers.adminedPublicChannels(), peers.getPossibleStarRefBotTargets(), personal, WalletUsernameBotPayments.load(context, username))
        |> take(1) |> deliverOnMainQueue).start(next: { [weak self] info, channels, users, account, payment in
            guard let self, self.isActive, let info, self.selected?.address == item.address else { return call.reply(.null) }
            let bots = users.filter { ($0._asPeer() as? TelegramUser)?.botInfo != nil }
            let chats = channels.map(\.peer)
            self.usernameSelection = (item.address, username, info.assignedToPeerId, [profile] + (chats + bots).map(\.id), Set(bots.map(\.id)), info.isBotAllowed)
            func title(_ peer: EnginePeer) -> String { self.environment.peerTitle(peer._asPeer(), compact: false) }
            func target(_ peer: EnginePeer, count: Int?) -> Target {
                let id = String(peer.id.toInt64())
                var group = false
                if case let .channel(channel) = peer, case .group = channel.info { group = true }
                return Target(id: id, title: title(peer), avatar: id, group: group, count: count, username: peer.addressName)
            }
            self.observePayment(payment, address: item.address, call: call)
            let current = ([account].compactMap { $0 } + chats + bots).first { $0.id == info.assignedToPeerId }
            call.reply(Targets(current: info.assignedToPeerId.map { String($0.toInt64()) } ?? (info.isAssignedToMyWallet ? "wallet" : nil),
                               currentTitle: current.map(title) ?? self.stateValue.with { $0.usernameInfo?.assignedToPeerId == info.assignedToPeerId ? $0.assignedTitle : nil }, pending: payment?.bot, profile: String(profile.toInt64()), profileTitle: account.map(title) ?? "",
                               profileAvatar: String(profile.toInt64()), walletAddress: self.walletContext.stateValue.walletAddress ?? "", botAllowed: info.isBotAllowed,
                               chats: channels.map { target($0.peer, count: $0.subscriberCount) }, bots: bots.map { target($0, count: nil) }))
        }))
    }

    static func confirmBinding(_ call: LoomCall, target: String, amount: Int64, cost: Int64, rates: Value, window: Window, completion: @escaping (Bool) -> Void) {
        guard let view = call.origin as? LoomView,
              view.handle("usernameBinding", [.string(target), .int(Int(amount)), .int(Int(cost)), rates]),
              let spec = view.runtime.value(of: "bindingAlert"), spec != .null else { return completion(false) }
        LoomAsk.present(for: window, spec: spec, appName: "Telegram", images: view.images) { completion(LoomAskAnswer($0).ok) }
    }

    private static func bindingError(_ error: WalletContext.WalletError) -> Value {
        if case let .insufficientBalance(required) = error { return .string("insufficient:\(required)") }
        return error == .authorizationCancelled ? "cancelled" : "failed"
    }

    public func assignUsername(_ username: String, _ target: String, _ call: LoomCall) {
        guard isActive, let usernameSelection, usernameSelection.name == username, self.selected?.address == usernameSelection.address else { return call.reply(.null) }
        let peer = usernameSelection.peers.first { String($0.toInt64()) == target }
        guard target == "wallet" || peer != nil else { return call.reply(.null) }
        let bot = peer.flatMap { usernameSelection.bots.contains($0) ? $0 : nil }
        guard WalletUsernameBotPayments.pending(context, username) == nil else { return call.reply("pending") }
        call.waiveTimeout()
        let assignment = context.engine.peers.assignCollectibleUsername(username: username, to: peer, previousPeerId: peer == nil ? nil : usernameSelection.previous)
        disposables.add((assignment
        |> deliverOnMainQueue).start(next: { [weak self] result in
            switch result {
            case .assigned:
                if self?.selected?.address == usernameSelection.address { self?.selection?(nil) }
                call.reply("assigned")
            case let .wallet(address, payload, amount):
                guard let self, self.isActive, self.selected?.address == usernameSelection.address, amount > 0, !payload.isEmpty,
                      peer == nil ? WalletContext.isSelfTransfer(recipient: address, walletAddress: usernameSelection.address) : bot != nil && !usernameSelection.botAllowed else { return call.reply(.null) }
                let wallet = self.walletContext
                self.disposables.add((wallet.whenIdle { wallet.prepareUsernameBinding(nftAddress: address, payload: payload, amount: amount, applicationName: "@" + username, domain: "fragment.com") }
                |> deliverOnMainQueue).start(next: { [weak self] prepared in
                    guard let self, self.isActive, self.selected?.address == usernameSelection.address else {
                        wallet.discardUsernameBinding(prepared)
                        return call.reply(.null)
                    }
                    guard let cost = bot == nil ? prepared.totalCost : prepared.fee else {
                        wallet.discardUsernameBinding(prepared)
                        return call.reply(.null)
                    }
                    Self.confirmBinding(call, target: target, amount: amount, cost: cost, rates: walletFiatRates(wallet.stateValue), window: self.window) { [weak self] approved in
                        guard approved, let self, self.isActive, self.selected?.address == usernameSelection.address else {
                            wallet.discardUsernameBinding(prepared)
                            return call.reply("cancelled")
                        }
                        guard WalletUsernameBotPayments.pending(self.context, username) == nil else {
                            wallet.discardUsernameBinding(prepared)
                            return call.reply("pending")
                        }
                        let payment = bot.map { WalletUsernameBotPayments.reserve(self.context, username, $0.toInt64()) }
                        self.observePayment(payment, address: usernameSelection.address, call: call)
                        let persisted = payment?.persist(self.context.engine) ?? .complete()
                        _ = (persisted |> castError(WalletContext.WalletError.self) |> deliverOnMainQueue
                        |> then(wallet.submitUsernameBinding(prepared)) |> deliverOnMainQueue).startStandalone(error: { error in
                            if error == .network, let payment {
                                payment.poll()
                                call.reply("pending")
                            } else {
                                payment?.end()
                                call.reply(Self.bindingError(error))
                            }
                        }, completed: {
                            payment?.poll()
                            call.reply(payment == nil ? "submitted" : "pending")
                        })
                    }
                }, error: { call.reply(Self.bindingError($0)) }))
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
