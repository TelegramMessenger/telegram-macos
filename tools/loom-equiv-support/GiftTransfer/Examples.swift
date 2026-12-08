import LoomCore
@testable import GiftTransferFixture

func gifttransferExamples() -> [ScreenExample] {
    func example(_ name: String, _ input: GiftTransferInput, query: String = "", unlock: Int? = nil, now: Int = 100) -> ScreenExample {
        let destination: Value = unlock.map { .record(["title": "Blockchain", "icon": "destination", "unlockAt": .int($0)]) } ?? .null
        return ScreenExample(name: name, state: ["query": .string(query)],
                             functions: ["giftTransfer.destination": destination, "time.now": .int(now)],
                             events: ["reappear": [], "recipientUnavailable": [], "transferAccepted": [], "closeButton": []]) { _ in
            GiftTransferLoomLibrary.fixture(input)
        }
    }
    let alice = EnginePeer.user(GiftPeer(id: 1, displayTitle: "Alice 10", addressName: "alice"))
    let bob = EnginePeer.user(GiftPeer(id: 2, displayTitle: "Alice 2", addressName: ""))
    let channel = EnginePeer.channel(GiftPeer(id: 3, displayTitle: FixtureDomain.strings[3], addressName: "news"))
    let unknown = EnginePeer.user(GiftPeer(id: 4, displayTitle: ""))
    let long = EnginePeer.user(GiftPeer(id: 5, displayTitle: FixtureDomain.strings[2]))
    let symbol = EnginePeer.user(GiftPeer(id: 6, displayTitle: "🔷"))
    let hidden = EnginePeer.user(GiftPeer(id: 7, displayTitle: "Hidden"))
    let bot = EnginePeer.user(GiftPeer(id: 8, displayTitle: "Bot", botInfo: true))
    let accented = EnginePeer.user(GiftPeer(id: 9, displayTitle: "Áda"))
    let another = EnginePeer.user(GiftPeer(id: .max, displayTitle: "alice 20"))
    let expanded = EnginePeer.user(GiftPeer(id: 10, displayTitle: "ßeta"))
    let empty = GiftTransferInput()
    var one = empty
    one.contacts.peers = [alice]
    var many = one
    many.contacts.peers += [unknown, hidden, bob, channel, symbol, long, bot, accented, another, expanded]
    many.contacts.presences = [1: .init(text: "online", accent: true), 5: .init(text: "away", accent: false)]
    many.frequent = ([hidden, alice], [1: .init(text: "away", accent: false)])
    many.birthdays = [1, 3, 7]
    many.hidden = [7]
    many.local = [alice, hidden, bob]
    many.remote = ([alice, bot, channel, unknown], true)
    var pending = empty
    pending.localReady = false
    var localOnly = many
    localOnly.remote = ([], false)
    return [
        ScreenExample(name: "loading", functions: ["giftTransfer.recipients": .record(["ready": false]),
                                                    "giftTransfer.destination": .null, "giftTransfer.search": .null, "time.now": 0]),
        example("empty", empty), example("one-clock-pending", one, unlock: 100, now: 0),
        example("mixed-locked", many, unlock: 864_100), example("mixed-unlocked", many, unlock: 100),
        example("search-mixed", many, query: "a"), example("search-pending", pending, query: "none"),
        example("search-local-pending", localOnly, query: "a"), example("search-empty", empty, query: "none"),
    ]
}
