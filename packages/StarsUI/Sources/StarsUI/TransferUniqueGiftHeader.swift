import ModalAlerts
import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import TGUIKit
import UniqueGiftBackground

public enum TransferUniqueGiftHeader {
    public enum TransferType: Equatable {
        case buy(onlyTon: Bool)
        case transfer
        case sell
        case resetTheme
        case onchainConfirmation(String)
    }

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
