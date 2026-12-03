import AlertsUI
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import HostedRows
import TGUIKit
import UniqueGiftBackground

public final class TransferUniqueGiftHeaderItem: HostedRowItem {
    private let _height: CGFloat

    public override var height: CGFloat { _height }

    public override var instantlyResize: Bool { true }

    public override var canBeAnchor: Bool { false }

    public enum TransferType: Equatable {
        case buy(onlyTon: Bool)
        case transfer
        case sell
        case resetTheme
        case onchainConfirmation(String)
    }

    private(set) var inputs: GiftTransferHeaderLoomLibrary.Inputs
    let close: (() -> Void)?
    private let callback: (CurrencyAmount.Currency) -> Void

    var buyForSelected: CurrencyAmount.Currency {
        inputs.buyForSelected
    }

    public func toggleBuySelected() {
        switch inputs.buyForSelected {
        case .stars:
            inputs.buyForSelected = .ton
        case .ton:
            inputs.buyForSelected = .stars
        }
        callback(inputs.buyForSelected)
        self.redraw(animated: true)
    }

    public init(_ initialSize: NSSize, stableId: AnyHashable, gift: StarGift.UniqueGift, toPeer: EnginePeer? = nil, context: (any AccountContextProtocol), transferType: TransferType = .transfer, buyForSelected: CurrencyAmount.Currency = .stars, close: (() -> Void)? = nil, callback: @escaping (CurrencyAmount.Currency) -> Void = { _ in }) {
        self.close = close
        self.callback = callback
        let inputs = GiftTransferHeaderLoomLibrary.Inputs(gift: gift, toPeer: toPeer, context: context, transferType: transferType, buyForSelected: buyForSelected, hasClose: close != nil)
        self.inputs = inputs
        self._height = inputs.height
        super.init(initialSize, stableId: stableId)
    }

    public override var accessibilityLabel: String? {
        return inputs.title
    }

    public override var accessibilityValue: String? {
        return inputs.label
    }

    public override func viewClass() -> AnyClass {
        return TransferUniqueGiftHeaderRowView.self
    }
}

private final class TransferUniqueGiftHeaderRowView: HostedRowView {
    private var screen: LoomEmbeddedScreen?
    private var images: UniqueGiftLoomImages?
    private weak var hostedItem: TransferUniqueGiftHeaderItem?

    override var backdorColor: NSColor {
        return .clear
    }

    override var firstResponder: NSResponder? {
        return nil
    }

    override var mouseDownCanMoveWindow: Bool {
        return false
    }

    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layerContentsRedrawPolicy = .onSetNeedsDisplay
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func set(item: HostedRowItem, animated: Bool) {
        super.set(item: item, animated: animated)
        guard let item = item as? TransferUniqueGiftHeaderItem else { return }
        if hostedItem === item, let screen, let images {
            screen.view.runtime.set("header", GiftTransferHeaderLoomLibrary.record(item.inputs, images: images))
            screen.view.updateNow()
        } else {
            install(item)
        }
    }

    private func install(_ item: TransferUniqueGiftHeaderItem) {
        screen?.view.removeFromSuperview()
        screen = nil
        images = nil
        hostedItem = nil
        guard let environment = (item.inputs.context as? LoomUIContextProviding)?.loomUI else { return }
        let images = GiftTransferHeaderLoomLibrary.images(context: item.inputs.context, peer: item.inputs.toPeer)
        guard let screen = LoomEmbeddedScreen(.bundled(id: GiftTransferHeaderLoomLibrary.documentId, bundle: .module), environment: environment, account: item.inputs.context, frame: bounds,
                                              state: ["header": GiftTransferHeaderLoomLibrary.record(item.inputs, images: images)], images: images,
                                              layers: GiftTransferHeaderLoomLibrary.layers(context: item.inputs.context, gift: item.inputs.gift)) else { return }
        screen.view.backgroundToken = "clear"
        screen.view.acceptsFocus = false
        screen.onEvent = { [weak self] event, arguments in
            self?.handle(event, arguments)
        }
        addSubview(screen.view)
        self.screen = screen
        self.images = images
        self.hostedItem = item
    }

