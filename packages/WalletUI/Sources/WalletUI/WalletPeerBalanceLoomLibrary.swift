import Cocoa
import TGUIKit
import TelegramContext
import Postbox
import TelegramCore
import SwiftSignalKit
import WalletContext
import InputDataUI
import LoomCore
import LoomUI
import LoomTelegram
import AppAnalytics

@available(macOS 10.15, *)
final class WalletPeerBalanceLoomLibrary {
    static let card = "walletPeerBalance:card"

    struct Configuration {
        let environment: LoomUIEnvironment
        let libraries: LoomLibraries
        let media: LoomNativeControlFactory
        let mediaMeasure: LoomNativeControlMeasure
        let cardHost: () -> WalletPeerBalanceCardHost?
    }

    struct Card: Equatable {
        var balance: Int64
        var fiatText: String?
        var name: String
        var address: String
    }

    private let context: (any AccountContextProtocol)?
    private var card = Card(balance: 0, fiatText: nil, name: "", address: "")
    private var stickers: [WalletContext.CardSticker] = []
    private var artworkDisposables: [String: Disposable] = [:]
    private weak var control: WalletPeerBalanceCardControl?

    private init(context: (any AccountContextProtocol)?) {
        self.context = context
    }

    deinit {
        for disposable in artworkDisposables.values {
            disposable.dispose()
        }
    }

    static func record(peerId: Int64, accountPeerId: Int64, walletAddress: String?, walletAvailable: Bool, name: String, balance: Int64?, address: String?) -> Value {
        return .record([
            "peerId": .int(Int(peerId)),
            "accountPeerId": .int(Int(accountPeerId)),
            "walletAddress": walletAddress.map(Value.string) ?? .null,
            "walletAvailable": .bool(walletAvailable),
            "name": .string(name),
            "balance": balance.map { .int(Int($0)) } ?? .null,
            "address": address.map(Value.string) ?? .null,
            "decimalSeparator": .string(walletDecimalSeparator),
            "groupingSeparator": .string(walletGroupingSeparator),
        ])
    }

    static func make(context: any AccountContextProtocol, baseEnvironment: LoomUIEnvironment, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer) -> Configuration {
        let session = WalletPeerBalanceLoomLibrary(context: context)
        let peerId = peer.id
        let accountPeerId = context.peerId
        let name = environment.peerTitle(peer, compact: false)
        let isOwnWallet = peerId == accountPeerId
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)

