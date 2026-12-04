import Foundation
import LoomCore

typealias PeerId = Int64
extension PeerId {
    func toInt64() -> Int64 { self }
}

struct Peer {
    var id: PeerId
    var displayTitle: String
    func _asPeer() -> Peer { self }
}

struct PeerReference {
    init?(_ peer: Peer) {
        guard peer.id > 0 else { return nil }
    }
}

struct StoryId {
    var peerId: PeerId
    var id: Int32
}

struct TelegramMediaFile {
    var videoDuration: Double
    var isStreamable: Bool
}

struct TelegramMediaImage {
    var video: Bool?
}

struct StoryMedia {
    var content: Any?
    func _asMedia() -> Any? { content }
}

struct StoryPage {
    struct Item {
        struct Story {
            struct Views {
                var seenCount: Int
            }
            var id: Int32
            var timestamp: Int32
            var views: Views?
            var media: StoryMedia
            var privacy: EngineStoryPrivacy?
        }
        var peer: Peer?
        var id: StoryId
        var storyItem: Story
    }
    var items: [Item]
    var isLoading: Bool
    var hasCache: Bool
    var loadMoreToken: Int?
    var totalCount: Int
}

struct FixtureAccount {
    var peerId: PeerId = 1
    var account: Int { 1 }
}

struct MessageId {
    let peerId: PeerId
    let namespace: Int32
    let id: Int32
}

func thumbnail(account: Int, storyId: Int32, peer: PeerReference, image: TelegramMediaImage?, file: TelegramMediaFile?) -> Bool? {
    image != nil || file != nil ? true : nil
}

func stringForFullDate(timestamp: Int32) -> String { "Date \(timestamp)" }

public struct FoundStory {
    let item: StoryPage.Item

    public init(id: Int32, peer: Int64?, author: String, storyPeer: Int64? = nil, views: Int?, duration: Double? = nil,
                privacy: Int32? = nil, live: Bool = false, unsupported: Bool = false) {
        let media: Any?
        if unsupported { media = nil }
        else if let duration { media = TelegramMediaFile(videoDuration: duration, isStreamable: id.isMultiple(of: 2)) }
        else { media = TelegramMediaImage(video: live ? true : nil) }
        item = .init(peer: peer.map { Peer(id: $0, displayTitle: author) }, id: StoryId(peerId: storyPeer ?? peer ?? 0, id: id),
                     storyItem: .init(id: id, timestamp: 1_735_689_540 + id, views: views.map(StoryPage.Item.Story.Views.init),
                                      media: StoryMedia(content: media), privacy: privacy.flatMap(EngineStoryPrivacy.Base.init).map(EngineStoryPrivacy.init)))
    }
}

public func foundPage(_ stories: [FoundStory], loading: Bool, cache: Bool, more: Bool, total: Int) -> Value {
    StoryRecords.value(.init(items: stories.map(\.item), isLoading: loading, hasCache: cache, loadMoreToken: more ? 1 : nil, totalCount: total),
                       context: FixtureAccount())
}
