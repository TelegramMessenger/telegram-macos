import Cocoa
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramContext
import TelegramTheme
import LottiePlayer
import Localization
import HiddenChatHooks
import PeerAvatarHooks
import InputDataUI
import WalletContext
import LoomCore
import LoomUI
import LoomTelegram

@available(macOS 10.15, *)
final class WalletRecipientSession {
    let context: any AccountContextProtocol
    let environment: WalletUIEnvironment
    let walletContext: WalletContext
    let mode: WalletRecipientMode
    let initialAmount: Int64?
    let transferAnimation: WalletSendTransferAnimation?
    let onSuccess: (() -> Void)?
    let avatars: any FeaturePeerAvatarSource

    private let actionsDisposable = DisposableSet()
    private let resolveDisposable = MetaDisposable()
    private let searchDisposable = MetaDisposable()
    private let remoteSearchDisposable = MetaDisposable()
    private let peerAddressDisposable = MetaDisposable()
    let statePromise: ValuePromise<WalletRecipientState>
    let stateValue: Atomic<WalletRecipientState>
    private var searchRevision = 0
    private var openedCollectiblePreview = false
    private weak var sendPage: LoomScreenController?
    weak var modal: LoomModalController?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, mode: WalletRecipientMode, initialAmount: Int64?, transferAnimation: WalletSendTransferAnimation?, onSuccess: (() -> Void)?, avatars: any FeaturePeerAvatarSource) {
        self.context = context
        self.environment = environment
        self.walletContext = walletContext
        self.mode = mode
        self.initialAmount = initialAmount
        self.transferAnimation = transferAnimation
        self.onSuccess = onSuccess
        self.avatars = avatars
        let initialState = WalletRecipientState()
        self.statePromise = ValuePromise(initialState, ignoreRepeated: true)
        self.stateValue = Atomic(value: initialState)
        actionsDisposable.add(resolveDisposable)
        actionsDisposable.add(searchDisposable)
        actionsDisposable.add(remoteSearchDisposable)
        actionsDisposable.add(peerAddressDisposable)
    }

    deinit {
        actionsDisposable.dispose()
    }

    var window: Window {
        return walletUIWindow(context, modal)
    }

    func updateState(_ f: (WalletRecipientState) -> WalletRecipientState) {
        statePromise.set(stateValue.modify(f))
    }

    private func walletUsers(_ peers: [EnginePeer]) -> Signal<([EnginePeer], [PeerId: String]), NoError> {
        let candidates = Array(peers.prefix(100))
        guard !candidates.isEmpty else {
            return .single(([], [:]))
        }
        return context.engine.wallet.getUserAddresses(userIds: candidates.map { $0.id }, force: false)
        |> map { addresses -> ([EnginePeer], [PeerId: String]) in
            var addressByPeer: [PeerId: String] = [:]
            for entry in addresses {
                let address = entry.address.trimmingCharacters(in: .whitespacesAndNewlines)
                if !address.isEmpty, let userId = entry.userId as PeerId? {
                    addressByPeer[userId] = address
                }
            }
            return (candidates.filter { addressByPeer[$0.id] != nil }, addressByPeer)
        }
        |> `catch` { _ in Signal<([EnginePeer], [PeerId: String]), NoError>.single((candidates, [:])) }
    }

    func loadRecentPeers() {
        let context = self.context
        actionsDisposable.add((context.engine.messages.chatList(group: .root, count: 100)
        |> take(1)
        |> map { chatList -> [EnginePeer] in
            let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
            var seen = Set<PeerId>()
            var peers: [EnginePeer] = []
            for item in chatList.items.reversed() where visibility.isVisible(item.renderedPeer.peerId) {
                guard case let .user(user) = item.renderedPeer.chatMainPeer else {
                    continue
                }
                guard user.canBeDirectRecipient(accountPeerId: context.peerId), seen.insert(user.id).inserted else {
                    continue
                }
                peers.append(.user(user))
            }
            return peers
        }
        |> mapToSignal { [weak self] peers in
            self?.walletUsers(peers) ?? .complete()
        }
        |> deliverOnMainQueue).start(next: { [weak self] peers, addresses in
            self?.updateState { current in
                var current = current
                current.recentPeers = peers
                current.peerAddresses.merge(addresses, uniquingKeysWith: { $1 })
                return current
            }
        }))
    }

    private func updateSearch(_ query: String) {
        searchRevision += 1
        let revision = searchRevision
        searchDisposable.set(nil)
        remoteSearchDisposable.set(nil)
        var searches = false
        updateState { current in
            var current = current
            searches = current.beginSearch(query)
            return current
        }
        guard searches else {
            return
        }
        let context = self.context
        searchDisposable.set((context.engine.contacts.searchLocalPeers(query: query.lowercased())
        |> map { results -> [EnginePeer] in
            let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
            return results.compactMap { $0.chatMainPeer }.filter { walletRecipientIsEligiblePeer($0, accountPeerId: context.peerId) && visibility.isVisible($0.id) }
        }
        |> mapToSignal { [weak self] peers in
            self?.walletUsers(peers) ?? .complete()
        }
        |> deliverOnMainQueue).start(next: { [weak self] peers, addresses in
            guard let self, self.searchRevision == revision else {
                return
            }
            self.updateState { current in
                var current = current
                current.finishLocalSearch(peers)
                current.peerAddresses.merge(addresses, uniquingKeysWith: { $1 })
                return current
            }
        }))
        remoteSearchDisposable.set((Signal<Void, NoError>.single(Void())
        |> delay(0.4, queue: .mainQueue())
        |> mapToSignal { _ in
            return context.engine.contacts.searchRemotePeers(query: query)
        }
        |> map { local, global -> [EnginePeer] in
            let visibility = FeatureHiddenChatsHooks.context(for: context.account).current
            return (local + global).map(\.peer).filter { walletRecipientIsEligiblePeer($0, accountPeerId: context.peerId) && visibility.isVisible($0.id) }
        }
        |> mapToSignal { [weak self] peers in
            self?.walletUsers(peers) ?? .complete()
        }
        |> deliverOnMainQueue).start(next: { [weak self] peers, addresses in
            guard let self, self.searchRevision == revision else {
                return
            }
            self.updateState { current in
                var current = current
                current.finishRemoteSearch(peers)
                current.peerAddresses.merge(addresses, uniquingKeysWith: { $1 })
                return current
            }
        }))
    }

    func updateAddress(_ value: String) {
        let value = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard stateValue.with({ $0.address }) != value else {
            return
        }
        resolveDisposable.set(nil)
        updateSearch(value)
        var revision = 0
        updateState { current in
            var current = current
            current.address = value
            current.resolved = nil
            current.owner = nil
            current.resolveFailed = false
            current.isResolving = !value.isEmpty
            current.resolveRevision += 1
            revision = current.resolveRevision
            return current
        }
        guard !value.isEmpty else {
            return
        }
        let context = self.context
        let walletContext = self.walletContext
        let recipient: Signal<WalletContext.ResolvedTransferRecipient?, WalletContext.WalletError>
        if let address = walletSendRecipientAddress(value) {
            recipient = .single(WalletContext.ResolvedTransferRecipient(address: address, displayName: nil))
        } else {
            recipient = Signal<Void, WalletContext.WalletError>.single(Void())
            |> delay(0.4, queue: .mainQueue())
            |> mapToSignal { _ in
                return walletContext.resolveTransferRecipient(value)
            }
        }
        resolveDisposable.set((recipient
        |> mapToSignal { recipient -> Signal<(WalletContext.ResolvedTransferRecipient?, WalletAddressOwner?), WalletContext.WalletError> in
            guard let recipient else {
                return .single((nil, nil))
            }
            return walletAddressOwner(context: context, address: recipient.address)
            |> timeout(5.0, queue: .mainQueue(), alternate: .single(nil))
            |> map { owner -> (WalletContext.ResolvedTransferRecipient?, WalletAddressOwner?) in
                guard let owner, walletRecipientIsEligiblePeer(owner.peer, accountPeerId: context.peerId) else {
                    return (recipient, nil)
                }
                return (recipient, owner)
            }
            |> castError(WalletContext.WalletError.self)
        }
        |> deliverOnMainQueue).start(next: { [weak self] recipient, owner in
            guard let self, self.stateValue.with({ $0.resolveRevision }) == revision else {
                return
            }
            self.updateState { current in
                var current = current
                current.isResolving = false
                current.resolved = recipient
                current.owner = owner
                current.resolveFailed = recipient == nil
                return current
            }
        }, error: { [weak self] _ in
            guard let self, self.stateValue.with({ $0.resolveRevision }) == revision else {
                return
            }
            self.updateState { current in
                var current = current
                current.isResolving = false
                current.resolveFailed = true
                return current
            }
        }))
    }

    func openSendStep(_ address: String?, _ publicKey: Data?, _ peer: Peer?, _ isTypedRecipient: Bool, amount: Int64?, comment: String?) {
        guard sendPage == nil, let modal else {
            return
        }
        let environment = self.environment
        let window = self.window
        let opensRecipientChat = walletRecipientSendOpensChat(hasPeer: peer != nil, address: address)
        guard let page = makeWalletSendPresentation(context: context, environment: environment, walletContext: walletContext, initialAddress: address, initialRecipientPublicKey: publicKey, peer: peer, initialAmount: isTypedRecipient ? amount ?? initialAmount : nil, initialComment: isTypedRecipient ? comment : nil, transferAnimation: opensRecipientChat ? nil : transferAnimation, completed: opensRecipientChat ? peer.map { walletOpenRecipientChat(environment: environment, window: window, peerId: $0.id) } : nil, parent: modal) as? LoomScreenController else {
            return
        }
        page.onClose = { [weak self, weak page] in
            if let page, self?.sendPage === page {
                self?.sendPage = nil
            }
        }
        sendPage = page
        modal.push(page, animated: true)
    }

    func openCollectiblePreview(_ address: String, _ recipientPeer: EnginePeer?, _ collectible: WalletContext.Collectible) {
        guard !openedCollectiblePreview, let modal else {
            return
        }
        openedCollectiblePreview = true
        let targetWindow = window
        modal.closeDirectly()
        if let controller = WalletTransactionController(context: context, environment: environment, walletContext: walletContext, subject: .collectiblePreview(address: address, recipientPeer: recipientPeer, collectible: collectible), onSuccess: onSuccess) {
            showModal(with: controller, for: targetWindow)
        }
    }

    func openRecipient(_ recipient: WalletContext.ResolvedTransferRecipient, _ owner: WalletAddressOwner?, amount: Int64?, comment: String?) {
        switch walletRecipientDestination(mode: mode, address: recipient.address, publicKey: owner?.publicKey) {
        case let .send(address, publicKey):
            openSendStep(address, publicKey, owner?.peer._asPeer(), true, amount: amount, comment: comment)
        case let .collectiblePreview(address, collectible):
            openCollectiblePreview(address, owner?.peer, collectible)
        }
    }

    func selectPeer(_ selectedPeer: EnginePeer) {
        guard stateValue.with({ $0.resolvingPeerId == nil }) else {
            return
        }
        guard case let .collectible(collectible) = mode else {
            openSendStep(nil, nil, selectedPeer._asPeer(), false, amount: nil, comment: nil)
            return
        }
        updateState { current in
            var current = current
            current.resolvingPeerId = selectedPeer.id
            return current
        }
        peerAddressDisposable.set((context.engine.wallet.getUserAddresses(userIds: [selectedPeer.id], force: true)
        |> map { addresses -> String? in
            walletRecipientPeerAddress(addresses, peerId: selectedPeer.id)
        }
        |> `catch` { _ in Signal<String?, NoError>.single(nil) }
        |> deliverOnMainQueue).start(next: { [weak self] (address: String?) in
            guard let self, self.stateValue.with({ $0.resolvingPeerId == selectedPeer.id }) else {
                return
            }
            self.updateState { current in
                var current = current
                current.resolvingPeerId = nil
                return current
            }
            if let address {
                self.openCollectiblePreview(address, selectedPeer, collectible)
            } else {
                self.environment.showModalText(for: self.window, text: L.wallet.recipientControllerUnknownError)
            }
        }))
    }

    func moveToGifts(restrictsTrading: Bool) -> (() -> Void)? {
        guard let (collectible, slug) = mode.giftForMove(restrictsTrading: restrictsTrading) else {
            return nil
        }
        let context = self.context
        let environment = self.environment
        let walletContext = self.walletContext
        return {
            walletMoveCollectibleToGifts(context: context, environment: environment, walletContext: walletContext, collectible: collectible, slug: slug, name: collectible.name, window: context.window)
        }
    }

    func deposit() {
        guard let address = depositAddress else { return }
        if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: address) {
            showModal(with: controller, for: window)
        }
    }

    var depositAddress: String? {
        guard case let .wallet(info) = walletContext.stateValue.phase else { return nil }
        return info.address
    }

    func peer(_ id: String) -> EnginePeer? {
        let state = stateValue.with { $0 }
        return walletMatchingPeers(state).first { String($0.id.toInt64()) == id }
    }

    func record(_ state: WalletRecipientState) -> Value {
        var peers = walletMatchingPeers(state).map { $0._asPeer() }
        if let owner = state.owner {
            peers.append(owner.peer._asPeer())
        }
        avatars.update(peers)
        return WalletRecipientLoomLibrary.record(state)
    }
}

