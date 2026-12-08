import AppKit
import LoomCore
import LoomTelegram
@testable import PeerMediaGiftsFixture

func peerMediaGiftsExamples() -> [ScreenExample] {
    typealias State = ProfileGiftsContext.State
    let rareID = Int64.max - 1
    let unique = State.StarGift(gift: .init(id: rareID, unique: .init(id: rareID)), pinnedToTop: true, collectionIds: [7])
    let generic = State.StarGift(gift: .init(id: 42), savedToProfile: false)
    let anonymous = State.StarGift(gift: .init(id: 42), reference: nil)
    let uniqueKey = "\(rareID)_100_0"
    let one = State(gifts: [unique], filteredGifts: [unique], count: 1)
    let many = State(gifts: [unique, generic, anonymous], filteredGifts: [unique, generic, anonymous], count: 3)
    let albums = [
        StarGiftCollection(id: 7, title: FixtureDomain.strings[3], icon: TelegramMediaFile()),
        StarGiftCollection(id: 4, title: ""),
        StarGiftCollection(id: 13, title: FixtureDomain.strings[2]),
        StarGiftCollection(id: 2, title: "Pending", icon: TelegramMediaFile()),
    ]
    let loaded = State(gifts: [generic], filteredGifts: [], count: nil)
    var owner = GiftsInput(all: many, collections: albums, states: [7: one, 4: State(), 13: loaded])
    owner.peer?.emojiStatus = .init(content: .starGift(rareID, 0, "", "", 0, 0, 0, 0, 0))
    var visitor = owner
    visitor.peer = EnginePeer(id: 2, addressName: nil)
    visitor.all = State()
    var selected = owner
    selected.selected = 7
    selected.embedded = true
    selected.glass = true
    selected.surface = NSColor(srgbRed: 0.92, green: 0.93, blue: 0.94, alpha: 0.6)
    var tinted = selected
    tinted.label = NSColor(srgbRed: 0.2, green: 0.5, blue: 0.8, alpha: 0.17)
    var empty = tinted
    empty.selected = 13
    empty.collectionsLimit = Int32(albums.count)
    var atLimit = selected
    atLimit.giftsLimit = 3
    atLimit.collectionsLimit = 0
    var dark = selected
    dark.surface = .black
    dark.all.count = nil
    dark.peer?.emojiStatus = .init(content: .starGift(rareID - 1, 0, "", "", 0, 0, 0, 0, 0))
    var creator = visitor
    creator.peer?.groupAccess.isCreator = true
    creator.selected = 2
    creator.all.dataState = .loading
    var unknown = owner
    unknown.peer = nil
    unknown.selected = 100
    var external = owner
    external.external = .max
    var loading = owner
    loading.all.dataState = .loading

    var below = selected
    below.surface = NSColor(srgbRed: 0.7999, green: 0.7999, blue: 0.7999, alpha: 1)
    var above = selected
    above.surface = NSColor(srgbRed: 0.8001, green: 0.8001, blue: 0.8001, alpha: 1)
    var removed = owner
    removed.external = 100
    var labelOnly = selected
    labelOnly.surface = nil
    labelOnly.embedded = false
    labelOnly.label = NSColor(displayP3Red: 0.9, green: 0.1, blue: 0.3, alpha: 0.3)

    func example(_ name: String, _ input: GiftsInput, key: String = "", action: String = "copy") -> ScreenExample {
        ScreenExample(name: name, state: ["menuGiftKey": .string(key), "menuCollectionId": 7],
                      events: ["giftMenu": [.string(key)], "giftMenuPicked": [.string(action)],
                               "collectionMenu": ["collection", 7], "collectionMenuPicked": ["delete"],
                               "scrollEnd": [], "moveCollection": [1, 2]]) { _ in
            PeerMediaGiftsLoomLibrary.fixture(input)
        }
    }
    return [
        ScreenExample(name: "before-first-value") { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.peerMediaGifts])
            libraries.implementSource("peerMediaGifts.state") { _, _, _ in {} }
            return libraries
        },
        example("empty", GiftsInput()),
        example("one-collection", GiftsInput(all: one, collections: [albums[0]], states: [7: one]), key: uniqueKey),
        example("many-worn", owner, key: uniqueKey, action: "c:7"),
        example("visitor-empty-all", visitor, key: uniqueKey),
        example("unknown-peer-and-deleted-selection", unknown, key: "42_100_2"),
        example("creator-pending-skeleton", creator),
        example("loading-with-gifts", loading, key: "42_100_1"),
        example("selected-light-glass", selected, key: uniqueKey),
        example("selected-dark-glass-nearby-unworn-id", dark, key: uniqueKey),
        example("translucent-label", tinted, key: uniqueKey),
        example("filtered-empty-at-collection-limit", empty),
        example("gift-limit-reached", atLimit),
        example("external-add-sentinel", external),
        example("external-unknown-selection", removed),
        example("below-glass-contrast-threshold", below),
        example("above-glass-contrast-threshold", above),
        example("label-only-wide-gamut", labelOnly),
    ]
}
