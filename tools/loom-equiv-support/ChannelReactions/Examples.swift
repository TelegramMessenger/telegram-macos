import LoomCore
@testable import ChannelReactionsFixture

func channelreactionsExamples() -> [ScreenExample] {
    let family = "👨‍👩‍👧‍👦"
    let long = FixtureDomain.strings[2]
    let rtl = FixtureDomain.strings[3]
    let available = AvailableReactions(reactions: [
        .init(.builtin(family), 10), .init(.stars, 80), .init(.builtin(rtl), 12),
        .init(.builtin(long), 13), .init(.builtin(family), 14), .init(.custom(17), 18),
    ])
    func sample(_ name: String, _ allowed: PeerAllowedReactions?, _ reactions: AvailableReactions, _ paid: Bool?,
                maximum: Int32? = nil, limit: Int32 = 11, boost: Value = .null) -> ScreenExample {
        let input = fixture(allowed, reactions, maximum, limit, paid)
        var functions = input.functions
        functions["channelReactions.boostLevel"] = boost
        return ScreenExample(name: name, state: input.state, functions: functions, events: [
            "primary": [], "picked": ["80", "⭐"], "select": ["max_limit", 1],
            "input": ["emojies", "", .list([])], "toggle": ["enabled"],
        ])
    }
    return [
        sample("unknown", nil, available, nil, limit: 0),
        sample("empty-catalog", .all, .init(reactions: []), false, maximum: -2, limit: -1),
        sample("disabled-keeps-draft", .empty, available, true, maximum: 99),
        sample("one", .limited([.builtin(family)]), available, false, maximum: 1),
        sample("all-in-order", .all, available, false),
        sample("limited-missing-duplicate-and-paid", .limited([.custom(.max), .builtin("absent"), .stars, .builtin(long),
                                                                .custom(.max), .custom(.max), .builtin(rtl), .builtin(family)]),
               available, true, boost: 0),
        sample("paid-without-picker-star", .limited([]), .init(reactions: [.init(.builtin(rtl), 12)]), true),
    ]
}