@available(macOS 10.15, *)
enum WalletRecipientLoomLibrary {
    static func make(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, initialQuery: String?, initialAmount: Int64?, mode: WalletRecipientMode, transferAnimation: WalletSendTransferAnimation?, onSuccess: (() -> Void)?) -> (libraries: LoomLibraries, images: LoomImageSource, state: [String: Value], modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController) {
        let libraries = LoomLibraries([LoomTelegramLibraries.walletRecipient])
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: images())
        let session = WalletRecipientSession(context: context, environment: environment, walletContext: walletContext, mode: mode, initialAmount: initialAmount, transferAnimation: transferAnimation, onSuccess: onSuccess, avatars: avatars)
        let restrictsTrading = environment.restrictsCollectibleTrading
        let moveToGifts = session.moveToGifts(restrictsTrading: restrictsTrading)

        implementPure(libraries, depositAddress: { session.depositAddress })

        libraries.implementSource("walletRecipient.state") { _, _, update in
            let disposable = session.statePromise.get().start(next: { [weak session] state in
                guard let session else { return }
                update(session.record(state))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("walletRecipient.update") { args, _ in
            session.updateAddress(args.first?.text ?? "")
        }
        libraries.implementAction("walletRecipient.select") { args, _ in
            guard let peer = session.peer(args.first?.text ?? "") else { return }
            session.selectPeer(peer)
        }
        libraries.implementAction("walletRecipient.open") { args, _ in
            let state = session.stateValue.with { $0 }
            guard let resolved = state.resolved else { return }
            let amount = args.count > 0 ? args[0].asInt.map(Int64.init) : nil
            let comment = args.count > 1 ? args[1].asString : nil
            session.openRecipient(resolved, state.owner, amount: amount, comment: comment)
        }
        libraries.implementAction("walletRecipient.submit") { _, call in
            call.send("continue", [])
        }
        libraries.implementAction("walletRecipient.close") { _, call in
            call.send("dismiss", [])
        }
        libraries.implementAction("walletRecipient.deposit") { _, _ in
            session.deposit()
        }
        libraries.implementAction("walletRecipient.moveToGifts") { _, _ in
            moveToGifts?()
        }

        session.loadRecentPeers()
        let parsed = initialQuery.flatMap { $0.isEmpty ? nil : walletParseRecipient($0) }
        let state = initialState(parsed, mode: mode, restrictsTrading: restrictsTrading)
        if let parsed {
            session.updateAddress(parsed.address)
        }

        let modal: (LoomScreenController, ModalInteractions?, NSSize) -> LoomModalController = { [weak session] screen, interactions, size in
            let modal = WalletTransferLoomModalController(screen, modalInteractions: interactions, size: size)
            session?.modal = modal
            return modal
        }
        return (libraries, avatars, state, modal)
    }

    static func record(_ state: WalletRecipientState) -> Value {
        func peers(_ peers: [EnginePeer]) -> Value {
            .list(peers.map { peerRecord($0, address: state.peerAddresses[$0.id]) })
        }
        let recipient = state.resolved.map { resolved in
            Value.record([
                "address": .string(resolved.address),
                "displayName": resolved.displayName.map(Value.string) ?? .null,
                "peer": state.owner.map { peerRecord($0.peer, address: resolved.address) } ?? .null,
            ])
        }
        return .record([
            "address": .string(state.address),
            "resolving": .bool(state.isResolving),
            "resolveFailed": .bool(state.resolveFailed),
            "searchingLocal": .bool(state.isSearchingLocalPeers),
            "searchingRemote": .bool(state.isSearchingRemotePeers),
            "recipient": recipient ?? .null,
            "recent": peers(state.recentPeers ?? []),
            "local": peers(state.localSearchResults),
            "remote": peers(state.remoteSearchResults),
            "resolvingPeerId": state.resolvingPeerId.map { .string(String($0.toInt64())) } ?? .null,
        ])
    }

    private static func peerRecord(_ peer: EnginePeer, address: String?) -> Value {
        .record([
            "id": .string(String(peer.id.toInt64())),
            "title": .string(peer._asPeer().displayTitle),
            "username": peer.addressName.map(Value.string) ?? .null,
            "address": address.map(Value.string) ?? .null,
            "avatar": .string(FeaturePeerAvatars.name(peer.id)),
        ])
    }

    static func initialState(_ parsed: WalletParsedRecipient?, mode: WalletRecipientMode, restrictsTrading: Bool) -> [String: Value] {
        var state: [String: Value] = [:]
        if case let .collectible(item) = mode {
            state["collectible"] = .record([
                "isGift": .bool(item.kind == .gift),
                "slug": item.giftSlug.map(Value.string) ?? .null,
                "restrictsTrading": .bool(restrictsTrading),
            ])
        }
        if let parsed {
            state["address"] = .string(parsed.address)
            state["query"] = .string(parsed.address.trimmingCharacters(in: .whitespacesAndNewlines))
            state["amount"] = parsed.amount.map { .int(Int($0)) } ?? .null
            state["comment"] = parsed.comment.map(Value.string) ?? .null
        }
        return state
    }

    static func implementPure(_ libraries: LoomLibraries, depositAddress: @escaping () -> String?) {
        libraries.implement("walletRecipient.parseLink") { args in
            let parsed = walletParseRecipient(args.first?.text ?? "")
            return .record([
                "address": .string(walletFilteredRecipientInput(parsed.address)),
                "amount": parsed.amount.map { .int(Int($0)) } ?? .null,
                "comment": parsed.comment.map(Value.string) ?? .null,
            ])
        }
        libraries.implement("walletRecipient.lines") { args in
            .list((args.first?.text ?? "").components(separatedBy: .newlines).map(Value.string))
        }
        libraries.implement("walletRecipient.querySyntax") { args in
            let query = args.first?.text ?? ""
            let workchain = query.firstIndex(of: ":").flatMap { Int(query[..<$0]) }
            return .record([
                "workchain": workchain.map(Value.int) ?? .null,
                "hasWhitespace": .bool(query.unicodeScalars.contains(where: CharacterSet.whitespacesAndNewlines.contains)),
            ])
        }
        libraries.implement("walletRecipient.transferAddress") { args in
            WalletContext.transferAddress(from: args.first?.text ?? "").map(Value.string) ?? .null
        }
        libraries.implement("walletRecipient.depositAddress") { _ in
            depositAddress().map(Value.string) ?? .null
        }
    }

    static func images() -> LoomImageSource {
        let pipeline = LoomImagePipeline()
        pipeline.register("walletRecipient:") { name, _, _, deliver in
            switch name {
            case "walletRecipient:gifts":
                deliver(walletMoveActionIcon("Wallet_MoveToGifts", diameter: 30).flatMap(flippedVertically), true)
            case "walletRecipient:ton":
                deliver(NSImage(named: "Wallet_Ton")?.precomposed(), true)
            case "walletRecipient:showMore":
                deliver(TelegramThemeHooks.shared.image(.iconSearchArrow).precomposed(walletClassicAccent, flipVertical: true), true)
            default:
                deliver(nil, true)
            }
            return nil
        }
        return pipeline
    }

    private static func flippedVertically(_ image: CGImage) -> CGImage? {
        generateImage(NSMakeSize(CGFloat(image.width), CGFloat(image.height)), contextGenerator: { size, context in
            context.clear(size.bounds)
            context.translateBy(x: 0, y: size.height)
            context.scaleBy(x: 1, y: -1)
            context.draw(image, in: size.bounds)
        }, scale: 1)
    }

    static let media: LoomNativeControlFactory = { element, _ in
        guard element.style.image == "walletRecipient:noResults" else { return nil }
        return WalletRecipientNoResultsControl()
    }
}

private final class WalletRecipientNoResultsControl: LoomNativePlaybackControl {
    private static let size = NSMakeSize(148, 148)
    private let player = LottiePlayerView(frame: NSRect(origin: .zero, size: WalletRecipientNoResultsControl.size))
    private var didStartAnimation = false
    var view: NSView { player }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
    }

    func setPlayable(_ playable: Bool) {
        if playable {
            startAnimationIfNeeded()
        } else {
            player.set(nil)
            didStartAnimation = false
        }
    }

    private func startAnimationIfNeeded() {
        guard !didStartAnimation, let url = Bundle.module.url(forResource: "ChatListNoResults", withExtension: "tgs"), let data = try? Data(contentsOf: url) else { return }
        didStartAnimation = true
        player.set(LottieAnimation(compressed: data, key: .init(key: .bundle("WalletChatListNoResults"), size: Self.size), cachePurpose: .none, playPolicy: .onceEnd))
    }
}
