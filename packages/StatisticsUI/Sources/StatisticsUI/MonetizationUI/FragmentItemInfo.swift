import Foundation
import CurrencyFormat
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum FragmentItemInfoScreenSubject {
    case phoneNumber(String), username(String)
}

public struct FragmentItemInfoScreenInitialData: Equatable {
    let peer: EnginePeer?
    let isPhone: Bool
    let subject: String
    public let collectibleItemInfo: TelegramCollectibleItemInfo

    public var screenState: [String: Value] {
        let info = collectibleItemInfo
        let colors = info.backdrop.map { b in [b.centerColor, b.edgeColor, b.patternColor].map { Value.string(String(format: "#%06X", $0 & 0xffffff)) } }
        return [
            "peerId": .string(peer.map { String($0.id.toInt64()) } ?? ""),
            "item": .record([
                "kind": .string(isPhone ? "phoneNumber" : "username"),
                "subject": .string(subject), "isViewer": true, "ownerAddress": info.ownerAddress.map(Value.string) ?? .null,
                "usernameColors": colors.map(Value.list) ?? .null, "fiatAmount": .string(String(info.currencyAmount)),
                "purchaseDate": .int(Int(info.purchaseDate)),
                "cryptoAmount": .int(Int(info.cryptoCurrencyAmount)), "cryptoCurrency": .string(info.cryptoCurrency),
                "amount": .int(Int(info.currencyAmount)), "currency": .string(info.currency),
                "url": .string(info.url),
            ]),
        ]
    }

    public var usernameDetails: Value {
        let info = collectibleItemInfo
        return .record([
            "date": .string(stringForMediumDate(timestamp: info.purchaseDate)),
            "crypto": .string(formatCurrencyAmount(info.cryptoCurrencyAmount, currency: info.cryptoCurrency).prettyCurrencyNumber),
            "fiat": .string(formatCurrencyAmount(info.currencyAmount, currency: info.currency).prettyCurrencyNumber),
            "url": .string(info.url), "subject": .string(subject),
            "peerTitle": peer.map { .string($0._asPeer().displayTitle) } ?? .null,
        ])
    }
}

public func FragmentItemInitialData(context: any AccountContextProtocol, peerId: EnginePeer.Id, subject: FragmentItemInfoScreenSubject) -> Signal<FragmentItemInfoScreenInitialData?, NoError> {
    let (info, value, isPhone) = switch subject {
    case let .username(username): (context.engine.peers.getCollectibleUsernameInfo(username: username), username, false)
    case let .phoneNumber(number): (context.engine.peers.getCollectiblePhoneNumberInfo(phoneNumber: number), number, true)
    }
    return combineLatest(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: peerId)), info)
        |> map { peer, result in
            result.map { FragmentItemInfoScreenInitialData(peer: peer, isPhone: isPhone, subject: value, collectibleItemInfo: $0) }
        }
}
