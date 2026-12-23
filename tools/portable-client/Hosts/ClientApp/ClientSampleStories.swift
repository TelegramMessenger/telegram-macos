import Foundation
import Postbox
import TelegramCore

enum ClientSampleStories {
    private struct Story {
        let minutes: Int32
        let file: String
        var size = PixelDimensions(width: 1920, height: 1200)
        var text = ""
        var links: [(part: String, type: MessageTextEntityType)] = []
        var isCloseFriends = false
        var source: Int?
    }

    private static let people: [(person: Int, seen: Int32, stories: [Story])] = [
        (0, 1, [
            Story(minutes: 320, file: "photo.png", text: "Good morning"),
            Story(minutes: 45, file: "photo.jpg", size: PixelDimensions(width: 512, height: 512), text: "The first light over the old bridge. We walked the whole lake path before breakfast, and the notes from the way are on telegram.org, ask @kite_helper_bot for the map.",
                  links: [("telegram.org", .Url), ("@kite_helper_bot", .Mention), ("old bridge", .Bold)]),
            Story(minutes: 12, file: "video.mp4", size: PixelDimensions(width: 320, height: 180), text: "With sound"),
        ]),
        (3, 0, [Story(minutes: 70, file: "video.mp4", size: PixelDimensions(width: 320, height: 180)), Story(minutes: 30, file: "photo.png", source: 0)]),
        (2, 0, [Story(minutes: 150, file: "photo.jpg", size: PixelDimensions(width: 512, height: 512), text: "For close friends only", isCloseFriends: true)]),
        (1, 9, [Story(minutes: 600, file: "photo.png", text: "Seen yesterday")]),
    ]
    private static let own = [Story(minutes: 200, file: "photo.jpg", size: PixelDimensions(width: 512, height: 512), text: "My first story from this client")]
    private static let base: Int64 = 9500

    static let files: [(Int64, String)] = (people.map(\.stories) + [own]).enumerated().flatMap { person, stories in
        stories.enumerated().flatMap { index, story -> [(Int64, String)] in
            let id = resource(person, index)
            return [(id, story.file)] + (story.file.hasSuffix("mp4") ? [(id + 50, "video.jpg")] : [])
        }
    }

    private static func resource(_ person: Int, _ index: Int) -> Int64 { base + Int64(person * 10 + index) }

    static func fill(_ transaction: Transaction, own account: PeerId, people peers: [Peer], now: Int32) {
        for (row, entry) in people.enumerated() { store(entry.stories, of: peers[entry.person].id, row, seen: entry.seen, peers, transaction, now) }
        store(own, of: account, people.count, seen: 1, peers, transaction, now)
        let state = CodableEntry(Stories.SubscriptionsState(opaqueState: "sample", refreshId: 1, hasMore: false))
        transaction.replaceAllStorySubscriptions(key: .filtered, state: state, peerIds: [account] + people.map { peers[$0.person].id })
        transaction.replaceAllStorySubscriptions(key: .hidden, state: state, peerIds: [])
    }

    private static func store(_ stories: [Story], of peer: PeerId, _ row: Int, seen: Int32, _ peers: [Peer], _ transaction: Transaction, _ now: Int32) {
        let items = stories.enumerated().compactMap { index, story -> StoryItemsTableEntry? in
            let item = Stories.Item(
                id: Int32(index + 1), timestamp: now - story.minutes * 60, expirationTimestamp: now - story.minutes * 60 + 86_400, media: media(story, resource(row, index)), alternativeMediaList: [], mediaAreas: [], text: story.text,
                entities: story.links.compactMap { part, type in
                    let range = (story.text as NSString).range(of: part)
                    return range.location == NSNotFound ? nil : MessageTextEntity(range: range.location ..< range.location + range.length, type: type)
                },
                views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: !story.isCloseFriends, isCloseFriends: story.isCloseFriends, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false,
                isMy: false, myReaction: nil, forwardInfo: story.source.map { .known(peerId: peers[$0].id, storyId: 1, isModified: false) }, music: nil, authorId: nil, folderIds: nil
            )
            guard let value = CodableEntry(Stories.StoredItem.item(item)) else { return nil }
            transaction.setStory(id: StoryId(peerId: peer, id: item.id), value: value)
            return StoryItemsTableEntry(value: value, id: item.id, expirationTimestamp: item.expirationTimestamp, isCloseFriends: item.isCloseFriends, isLiveStream: false)
        }
        transaction.setStoryItems(peerId: peer, items: items)
        if let entry = CodableEntry(Stories.PeerState(maxReadId: seen)) { transaction.setPeerStoryState(peerId: peer, state: StoredStoryPeerState(entry: entry, maxSeenId: seen)) }
    }

    private static func media(_ story: Story, _ id: Int64) -> Media {
        func picture(_ id: Int64) -> TelegramMediaImageRepresentation {
            TelegramMediaImageRepresentation(dimensions: story.size, resource: LocalFileMediaResource(fileId: id), progressiveSizes: [], immediateThumbnailData: nil)
        }
        guard story.file.hasSuffix("mp4") else {
            return TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: id), representations: [picture(id)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        }
        return TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: id), partialReference: nil, resource: LocalFileMediaResource(fileId: id), previewRepresentations: [picture(id + 50)], videoThumbnails: [], immediateThumbnailData: nil,
                                 mimeType: "video/mp4", size: nil, attributes: [.Video(duration: 4, size: story.size, flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil)], alternativeRepresentations: [])
    }
}
