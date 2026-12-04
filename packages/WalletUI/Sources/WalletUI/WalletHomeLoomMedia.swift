import Cocoa
import TelegramContext
import WalletContext
import CurrencyFormat
import LoomCore
import LoomUI

@available(macOS 10.15, *)
final class WalletHomeLoomMedia {
    static let card = "wallet.card"
    static let collectiblePrefix = "wallet.collectible:"
    static let transferPrefix = "wallet.transfer:"

    struct Card: Equatable {
        var balance: Int64
        var fiatText: String?
        var name: String
        var address: String
    }

    private let context: any AccountContextProtocol
    private let environment: WalletUIEnvironment
    let stage: WalletCollectablesStage
    private let receive: ((() -> NSView?)?) -> Void
    private let openCollectible: (WalletContext.Collectible) -> Void
    private let cardDidLayout: (WalletCardView) -> Void

    private(set) var cardData = Card(balance: 0, fiatText: nil, name: "", address: "")
    private(set) var collectibleItems: [String: WalletContext.Collectible] = [:]
    private var gridView: WalletCollectablesGridView?
    private var collectibleOrder: [String] = []
    var gridHost: (() -> NSView?)?
    private var transferAnimations: [String: WalletPendingTransferAnimation] = [:]
    private weak var cardControl: CardControl?
    var onCollapseFraction: ((CGFloat) -> Void)?

    init(context: any AccountContextProtocol, environment: WalletUIEnvironment, stage: WalletCollectablesStage, receive: @escaping ((() -> NSView?)?) -> Void, openCollectible: @escaping (WalletContext.Collectible) -> Void, cardDidLayout: @escaping (WalletCardView) -> Void) {
        self.context = context
        self.environment = environment
        self.stage = stage
        self.receive = receive
        self.openCollectible = openCollectible
        self.cardDidLayout = cardDidLayout
    }

    var cardView: WalletCardView? {
        cardControl?.host.card
    }

    func update(card: Card) {
        guard card != cardData else { return }
        cardData = card
        cardControl?.apply(card, animated: true)
    }

    func update(collectibles: [WalletContext.Collectible]) {
        let items = Dictionary(collectibles.map { ($0.address, $0) }, uniquingKeysWith: { first, _ in first })
        let order = collectibles.map(\.address)
        guard items != collectibleItems || order != collectibleOrder else { return }
        collectibleItems = items
        collectibleOrder = order
        gridView?.order = order
        gridView?.update(collectibles: items, context: context, environment: environment)
    }

    private var grid: WalletCollectablesGridView {
        if let gridView {
            if gridView.superview == nil {
                gridHost?()?.addSubview(gridView)
            }
            return gridView
        }
        let grid = WalletCollectablesGridView(stage: stage)
        grid.order = collectibleOrder
        gridView = grid
        gridHost?()?.addSubview(grid)
        return grid
    }

    func refreshCollectibleVisibility() {
        gridView?.refreshVisibility()
    }

    func removeGrid() {
        gridView?.removeFromSuperview()
        gridView = nil
    }

    func update(transferAnimations: [String: WalletPendingTransferAnimation]) {
        self.transferAnimations = transferAnimations
    }

    var media: LoomNativeControlFactory {
        return { [weak self] element, _ in
            guard let self, element.kind == .media else { return nil }
            switch element.style.image {
            case WalletHomeLoomMedia.card:
                let control = CardControl(session: self)
                self.cardControl = control
                return control
            default:
                if element.style.image.hasPrefix(WalletHomeLoomMedia.collectiblePrefix) {
                    let address = String(element.style.image.dropFirst(WalletHomeLoomMedia.collectiblePrefix.count))
                    guard let collectible = self.collectibleItems[address] else { return nil }
                    return CollectibleControl(session: self, collectible: collectible)
                }
                if element.style.image.hasPrefix(WalletHomeLoomMedia.transferPrefix) {
                    let id = String(element.style.image.dropFirst(WalletHomeLoomMedia.transferPrefix.count))
                    guard let animation = self.transferAnimations[id] else { return nil }
                    return TransferControl(animation: animation)
                }
                return nil
            }
        }
    }

    var measure: LoomNativeControlMeasure {
        return { element, width in
            guard element.style.image == WalletHomeLoomMedia.card else { return nil }
            return NSMakeSize(width, WalletHomeLoomMedia.cardHeight(width))
        }
    }

