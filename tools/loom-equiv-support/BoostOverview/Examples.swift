import LoomCore
import LoomTelegram
@testable import BoostOverviewFixture

func boostOverviewExamples() -> [ScreenExample] {
    let channel = Peer(id: PeerId(42), title: FixtureDomain.strings[1], addressName: "ada")
    let other = Peer(id: PeerId(42, namespace: 1), title: "Other")
    let basicGroup = Peer(id: PeerId(43, namespace: 1), title: FixtureDomain.strings[3], isGroup: true, groupAccess: .init(isCreator: true))
    let supergroup = Peer(id: PeerId(44), title: FixtureDomain.strings[2], isSupergroup: true)

    func sample(_ name: String, peer selectedPeer: Peer? = nil, location: ChatLocation? = nil, boosts: ChannelBoostStatus = .init(),
                slots: MyBoostStatus? = nil, premium: Bool = false, infoOnly: Bool = false, onlyFeatures: Bool = false,
                source: BoostChannelSource = .basic, reply: Bool? = nil) -> ScreenExample {
        let peer = selectedPeer ?? channel
        let context = Context(globalLocationId: location)
        let state = fixtureState(context: context, peer: peer, boosts: boosts, myStatus: slots, infoOnly: infoOnly, onlyFeatures: onlyFeatures, source: source)
        var example = ScreenExample(name: name, state: state, functions: [
            "account.isPremium": .bool(premium), "boost.levelLabelWidth": 40, "boost.counterWidth": 60,
        ], events: ["appear": [], "accept": []], observedSlots: ["heading", "applying"])
        guard let reply else {
            example.functions["boost.status"] = state["status"]
            return example
        }
        let updated = StatusPresenter(boosts: .init(level: 1, boosts: 5, currentLevelBoosts: 5, nextLevelBoosts: 10, boostedByMe: true),
                                      myStatus: .init(boosts: [.init(slot: 7, peer: peer)]), peerId: peer.id).snapshot
        example.makeLibrary = { _ in
            let libraries = LoomLibraries([LoomTelegramLibraries.boost])
            var publish: ((Value) -> Void)?
            libraries.implementSource("boost.status") { _, _, update in
                publish = update
                update(state["status"] ?? .null)
                return {}
            }
            libraries.implementAction("boost.apply") { _, call in
                if reply { publish?(updated) }
                call.send("applied", [.bool(reply)])
            }
            return libraries
        }
        return example
    }

    let free = MyBoostStatus.Boost(slot: 7, peer: nil)
    let otherSlot = MyBoostStatus.Boost(slot: 8, peer: other)
    return [
        sample("unknown-slots"),
        sample("empty-slots-long-name", peer: supergroup, slots: .init(boosts: []), premium: true),
        sample("one-free-slot-pending", slots: .init(boosts: [free])),
        sample("one-free-slot-failure", slots: .init(boosts: [free]), reply: false),
        sample("many-slots-first-free-and-refresh", location: .peer(channel.id),
               slots: .init(boosts: [.init(slot: 2, peer: channel), otherSlot, free, .init(slot: 1, peer: nil)]), reply: true),
        sample("slots-on-this-peer-and-another-namespace", slots: .init(boosts: [.init(slot: 2, peer: channel), otherSlot])),
        sample("one-slot-here", peer: supergroup, location: .thread(supergroup.id),
               boosts: .init(level: 3, boosts: 13, currentLevelBoosts: 10, nextLevelBoosts: 15, boostedByMe: true),
               slots: .init(boosts: [.init(slot: 2, peer: supergroup)]), source: .unblockText(1)),
        sample("max-level-unblock-slowmode", peer: supergroup,
               boosts: .init(level: 10, boosts: 25, currentLevelBoosts: 25, nextLevelBoosts: nil, boostedByMe: true),
               slots: .init(boosts: [.init(slot: 3, peer: supergroup), .init(slot: 2, peer: supergroup), otherSlot, free]), source: .unblockSlowmode(4)),
        sample("creator-rtl-private-link", peer: basicGroup, infoOnly: true, source: .wallpaper(9)),
        sample("creator-public-link", peer: .init(id: channel.id, title: "", addressName: "ada", groupAccess: .init(isCreator: true)),
               infoOnly: true, source: .reactions),
        sample("unhandled-target", infoOnly: true, source: .wearStatus),
        sample("features-only-level-order", boosts: .init(level: 9, boosts: 32, currentLevelBoosts: 30, nextLevelBoosts: 40), onlyFeatures: true),
    ]
}
