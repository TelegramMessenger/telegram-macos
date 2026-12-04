import AppKit
import LoomCore

struct TelegramMediaFile: Equatable {}
protocol AccountContextProtocol {}
struct GiftsAccount: AccountContextProtocol {
    let peerId = 1
}

enum StarsContext {
    struct State {}
}

struct EnginePeer {
    var id = 1
    var addressName: String? = "owner"
    var groupAccess = GroupAccess()
    var emojiStatus: Status?

    struct GroupAccess {
        var isCreator = false
    }
    struct Status {
        enum Content {
            case starGift(Int64, Int64, String, String, Int64, Int32, Int32, Int32, Int32)
        }
        var content: Content
    }
    func _asPeer() -> Self { self }
}

enum ProfileGiftsContext {
    struct State {
        struct StarGift: Equatable {
            struct Gift: Equatable {
                struct Unique: Equatable { let id: Int64 }
                let id: Int64
                var unique: Unique?
            }
            let gift: Gift
            var date: Int32 = 100
            var reference: Int? = 1
            var pinnedToTop = false
            var savedToProfile = true
            var collectionIds: [Int32]?
        }
        enum DataState { case loading, ready }
        var gifts: [StarGift] = []
        var filteredGifts: [StarGift] = []
        var count: Int32?
        var dataState = DataState.ready
    }
}

struct StarGiftCollection {
    let id: Int32
    let title: String
    var icon: TelegramMediaFile?
}

struct GiftsInput {
    var all = ProfileGiftsContext.State()
    var peer: EnginePeer? = EnginePeer()
    var collections: [StarGiftCollection] = []
    var states: [Int32: ProfileGiftsContext.State] = [:]
    var selected: Int32 = -1
    var external: Int32?
    var collectionsLimit: Int32 = 10
    var giftsLimit: Int32 = 500
    var glass = false
    var embedded = false
    var surface: NSColor?
    var label: NSColor?
}

enum System {
    static var liquidGlass = false
}

struct GiftsTheme {
    struct Colors {
        let text = NSColor(srgbRed: 0.1, green: 0.2, blue: 0.3, alpha: 1)
        let listGrayText = NSColor.gray
        let accent = NSColor(srgbRed: 0.3, green: 0.5, blue: 0.9, alpha: 1)
    }
    let colors = Colors()
}

let theme = GiftsTheme()

final class PeerMediaGiftsChipImages {
    func update<Collection>(collections: [Collection]) {}
}

enum GiftOptionsRowItem {
    enum Option {
        static func initialize(_ gift: ProfileGiftsContext.State.StarGift, context: any AccountContextProtocol, profileGrid: Bool) -> ProfileGiftsContext.State.StarGift { gift }
    }
}

final class GiftCardsLoom {
    func record<Input: Equatable>(key: String, input: Input, build: () -> Value) -> Value { build() }
    func keep(_ keys: Set<String>) {}

    func record(_ gift: ProfileGiftsContext.State.StarGift, key: String, catalog: Bool, surface: NSColor?) -> Value {
        .record([
            "id": .string("gift." + key), "key": .string(key), "giftId": .string(String(gift.gift.id)),
            "label": .string("Gift " + key), "value": "", "height": 130, "surface": "card", "clip": true,
            "sticker": .string("giftSticker:" + key), "avatar": "", "backdrop": "", "premiumBorder": "",
            "pinned": .bool(gift.pinnedToTop), "invisible": .bool(!gift.savedToProfile),
        ])
    }
}