    static func cardHeight(_ width: CGFloat) -> CGFloat {
        return ceil(width * walletCardReferenceSize.height / walletCardReferenceSize.width)
    }

    static func collapseFraction(offset: CGFloat, cardHeight: CGFloat) -> CGFloat {
        let distance = cardHeight + 12
        return distance > 0 ? offset / distance : 0
    }

    fileprivate func receive(from card: WalletCardView?) {
        receive({ [weak card] in card })
    }

    fileprivate func didLayout(_ card: WalletCardView) {
        cardDidLayout(card)
    }

    fileprivate func collapsed(_ fraction: CGFloat) {
        onCollapseFraction?(fraction)
    }

    fileprivate func open(_ collectible: WalletContext.Collectible) {
        openCollectible(collectible)
    }

    fileprivate func makeTile(_ collectible: WalletContext.Collectible) -> WalletCollectibleTileView {
        let tile = WalletCollectibleTileView(collectible)
        tile.open = { [weak self] in self?.open($0) }
        tile.update(collectible: collectible, context: context, environment: environment)
        grid.register(tile)
        return tile
    }

    fileprivate func refresh(_ tile: WalletCollectibleTileView) {
        guard let collectible = collectibleItems[tile.id] else { return }
        tile.update(collectible: collectible, context: context, environment: environment)
    }
}

@available(macOS 10.15, *)
private final class TransferControl: LoomNativeControl {
    private let overlay = WalletTransferOverlayView(frame: .zero)
    private let animation: WalletPendingTransferAnimation

    init(animation: WalletPendingTransferAnimation) {
        self.animation = animation
        animation.bind(overlay: overlay)
    }

    deinit {
        animation.unbind(overlay: overlay)
    }

    var view: NSView { overlay }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {}
}

@available(macOS 10.15, *)
private final class WalletCardLoomHost: NSView {
    let card = WalletCardView(frame: NSZeroRect)
    var onLayout: ((WalletCardView) -> Void)?
    var data = WalletHomeLoomMedia.Card(balance: 0, fiatText: nil, name: "", address: "")
    var press: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.zPosition = 10
        addSubview(card)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        if card.frame != bounds {
            card.frame = bounds
        }
        card.layoutSubtreeIfNeeded()
        onLayout?(card)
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
private final class CardControl: LoomNativeControl {
    let host = WalletCardLoomHost(frame: NSZeroRect)
    private var applied: WalletHomeLoomMedia.Card?
    private var offset: Double = .nan
    private weak var session: WalletHomeLoomMedia?

    init(session: WalletHomeLoomMedia) {
        self.session = session
        host.onLayout = { [weak session, weak self] card in
            session?.didLayout(card)
            self?.applyCollapse()
        }
        host.card.receiveAction = { [weak session, weak host] in
            session?.receive(from: host?.card)
        }
        host.press = { [weak session, weak host] in
            session?.receive(from: host?.card)
        }
        apply(session.cardData, animated: false)
    }

    var view: NSView { host }

    func apply(_ card: WalletHomeLoomMedia.Card, animated: Bool) {
        guard card != applied else { return }
        applied = card
        host.data = card
        host.card.update(balance: card.balance, fiatText: card.fiatText, name: card.name, address: card.address, animated: animated)
        host.needsLayout = true
    }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        let value = element.style.value
        guard value != offset else { return }
        offset = value
        applyCollapse()
    }

    private func applyCollapse() {
        guard !offset.isNaN, host.bounds.height > 0 else { return }
        let fraction = WalletHomeLoomMedia.collapseFraction(offset: CGFloat(offset), cardHeight: host.bounds.height)
        host.card.updateScrollCollapse(fraction: fraction)
        session?.collapsed(fraction)
    }
}

@available(macOS 10.15, *)
private final class CollectibleControl: LoomNativeControl {
    private let tile: WalletCollectibleTileView
    private weak var session: WalletHomeLoomMedia?
    private var appliedTheme: Int?

    init(session: WalletHomeLoomMedia, collectible: WalletContext.Collectible) {
        self.session = session
        self.tile = session.makeTile(collectible)
    }

    var view: NSView { tile }

    func update(_ element: Element, theme: LoomTheme, animated: Bool) {
        guard appliedTheme != theme.identity else { return }
        appliedTheme = theme.identity
        session?.refresh(tile)
    }
}
