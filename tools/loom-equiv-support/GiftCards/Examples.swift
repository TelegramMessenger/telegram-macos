import Cocoa
import LoomCore
import LoomTelegram
@testable import GiftCardsFixture

private typealias Option = GiftOptionsRowItem.Option

private func options() -> [Option] {
    let file = TelegramMediaFile(attributes: [.Sticker("✨", 0, 0)])
    let rtl = FixtureDomain.strings[3]
    let colors: [NSColor] = [.red, .blue]
    let unique = StarGift.UniqueGift(title: rtl, number: 12, backdrop: colors, resellForTonOnly: true, isListedOnchain: true)
    let generic = StarGift.Gift(title: "", file: file, flags: [.requiresPremium], upgradeStars: 25)
    func option(_ type: Option.TypeValue, text: String? = nil, badge: String? = nil, priceBadge: String? = nil, alt: String? = nil, peer: String? = nil, hidden: Bool = false, pinned: Bool = false, toggle: Bool? = nil, lock: Int32? = nil, profile: StarGift? = nil, market: StarGift.UniqueGift? = nil, gift: StarGift.Gift? = nil, grid: Bool = false, paid: Bool = false) -> Option {
        Option(file: text == nil ? file : nil, image: nil, colors: [], text: text.map(NSAttributedString.init(string:)), type: type,
               badge: badge.map { .init(text: $0, colors: colors, textColor: .white, outline: true) },
               peer: peer.map(EnginePeer.init), invisible: hidden, pinned: pinned, toggleSelect: toggle, limitDatePurchase: lock,
               priceBadge: priceBadge.map(NSAttributedString.init(string:)), starsPrice: alt.map(NSAttributedString.init(string:)),
               nativePayment: paid ? .init(starProduct: .init(giftOption: .init(amount: 21))) : nil,
               nativeStarGift: gift.map { PeerStarGift(native: .generic($0)) }, nativeProfileGift: profile.map { .init(gift: $0) },
               nativeStarUniqueGift: market, profileGrid: grid)
    }
    return [
        option(.none),
        option(.stars(1_000, false, true, false), badge: "Premium", toggle: false, lock: 0, gift: generic),
        option(.price("1.0001 TON"), badge: "#12", alt: "2 000", market: unique),
        option(.stars(0, true, false, false), badge: "", priceBadge: "  🤡  0\n", peer: rtl, hidden: true, pinned: true, toggle: true, profile: .unique(unique), grid: true),
        option(.price(""), text: "One\nTwo", badge: "30%", alt: "", paid: true),
        option(.stars(9, false, true, false), badge: "Auction", gift: .init(title: FixtureDomain.strings[2], isAuction: true)),
        option(.stars(-1, true, false, false), badge: "Sold", gift: .init(title: rtl, flags: [.requiresPremium], isAuction: true, soldOut: 1)),
        option(.none, text: "", badge: "", priceBadge: "", profile: .generic(.init())),
        option(.stars(12345, true, false, false), market: .init(title: "", number: 0, resellForTonOnly: true)),
    ]
}

private func cardExamples(catalog: Bool) -> [ScreenExample] {
    func example(_ name: String, indices: [Int], glass: Bool) -> ScreenExample {
        let library = catalog ? "gifting.catalog" : "selectGifts.state"
        let functions: [String: Value] = catalog ? ["account.isPremium": true] : [:]
        return ScreenExample(name: name, functions: functions, events: catalog ? ["gift": ["unknown"]] : ["primary": [], "gift": ["unknown"]],
                             observedSlots: catalog ? ["activeGift"] : ["selected", "unselected"]) { _ in
            System.liquidGlass = glass
            theme.colors.isDark = glass
            let models = options()
            let cards = GiftCardsLoom()
            let rows = indices.map { index -> Value in
                let key = "entry.\(index)"
                let value = cards.record(models[index], key: catalog ? key + ".42" : key, catalog: catalog)
                guard case var .record(record) = value else { preconditionFailure() }
                if catalog {
                    record["id"] = .string("gift." + key)
                    record["key"] = .string(key)
                } else {
                    record["toggle"] = .null
                    record["inCollection"] = .bool(index.isMultiple(of: 2))
                }
                return .record(record)
            }
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource(library) { _, _, update in
                update(["ready": true, "gifts": .list(rows), "limit": 500, "starsIntro": [], "products": [], "resale": [], "collectibles": []])
                return {}
            }
            return libraries
        }
    }
    return [example("empty", indices: [], glass: false), example("one-unknown", indices: [0], glass: false),
            example("mixed-paper", indices: Array(options().indices), glass: false),
            example("mixed-glass", indices: Array(options().indices.reversed()), glass: true)]
}

func giftingCardExamples() -> [ScreenExample] { cardExamples(catalog: true) }
func selectionCardExamples() -> [ScreenExample] { cardExamples(catalog: false) }

func craftingCardExamples() -> [ScreenExample] {
    func example(_ name: String, gifts: [StarGift.UniqueGift], glass: Bool) -> ScreenExample {
        ScreenExample(name: name, state: ["craft": true], functions: ["time.now": 1000, "marketplace.remainingTime": "one minute", "marketplace.textWidth": 42]) { _ in
            System.liquidGlass = glass
            let cards = GiftCardsLoom()
            let owned = gifts.enumerated().map { i, gift in
                cards.craftingRecord(gift, file: TelegramMediaFile(), key: "owned.\(i)", unlockAt: i.isMultiple(of: 2) ? nil : 1060)
            }
            let rows = stride(from: 0, to: owned.count, by: 3).map { Value.list(Array(owned[$0..<min($0 + 3, owned.count)])) }
            let libraries = LoomTelegramLibraries.registry()
            libraries.implementSource("marketplace.state") { _, _, update in
                update(["ready": true, "glass": .bool(glass), "owned": .list(rows), "listings": [], "count": 0, "timeOffset": 0,
                        "sorting": "", "selected": [], "attributes": [], "currencies": [], "craftChipColor": "text"])
                return {}
            }
            return libraries
        }
    }
    let gifts: [StarGift.UniqueGift] = [
        .init(title: "", number: 0), .init(title: FixtureDomain.strings[3], number: -1, craftChancePermille: -19),
        .init(title: FixtureDomain.strings[2], number: .max, craftChancePermille: 999, backdrop: [.blue]),
        .init(title: "#1", number: 1, craftChancePermille: 1000, backdrop: [.red]),
    ]
    return [example("empty", gifts: [], glass: false), example("one-unknown", gifts: [gifts[0]], glass: true),
            example("mixed-glass", gifts: gifts, glass: true), example("mixed-paper", gifts: gifts.reversed(), glass: false)]
}
