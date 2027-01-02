import LoomApp

public let peerMediaInitialTabs: LoomRecord = [
    "titles": [], "selected": 0, "label": "", "gifts": [], "giftTab": -1,
    "tint": .null, "inContent": true, "maxWidth": 0.0, "mainIds": [],
    "own": false, "canEdit": false, "edge": .null, "accountCounts": .null,
]

public func peerMediaPageFacts<Tab: PeerMediaTab>(_ tabs: [PeerMediaTabEntry<Tab>], bot: Bool, channel: Bool, observedAt: Double) -> [String: Value] {
    [
        "tabCandidates": .list(tabs.map { .record(["id": .int(Int($0.tag.rawValue)), "exists": .bool($0.exists), "loaded": .bool($0.hasLoaded)]) }),
        "bot": .bool(bot),
        "channel": .bool(channel),
        "observedAt": .double(observedAt),
    ]
}

public func peerMediaTaggedCounts<Tab: PeerMediaTab>(photos: Int32, videos: Int32, split: Bool, count: (Tab) -> Int32?) -> [Int32: Int32] {
    let modes: [Tab] = [.gifs, .file, .webpage, .voice, .music, .polls]
    var result = [Tab.photoOrVideo.rawValue: photos + videos]
    for mode in modes { result[mode.rawValue] = count(mode) }
    if split { result[10] = photos; result[11] = videos }
    return result
}

public func peerMediaCountFacts(_ counts: [Int32: Int32]) -> Value {
    .list(counts.sorted { $0.key < $1.key }.map { .record(["id": .int(Int($0.key)), "count": .int(Int($0.value))]) })
}

public func peerMediaDirectoryFacts<Tab: PeerMediaTab>(_ tabs: [Tab], counts: [Int32: Int32], visible: Bool, bot: Bool) -> LoomRecord {
    [
        "ids": .list(tabs.map { .int(Int($0.rawValue)) }), "counts": .record(Dictionary(uniqueKeysWithValues: counts.map { (String($0.key), Value.int(Int($0.value))) })),
        "visible": .bool(visible), "bot": .bool(bot),
    ]
}
