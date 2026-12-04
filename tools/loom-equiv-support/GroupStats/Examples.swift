import Cocoa
import LoomCore
import LoomTelegram
@testable import GroupStatsFixture

func groupStatsExamples() -> [ScreenExample] {
    let first = PeerId(9_007_199_254_740_993)
    let second = PeerId(9_007_199_254_740_992)
    let missing = PeerId(7)
    let blank = PeerId(8)
    let renamed = PeerId(9)
    let names = [
        first: Peer(rawDisplayTitle: String(repeating: "A very long display name ", count: 8)),
        second: Peer(rawDisplayTitle: "ليلى العربية"),
        blank: Peer(rawDisplayTitle: ""),
        renamed: Peer(rawDisplayTitle: "A replaced peer"),
    ]

    func example(_ name: String, _ stats: GroupStats? = nil, peers: [PeerId: Peer] = [:],
                 unavailable: Set<PeerId> = [], ids: [PeerId] = [], waiting: Bool = false,
                 equalColors: Bool = false) -> ScreenExample {
        ScreenExample(name: name, observedSlots: ["expanded"], makeLibrary: { log in
            let libraries = LoomLibraries([LoomTelegramLibraries.groupsStats, LoomTelegramLibraries.peers])
            libraries.implementSource("groupsStats.state") { _, _, update in
                if !waiting {
                    theme.colors.text = equalColors ? .green : .black
                    update(GroupStatsLoomLibrary.fixtureValue(stats, peers: peers, timeZone: log.environment.loomTimeZone))
                }
                return {}
            }
            libraries.implementSource("peers.get") { args, _, update in
                let requested = args.first?.asList ?? []
                if !requested.isEmpty && requested.map(\.text) != ids.map({ String($0.packed) }) {
                    log.failure = "Unexpected peer lookup ids: " + requested.map(\.text).joined(separator: ", ")
                }
                update(.list(requested.compactMap { value in
                    guard let packed = Int64(value.text), let peer = peers[PeerId(packed)],
                          !unavailable.contains(PeerId(packed)) else { return nil }
                    return ["id": value, "title": .string(peer.rawDisplayTitle), "avatar": .string("peer:" + value.text)]
                }))
                return {}
            }
            return libraries
        })
    }

    var one = GroupStats(members: .init(current: 10, previous: 10))
    one.topPosters = [.init(peerId: second, messageCount: 1, averageChars: 0)]
    let loaded = StatsGraph.Loaded(token: nil, data: #"{"x":[1767225600,1767312000,1767398400],"y":[1,2,1]}"#)
    var mixed = GroupStats(members: .init(current: 19_999, previous: 987),
                           messages: .init(current: -10, previous: 55),
                           viewers: .init(current: 0.25, previous: 0.5),
                           posters: .init(current: 4, previous: 0),
                           growthGraph: loaded,
                           newMembersBySourceGraph: .Failed(error: ""),
                           languagesGraph: .OnDemand(token: "languages"),
                           messagesGraph: .Failed(error: "Service unavailable"),
                           topHoursGraph: loaded,
                           topWeekdaysGraph: loaded)
    mixed.topPosters = [
        .init(peerId: first, messageCount: 22, averageChars: 54),
        .init(peerId: missing, messageCount: 20, averageChars: 23),
        .init(peerId: blank, messageCount: 17, averageChars: 10),
        .init(peerId: second, messageCount: 11, averageChars: -1),
        .init(peerId: renamed, messageCount: 0, averageChars: 3),
    ]
    mixed.topAdmins = [
        .init(peerId: second, deletedCount: 3, kickedCount: 0, bannedCount: 1),
        .init(peerId: renamed, deletedCount: 0, kickedCount: -1, bannedCount: 0),
    ]
    mixed.topInviters = [.init(peerId: renamed, inviteCount: 1), .init(peerId: first, inviteCount: -1)]

    let many = (10..<122).reversed().map { PeerId(Int64($0)) }
    let manyPeers = Dictionary(uniqueKeysWithValues: many.map { ($0, Peer(rawDisplayTitle: "Member \($0.packed)")) })
    let ranked = GroupStats(topPosters: many.map { .init(peerId: $0, messageCount: 10, averageChars: 15) },
                            topAdmins: [.init(peerId: many[0], deletedCount: 0, kickedCount: 1, bannedCount: 0),
                                        .init(peerId: many[1], deletedCount: 0, kickedCount: 0, bannedCount: 1)],
                            topInviters: [.init(peerId: many[2], inviteCount: 3)])
    return [
        example("waiting for data", waiting: true),
        example("loading"),
        example("empty", GroupStats()),
        example("one RTL name and zero secondary metric", one, peers: names, ids: [second]),
        example("overview and chart states, long names, missing and blank peers", mixed, peers: names, ids: [renamed, second, first]),
        example("peer disappears after Postbox read and text equals increase color", mixed, peers: names, unavailable: [renamed],
                ids: [renamed, second, first], equalColors: true),
        example("many rankings and independent expansion", ranked, peers: manyPeers, ids: many.reversed()),
        example("negative counts and zero previous value", GroupStats(members: .init(current: -3, previous: 2),
            messages: .init(current: -2, previous: 0), viewers: .init(current: 999, previous: -1))),
    ]
}