        libraries.implementSource("walletPeerBalance.state") { _, _, update in
            let cardSignal = context.engine.data.subscribe(TelegramEngine.EngineData.Item.Peer.CachedData(id: peerId))
            |> map { cachedData -> WalletCard? in
                return (cachedData as? CachedUserData)?.walletCard
            }
            |> distinctUntilChanged
            let disposable = combineLatest(queue: .mainQueue(), cardSignal, walletContext.state).start(next: { [weak session] walletCard, walletState in
                session?.update(walletCard: walletCard, walletState: walletState, name: name)
                let walletAvailable = WalletConfiguration.with(appConfiguration: context.appConfiguration).isAvailable
                update(record(peerId: peerId.toInt64(), accountPeerId: accountPeerId.toInt64(), walletAddress: walletState.walletAddress,
                              walletAvailable: walletAvailable, name: name, balance: walletCard?.balance, address: walletCard?.address))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("walletPeerBalance.openWallet") { _, _ in
            showWallet(context: context, environment: environment, walletContext: walletContext, for: context.window)
        }
        libraries.implementAction("walletPeerBalance.info") { _, _ in
            if let controller = WalletInfoController(context: context, environment: environment, walletContext: walletContext, mode: .wallet) {
                showModal(with: controller, for: context.window)
            }
        }
        libraries.implementAction("walletPeerBalance.send") { _, _ in
            showWalletSendMoney(context: context, environment: environment, walletContext: walletContext, peer: peer)
        }
        libraries.implementAction("walletPeerBalance.receive") { _, _ in
            let address = session.card.address
            guard !address.isEmpty else { return }
            if let controller = WalletReceiveController(context: context, environment: environment, walletContext: walletContext, address: address, isOwnWallet: isOwnWallet) {
                showModal(with: controller, for: context.window)
            }
        }
        return Configuration(environment: walletLoomEnvironment(baseEnvironment), libraries: libraries, media: session.media, mediaMeasure: measure, cardHost: { session.control?.host })
    }

    private static let measure: LoomNativeControlMeasure = { element, width in
        guard element.style.image == WalletPeerBalanceLoomLibrary.card else { return nil }
        return NSMakeSize(width, WalletHomeLoomMedia.cardHeight(width))
    }

    private var media: LoomNativeControlFactory {
        return { [weak self] element, changed in
            guard let self, element.kind == .media, element.style.image == WalletPeerBalanceLoomLibrary.card else { return nil }
            let control = WalletPeerBalanceCardControl(account: self.context?.account, receive: { changed(.bool(true)) })
            self.control = control
            self.apply()
            return control
        }
    }

    private func update(walletCard: WalletCard?, walletState: WalletContext.State, name: String) {
        let balance = walletCard?.balance ?? 0
        card = Card(balance: balance, fiatText: walletFiatText(walletState, balance: balance), name: name.uppercased(), address: walletCard?.address ?? "")
        let updated = (walletCard?.stickers ?? []).compactMap { WalletContext.CardSticker(serverSticker: $0, backgroundNftAddress: walletCard?.backgroundNft?.address) }
        stickers = updated
        if let context {
            let ids = Set(updated.map(\.gift.address))
            for (id, disposable) in artworkDisposables where !ids.contains(id) {
                disposable.dispose()
                artworkDisposables[id] = nil
            }
            for sticker in updated where artworkDisposables[sticker.gift.address] == nil {
                artworkDisposables[sticker.gift.address] = WalletCollectibleArtworks.shared.artwork(sticker.gift, context: context, modelFile: sticker.modelFile).start(next: { [weak self] _ in
                    self?.applyStickers()
                })
            }
        }
        apply()
    }

    private func apply() {
        control?.apply(card)
        applyStickers()
    }

    private func applyStickers() {
        guard let cardView = control?.host.card else { return }
        cardView.updateStickers(stickers, hidden: [])
        let source = stickers.last(where: { $0.style != nil })
        let pattern = source.flatMap { WalletCollectibleArtworks.shared.current($0.gift.address).pattern }
        cardView.setGiftStyle(from: source?.style, to: source?.style, origin: .zero, progress: 1, pattern: pattern)
    }
}

@available(macOS 10.15, *)
final class WalletPeerBalanceCardHost: NSView {
    let card = WalletCardView(frame: NSZeroRect)
    var data = WalletPeerBalanceLoomLibrary.Card(balance: 0, fiatText: nil, name: "", address: "")
    var press: (() -> Void)?
    var flightOffset: CGPoint = .zero {
        didSet { needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        addSubview(card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        let target = bounds.offsetBy(dx: flightOffset.x, dy: flightOffset.y)
        if card.frame != target {
            card.frame = target
            card.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
            card.layer?.position = CGPoint(x: target.midX, y: target.midY)
        }
    }

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .button }
    override func accessibilityChildren() -> [Any]? { nil }

    override func accessibilityLabel() -> String? {
        return walletTonAccessibilityText(formatTonAmountText(data.balance, maxDecimalPositions: 9))
    }

    override func accessibilityValue() -> Any? {
        let parts = [data.fiatText, data.name].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    override func accessibilityHelp() -> String? {
        return data.address.isEmpty ? nil : data.address
    }

    override func accessibilityPerformPress() -> Bool {
        press?()
        return true
    }
}

@available(macOS 10.15, *)
private final class WalletPeerBalanceCardControl: LoomNativeControl {
    let host = WalletPeerBalanceCardHost(frame: NSZeroRect)
    private var applied: WalletPeerBalanceLoomLibrary.Card?

    init(account: Account?, receive: @escaping () -> Void) {
        host.card.receiveAction = receive
        host.press = receive
        host.card.stickerDragAllowed = {
            return false
        }
        host.card.stickerTracking = { [weak card = host.card] id, _ in
            if let account {
                card?.playSticker(id, account: account, grow: 1.22)
            }
            return true
        }
    }

    var view: NSView { host }

    func apply(_ card: WalletPeerBalanceLoomLibrary.Card) {
        guard card != applied else { return }
        applied = card
        host.data = card
        host.card.update(balance: card.balance, fiatText: card.fiatText, name: card.name, address: card.address, animated: false)
        host.needsLayout = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@available(macOS 10.15, *)
public func showWalletPeerBalance(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil) {
    showWalletPeerBalance(context: context, environment: environment, walletContext: walletContext, peer: peer, morphSource: morphSource, analyticsContext: Analytics.shared.unresolvedContext())
}

@available(macOS 10.15, *)
public func showWalletPeerBalance(context: any AccountContextProtocol, environment: WalletUIEnvironment, walletContext: WalletContext, peer: Peer, morphSource: (() -> NSView?)? = nil, analyticsContext: AnalyticsContext) {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peer.id, inherited: analyticsContext)
    guard let controller = WalletPeerBalanceController(context: context, environment: environment, walletContext: walletContext, peer: peer, source: morphSource?(), analyticsContext: origin) else { return }
    let presentation = origin.beginPresentation()
    let onDeinit = controller.onDeinit
    controller.onDeinit = {
        onDeinit?()
        presentation.end()
    }
    showModal(with: controller, for: context.window, animated: false, animationType: .none, morphSource: { nil })
}

@available(macOS 10.15, *)
public func preloadWalletPeerCard(context: any AccountContextProtocol, card: WalletCard) {
    var addresses = Set<String>()
    for serverSticker in card.stickers.prefix(10) {
        guard let sticker = WalletContext.CardSticker(serverSticker: serverSticker, backgroundNftAddress: card.backgroundNft?.address), addresses.insert(sticker.gift.address).inserted else {
            continue
        }
        WalletCollectibleArtworks.shared.preload(sticker.gift, context: context, modelFile: sticker.modelFile)
    }
}