    private func handle(_ event: String, _ arguments: [Value]) {
        guard let item = hostedItem else { return }
        switch event {
        case "close":
            item.close?()
        case "buy":
            switch arguments.first?.asString {
            case "stars":
                guard item.buyForSelected != .stars else { return }
                item.toggleBuySelected()
                refresh(item)
                presentTonTooltip()
            case "ton":
                guard item.buyForSelected != .ton else { return }
                item.toggleBuySelected()
                refresh(item)
            default:
                break
            }
        default:
            break
        }
    }

    private func refresh(_ item: TransferUniqueGiftHeaderItem) {
        guard let screen, let images else { return }
        screen.view.runtime.set("header", GiftTransferHeaderLoomLibrary.record(item.inputs, images: images))
        screen.view.updateNow()
    }

    private func presentTonTooltip() {
        TransferUniqueGiftHeader.presentTonTooltip(in: screen?.view)
    }

    override func layout() {
        super.layout()
        screen?.view.frame = bounds
    }
}

public enum TransferUniqueGiftHeader {
    public typealias TransferType = TransferUniqueGiftHeaderItem.TransferType

    public static func header(
        gift: StarGift.UniqueGift,
        toPeer: EnginePeer? = nil,
        context: any AccountContextProtocol,
        transferType: TransferType = .transfer,
        buyForSelected: CurrencyAmount.Currency = .stars,
        close: (() -> Void)? = nil,
        onBuyChanged: @escaping (CurrencyAmount.Currency) -> Void = { _ in }
    ) -> ModalAlertData.Header {
        return ModalAlertData.Header(id: "header", loom: region(gift: gift, toPeer: toPeer, context: context, transferType: transferType, buyForSelected: buyForSelected, close: close, onBuyChanged: onBuyChanged))
    }

    public static func region(
        gift: StarGift.UniqueGift,
        toPeer: EnginePeer? = nil,
        context: any AccountContextProtocol,
        transferType: TransferType = .transfer,
        buyForSelected: CurrencyAmount.Currency = .stars,
        close: (() -> Void)? = nil,
        onBuyChanged: @escaping (CurrencyAmount.Currency) -> Void = { _ in }
    ) -> ModalAlertData.LoomRegion {
        let inputs = GiftTransferHeaderLoomLibrary.Inputs(gift: gift, toPeer: toPeer, context: context, transferType: transferType, buyForSelected: buyForSelected, hasClose: close != nil)
        let images = GiftTransferHeaderLoomLibrary.images(context: context, peer: toPeer)
        return ModalAlertData.LoomRegion(
            source: .bundled(id: GiftTransferHeaderLoomLibrary.documentId, bundle: .module),
            state: ["header": GiftTransferHeaderLoomLibrary.record(inputs, images: images)],
            height: inputs.height,
            account: context,
            images: images,
            layers: GiftTransferHeaderLoomLibrary.layers(context: context, gift: gift),
            onEvent: { event, arguments in
                switch event {
                case "close":
                    close?()
                case "buy":
                    let selected: CurrencyAmount.Currency
                    switch arguments.first?.asString {
                    case "stars":
                        selected = .stars
                    case "ton":
                        selected = .ton
                    default:
                        return
                    }
                    guard selected != buyForSelected else { return }
                    onBuyChanged(selected)
                    if selected == .stars {
                        presentTonTooltip(in: NSApp.keyWindow?.contentView)
                    }
                default:
                    break
                }
            }
        )
    }

    static func presentTonTooltip(in view: NSView?) {
        guard let view = view.flatMap({ loomView(withElement: "buy.ton", in: $0) }) else { return }
        let rect = view.element(id: "buy.ton").map { view.rect(of: $0) }
        tooltip(for: view, text: L.star.sellTonTooltip, rect: rect, makePlainText: {
            LoomPlainTooltip.make(text: $0, maxWidth: $1)
        })
    }

    private static func loomView(withElement id: String, in view: NSView) -> LoomView? {
        if let loom = view as? LoomView, loom.element(id: id) != nil {
            return loom
        }
        for subview in view.subviews.reversed() {
            if let found = loomView(withElement: id, in: subview) {
                return found
            }
        }
        return nil
    }
}
