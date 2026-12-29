import Foundation
import LoomCore
import SwiftSignalKit
import TelegramContext
import TelegramCore

public enum FragmentItemInfoScreenSubject {
    case phoneNumber(String), username(String)
}

public struct FragmentItemInfoScreenInitialData: Equatable {
    let peer: EnginePeer?
    let isPhone: Bool
    let subject: String
    public let collectibleItemInfo: TelegramCollectibleItemInfo

    public var purchase: LoomRecord {
        let info = collectibleItemInfo
        return ["subject": .string(subject), "purchaseDate": .int(Int(info.purchaseDate)), "url": .string(info.url),
                "cryptoAmount": .int(Int(info.cryptoCurrencyAmount)), "cryptoCurrency": .string(info.cryptoCurrency),
                "amount": .int(Int(info.currencyAmount)), "currency": .string(info.currency)]
    }

    public var screenState: [String: Value] {
        let info = collectibleItemInfo
        let colors = info.backdrop.map { b in [b.centerColor, b.edgeColor, b.patternColor].map { Value.string(String(format: "#%06X", $0 & 0xffffff)) } }
        return [
            "peerId": .string(peer.map { String($0.id.toInt64()) } ?? ""),
            "item": .record(purchase.merging([
                "kind": .string(isPhone ? "phoneNumber" : "username"),
                "isViewer": true, "ownerAddress": info.ownerAddress.map(Value.string) ?? .null,
                "usernameColors": colors.map(Value.list) ?? .null, "fiatAmount": .string(String(info.currencyAmount)),
            ])),
        ]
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
