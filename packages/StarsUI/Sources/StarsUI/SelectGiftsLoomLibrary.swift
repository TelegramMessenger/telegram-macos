import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

enum SelectGiftsLoomLibrary {
    struct Session {
        let libraries: LoomLibraries
        let layers: LoomHostedLayerFactory
        let images: LoomImageSource
    }

    static let filterNames: [(String, ProfileGiftsContext.Filters)] = [
        ("unlimited", .unlimited),
        ("limitedNonUpgradable", .limitedNonUpgradable),
        ("limitedUpgradable", .limitedUpgradable),
        ("unique", .unique),
        ("displayed", .displayed),
        ("hidden", .hidden),
    ]

    static func make(context: any AccountContextProtocol, collectionId: Int32, peerId: PeerId, callback: @escaping ([ProfileGiftsContext.State.StarGift], [ProfileGiftsContext.State.StarGift]) -> Void, gifts: ProfileGiftsContext? = nil) -> Session {
        let libraries = LoomLibraries([LoomTelegramLibraries.selectGifts])
        let cards = GiftCardsLoom(context: context, fallback: (context as? LoomUIContextProviding)?.loomImages)
        let picker = Picker(context: context, collectionId: collectionId, cards: cards, gifts: gifts ?? ProfileGiftsContext(account: context.account, peerId: peerId, filter: [.unique, .limitedUpgradable, .limitedNonUpgradable, .unlimited, .displayed, .hidden]))
        libraries.implementSource("selectGifts.state") { _, _, update in
            picker.subscribe(update)
        }
        libraries.implementAction("selectGifts.loadMore") { _, _ in
            picker.gifts.loadMore()
        }
        libraries.implementAction("selectGifts.sort") { args, _ in
            picker.gifts.updateSorting(args.first?.text == "value" ? .value : .date)
        }
        libraries.implementAction("selectGifts.setFilter") { args, _ in
            guard case let .record(record)? = args.first else { return }
            var filter: ProfileGiftsContext.Filters = []
            for (name, value) in filterNames where record[name]?.isTruthy == true {
                filter.insert(value)
            }
            picker.gifts.updateFilter(filter)
        }
        libraries.implementAction("selectGifts.apply") { args, _ in
            callback(picker.gifts(args.first), picker.gifts(args.count > 1 ? args[1] : nil))
        }
        return Session(libraries: libraries, layers: cards.layers, images: cards.images)
    }

    final class Picker {
        let gifts: ProfileGiftsContext
        private let context: any AccountContextProtocol
        private let collectionId: Int32
        private let cards: GiftCardsLoom
        private var seen: [String: ProfileGiftsContext.State.StarGift] = [:]

        init(context: any AccountContextProtocol, collectionId: Int32, cards: GiftCardsLoom, gifts: ProfileGiftsContext) {
            self.context = context
            self.collectionId = collectionId
            self.cards = cards
            self.gifts = gifts
        }

        static func key(_ reference: StarGiftReference) -> String {
            String(describing: reference)
        }

        func gifts(_ keys: Value?) -> [ProfileGiftsContext.State.StarGift] {
            guard case let .list(list)? = keys else { return [] }
            return list.compactMap { seen[$0.text] }
        }

        func subscribe(_ update: @escaping (Value) -> Void) -> () -> Void {
            let limit = context.appConfiguration.getGeneralValue("stargifts_collection_gifts_limit", orElse: 500)
            let disposable = (gifts.state |> deliverOnMainQueue).startStrict(next: { [weak self] state in
                guard let self else { return }
                update(self.record(state, limit: Int(limit)))
            })
            return { disposable.dispose() }
        }

        func record(_ state: ProfileGiftsContext.State, limit: Int) -> Value {
            cards.reset()
            var rows: [Value] = []
            for gift in state.filteredGifts {
                guard let reference = gift.reference else { continue }
                let key = Self.key(reference)
                seen[key] = gift
                guard case var .record(card) = cards.record(.initialize(gift, context: context, selected: false), key: key) else { continue }
                card["collectionIds"] = gift.collectionIds.map { .list($0.map { .int(Int($0)) }) } ?? .null
                rows.append(.record(card))
            }
            var filter: [String: Value] = [:]
            for (name, value) in filterNames {
                filter[name] = .bool(state.filter.contains(value))
            }
            return [
                "ready": .bool(true),
                "gifts": .list(rows),
                "collectionId": .int(Int(collectionId)),
                "sorting": .string(state.sorting == .value ? "value" : "date"),
                "filter": .record(filter),
                "limit": .int(limit),
            ]
        }
    }
}
