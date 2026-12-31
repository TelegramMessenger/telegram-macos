import Foundation
import LoomCore

public struct PeerMediaTabsFacts: Equatable {
    public struct Gift: Equatable {
        let id: String
        let file: Int64

        public init(id: String, file: Int64) { (self.id, self.file) = (id, file) }
    }

    public var titles: [String] = []
    public var selected = 0
    public var label = ""
    public var gifts: [Gift] = []
    public var giftTab: Int?
    public var tint: String?
    public var inContent = true
    public var maxWidth: CGFloat = 0
    public var mainIds: [Int32?] = []
    public var own = false
    public var canEdit = false
    public var edge: Value = .null
    public var accountCounts: Value = .null

    public init() {}

    public var value: Value {
        .record([
            "titles": .list(titles.map { .string($0) }),
            "selected": .int(selected),
            "label": .string(label),
            "gifts": .list(gifts.map { .record(["id": .string($0.id), "file": .string(String($0.file))]) }),
            "giftTab": .int(giftTab ?? -1),
            "tint": tint.map(Value.string) ?? .null,
            "inContent": .bool(inContent),
            "maxWidth": .double(Double(maxWidth)),
            "mainIds": .list(mainIds.map { $0.map { .int(Int($0)) } ?? .null }),
            "own": .bool(own), "canEdit": .bool(canEdit), "edge": edge, "accountCounts": accountCounts,
        ])
    }
}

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
