import InputDataUI
import LoomApp
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils; import PlatformServices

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
        onBuyChanged: @escaping (CurrencyAmount.Currency) -> Void = { _ in }
    ) -> ModalAlertData.Header {
        return ModalAlertData.Header(id: "header", loom: region(gift: gift, toPeer: toPeer, context: context, transferType: transferType, buyForSelected: buyForSelected, onBuyChanged: onBuyChanged))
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
        let frame = EmojiFrames.register(file: gift.file, context: context)
        var artwork = gift.loomRecord
        if case let .record(fields) = artwork {
            artwork = .record(fields.merging(["sticker": .optionalString(frame?.themedSource(context.autoplayMedia.loopAnimatedStickers ? .loop : .onceEnd))]))
        }
        let header: Value = [
            "kind": .string(kind), "title": title.map(Value.string) ?? .null, "gift": artwork,
            "peerId": toPeer.map { .string(String($0.id.toInt64())) } ?? .null, "isSelf": .bool(toPeer == nil || toPeer?.id == context.peerId),
            "peerTitle": toPeer.map { .string($0._asPeer().displayTitle) } ?? .null, "close": .bool(close != nil),
            "restricted": .bool(StarGift.UniqueGift.resaleOnlyForStars), "tonOnly": .bool(tonOnly),
            "currency": buyForSelected == .stars ? "stars" : "ton", "glass": .bool(Platform.current.glass.enabled), "dark": .bool(theme.colors.isDark)
        ]
        return ModalAlertData.LoomRegion(
            source: .bundled(id: transferType == .sell ? "stars.gift.sell_confirmation_header" : "stars.gift.transfer.header", bundle: .module),
            state: ["header": header], account: context, images: avatars,
            onEvent: { event, arguments in
                withExtendedLifetime(frame) {}
                switch (event, arguments.first?.asString) {
                case ("close", _):
                    close?()
                case ("buy", "stars") where buyForSelected != .stars:
                    onBuyChanged(.stars)
                case ("buy", "ton") where buyForSelected != .ton:
                    onBuyChanged(.ton)
                default:
                    break
                }
            }
        )
    }
}
