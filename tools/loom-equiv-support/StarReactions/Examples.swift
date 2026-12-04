import LoomCore
@testable import StarReactionsFixture

func starreactionsExamples() -> [ScreenExample] {
    let own = Peer(id: PeerId(value: 1), displayTitle: FixtureDomain.strings[2], compactDisplayTitle: FixtureDomain.strings[3])
    let channel = Peer(id: PeerId(value: 2), displayTitle: FixtureDomain.strings[3], compactDisplayTitle: "Channel")
    let unknown = PeerId(value: 3)
    let channels: Value = .list([.record(["id": "2", "title": .string(channel.displayTitle), "name": "Channel", "avatar": "peer:2"])])
    func example(_ name: String, _ input: ReactionInput, live: Bool = false, balance: Int = 200, limit: Int = 1_000,
                 slider: Int? = nil, identities: Value = .list([])) -> ScreenExample {
        var state = StarReactionsLoomLibrary.initialState(input, live: live, maximum: limit)
        state["slider"] = slider.map(Value.int) ?? .null
        return ScreenExample(name: name, state: state,
                      functions: ["starReactions.balance": .int(balance), "starReactions.identities": identities],
                      events: ["primary": [], "slide": [.double(0.77)], "liveSliderWheel": [.double(0.5)], "identityPicked": ["2"]],
                      presentationQueries: ["starReactions.colors", "starReactions.inlineStar", "starReactions.badgeLayout",
                                            "starReactions.badgeText", "starReactions.shortCount"]) { log in
            ReactionLocale.current = log.environment.loomLocale
            return StarReactionsLoomLibrary.fixture(input)
        }
    }
    var empty = ReactionInput()
    empty.results = [own.id: own, channel.id: channel]
    var loading = empty
    loading.ready = false
    loading.isAnonymousInStarReaction = true
    var one = empty
    one.mainPeer = Peer(id: channel.id, displayTitle: "", compactDisplayTitle: "")
    one.leaders = [.init(peerId: nil, isMine: true, amount: 0, isAnonymous: true)]
    one.isAnonymousInStarReaction = true
    var many = one
    many.mainPeer = channel
    many.leaders = [.init(peerId: unknown, isMine: false, amount: 9_999, isAnonymous: false),
                    .init(peerId: own.id, isMine: false, amount: 500, isAnonymous: true),
                    .init(peerId: channel.id, isMine: false, amount: 500, isAnonymous: false),
                    .init(peerId: channel.id, isMine: true, amount: 67, isAnonymous: false)]
    var visible = many
    visible.isAnonymousInStarReaction = false
    visible.leaders.swapAt(0, 3)
    var missingIdentity = visible
    missingIdentity.results = [:]
    var examples = [
        example("loading", loading), example("missing-target", empty),
        example("one-anonymous", one, limit: 1), example("mine-outside-three", many, identities: channels),
        example("mine-outside-three-after-slide", many, balance: 1, slider: 750, identities: channels),
        example("live-mine-inside-three", visible, live: true, slider: 700), example("live-single", one, live: true, limit: 1),
        example("wide-badge-missing-peers", missingIdentity, balance: 1_000_000, limit: 1_000_000, slider: 1_000_000),
    ]
    for amount in [49, 50, 99, 100, 249, 250, 499, 500, 1_999, 2_000, 9_999, 10_000, 1_099_999, 1_100_000, 2_345_678_901, 1_000_000_000_009] {
        var tier = visible
        tier.leaders = [.init(peerId: own.id, isMine: false, amount: Int64(amount), isAnonymous: false)]
        examples.append(example("live-tier-" + String(amount), tier, live: true))
    }
    return examples
}
