import Cocoa
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import TGUIKit

enum StarAuctionListLoomLibrary {
    struct Item: Equatable {
        let gift: StarGift.Gift
        let round: Int32
        let totalRounds: Int32
        let date: Int32
        let amount: Int64
        let place: Int32
        let outbid: Bool
        let bidPeerId: EnginePeer.Id?
    }

    static func items(_ activeState: [GiftAuctionContext.State]) -> [Item] {
        activeState.compactMap { value in
            guard let gift = value.gift.generic else { return nil }
            switch value.auctionState {
            case let .ongoing(_, _, _, _, _, _, nextRoundDate, _, currentRound, totalRounds, _, _):
                let place = value.place ?? 0
                return Item(gift: gift, round: currentRound, totalRounds: totalRounds, date: nextRoundDate, amount: value.myState.bidAmount ?? 0, place: place, outbid: place > gift.auctionGiftsPerRound ?? 0, bidPeerId: value.myState.bidPeerId)
            default:
                return nil
            }
        }
    }

    static func record(_ item: Item) -> Value {
        .record([
            "id": .string(String(item.gift.id)),
            "title": .string(item.gift.title ?? ""),
            "sticker": .string(LoomStickerFiles.name(item.gift.file)),
            "round": .int(Int(item.round)),
            "totalRounds": .int(Int(item.totalRounds)),
            "amount": .int(Int(item.amount)),
            "place": .int(Int(item.place)),
            "outbid": .bool(item.outbid),
            "date": .int(Int(item.date)),
        ])
    }

    static func state(_ items: [Item], timeDifference: TimeInterval) -> Value {
        .record(["ready": .bool(true), "timeDifference": .double(timeDifference), "items": .list(items.map(record))])
    }

    static func info(amount: Int, place: Int, outbid: Bool) -> Value {
        let value = clown_space + Int64(amount).formattedWithSeparator
        let text = outbid ? L.star.auctionActiveListOutbid(value) : L.star.auctionActiveListRanked(value, place)
        let color: Value = outbid ? .string("red") : .string("text")
        var spans: [Value] = []
        for (index, part) in text.components(separatedBy: "**").enumerated() where !part.isEmpty {
            let weight: Value = index % 2 == 1 ? .string("medium") : .null
            let pieces = part.components(separatedBy: clown)
            for (i, piece) in pieces.enumerated() {
                if i > 0 {
                    spans.append(.record(["text": .string(clown), "emoji": .string("lottie:star_currency_new:once:plain")]))
                }
                if !piece.isEmpty {
                    spans.append(.record(["text": .string(piece), "weight": weight, "color": color]))
                }
            }
        }
        return .list(spans)
    }

    static func make(context: any AccountContextProtocol, items: [Item]) -> LoomLibraries {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        libraries.implementSource("auctionList.state") { _, call, update in
            if let origin = call.origin as? NSView, let files = LoomStickerFiles.owner(of: origin) {
                items.forEach { files.register($0.gift.file) }
            }
            update(state(items, timeDifference: context.timeDifference))
            return {}
        }
        libraries.implement("auctionList.info") { args in
            guard args.count == 3 else { return .null }
            return info(amount: args[0].asInt ?? 0, place: args[1].asInt ?? 0, outbid: args[2].isTruthy)
        }
        libraries.implement("auctionList.countdown") { args in .string(timerText(args.first?.asInt ?? 0)) }
        libraries.implementAction("auctionList.open") { args, _ in
            guard let id = args.first.flatMap({ Int64($0.text) }), let item = items.first(where: { $0.gift.id == id }) else { return }
            let gift = item.gift
            let peerId = item.bidPeerId ?? context.peerId
            _ = showModalProgress(signal: context.giftAuctionsManager.auctionContext(for: .giftId(gift.id)), for: context.window).startStandalone(next: { auctionContext in
                if let auctionContext {
                    if let modal = Star_AuctionBidController(context: context, peerId: peerId, gift: gift, auctionContext: auctionContext, hideName: true, text: "", entities: []) {
                        showModal(with: modal, for: context.window)
                    }
                } else {
                    showModalText(for: context.window, text: L.auction.errorNotExists)
                }
            })
        }
        return libraries
    }
}
