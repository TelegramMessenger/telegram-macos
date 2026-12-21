import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import TelegramContext
import TelegramCore
import LoomAppKit; import FoundationUtils
import TelegramTheme
import TelegramUtils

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
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages, placeholderFont: { _ in .avatar(18) })
        if let toPeer { avatars.update([toPeer._asPeer()]) }
        let kind: String
        var title: String?
        var tonOnly = false
        switch transferType {
        case let .buy(onlyTon): kind = "buy"; tonOnly = onlyTon
        case .transfer: kind = "transfer"
        case .sell: kind = "sell"
        case .resetTheme: kind = "resetTheme"
        case let .onchainConfirmation(text): kind = "onchain"; title = text
        }
        let header: Value = [
            "kind": .string(kind), "title": title.map(Value.string) ?? .null, "gift": gift.loomRecord,
            "peerId": toPeer.map { .string(String($0.id.toInt64())) } ?? .null, "isSelf": .bool(toPeer?.id == context.peerId),
            "peerTitle": toPeer.map { .string($0._asPeer().displayTitle) } ?? .null, "close": .bool(close != nil),
            "restricted": .bool(StarsHooks.shared.restrictGiftResaleToStars), "tonOnly": .bool(tonOnly),
            "currency": buyForSelected == .stars ? "stars" : "ton", "glass": .bool(System.liquidGlass), "dark": .bool(theme.colors.isDark)
        ]
        return ModalAlertData.LoomRegion(
            source: .bundled(id: transferType == .sell ? "stars.gift.sell_confirmation_header" : "stars.gift.transfer.header", bundle: .module),
            state: ["header": header], account: context, images: avatars,
            layers: { [account = context.account, file = gift.file, loops = context.autoplayMedia.loopAnimatedStickers] element in
                guard let file, element.style.image == LoomStickerFiles.name(file) else { return nil }
                return GiftStickerHost(account: account, file: file, playPolicy: loops ? .loop : .onceEnd)
            },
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
        LoomTooltip.show(at: .init(view: view, rect: rect ?? view.bounds), text: L.star.sellTonTooltip)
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
