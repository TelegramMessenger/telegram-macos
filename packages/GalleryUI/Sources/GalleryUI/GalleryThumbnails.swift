import InputDataUI
import TelegramMediaImages
import LoomCore
import LoomUI

final class GalleryThumbnails {
    let images = LoomMediaImages()
    var onUpdate: ((Value) -> Void)?
    private var keys: [AnyHashable: String] = [:]
    private var itemsByKey: [String: MGalleryItem] = [:]
    private var imageKeys: Set<String> = []
    private static let selectionDocument = try? LoomScreenSource.bundled(id: "gallery.thumbnail-selection", bundle: .module).bundledDocument()
    private lazy var selectionRuntime = Self.selectionDocument.map { LoomRuntime(document: $0, trust: .app) }
    private var nextKey = 0
    private var revision = 0
    private var selectedKey: String?
    private var records: [Value] = []
    private(set) var items: [MGalleryItem] = []

    func item(_ key: String) -> MGalleryItem? { itemsByKey[key] }

    func layoutItems(with galleryItems: [MGalleryItem], selectedIndex requested: Int, animated: Bool) {
        let (index, range) = thumbnailSelection(count: galleryItems.count, requested: requested) { galleryItems[$0].entry }
        let visibleItems = Array(galleryItems[range])
        if !Self.canReuseThumbnails(items, for: visibleItems) {
            updateItems(visibleItems)
        }
        selectedKey = galleryItems.indices.contains(index) ? keys[galleryItems[index].stableId] : nil
        revision += 1
        onUpdate?(.record([
            "index": .int(index), "total": .int(galleryItems.count),
            "items": .list(records), "selectedKey": selectedKey.map(Value.string) ?? .null,
            "revision": .int(revision), "animated": .bool(animated),
        ]))
    }

    static func canReuseThumbnails<Item: AnyObject>(_ current: [Item], for next: [Item]) -> Bool {
        current.count == next.count && current.elementsEqual(next, by: { $0 === $1 })
    }

    private func updateItems(_ visibleItems: [MGalleryItem]) {
        let changes = LoomListMerge.mergeSorted(left: items, right: visibleItems, id: \.stableId, isEqual: (==) as (MGalleryItem, MGalleryItem) -> Bool, comesBefore: (<) as (MGalleryItem, MGalleryItem) -> Bool)
            ?? LoomListMerge.mergeKeyed(left: items, right: visibleItems, id: \.stableId, isEqual: (==) as (MGalleryItem, MGalleryItem) -> Bool)
        for (_, item, _) in changes.inserted {
            if item is MGalleryPhotoItem || item is MGalleryPeerPhotoItem {
                item.fetch()
            }
        }
        items = visibleItems

        if !changes.removed.isEmpty {
            let liveIds = Set(items.map(\.stableId))
            let obsoleteKeys = keys.filter { !liveIds.contains($0.key) }
            images.remove(Array(obsoleteKeys.values))
            for (id, key) in obsoleteKeys {
                keys[id] = nil
                itemsByKey[key] = nil
                imageKeys.remove(key)
            }
        }

        var newImages: [String: LoomMediaImages.Item] = [:]
        let records: [Value] = items.map { item in
            let key: String
            if let existing = keys[item.stableId] {
                key = existing
            } else {
                key = String(nextKey)
                nextKey += 1
                keys[item.stableId] = key
            }
            if itemsByKey[key] !== item {
                itemsByKey[key] = item
                if let thumbnail = Self.thumbnail(for: item) {
                    newImages[key] = thumbnail
                    imageKeys.insert(key)
                } else if imageKeys.remove(key) != nil {
                    images.remove([key])
                }
            }
            return .record([
                "id": .string(key),
                "hasImage": .bool(imageKeys.contains(key)),
                "protected": .bool(item.entry.isProtected),
            ])
        }
        images.update(newImages)
        self.records = records
    }

    func thumbnailSelection(count: Int, requested: Int, entry: (Int) -> GalleryEntry) -> (index: Int, range: Range<Int>) {
        guard let selectionRuntime else { return (requested, 0 ..< 0) }
        let facts = (0 ..< count).map { Self.thumbnailFacts(entry($0)) }
        selectionRuntime.handle("select", [.list(facts), .int(requested)])
        guard case let .record(selection) = selectionRuntime.value(of: "selection"),
              let index = selection["index"]?.asInt,
              let start = selection["start"]?.asInt, let end = selection["end"]?.asInt,
              start >= 0, start <= end, end <= count else { return (requested, 0 ..< 0) }
        return (index, start ..< end)
    }

    private static func thumbnailFacts(_ entry: GalleryEntry) -> Value {
        let kind: String
        switch entry {
        case .message: kind = "message"
        case .photo: kind = "photo"
        case .media: kind = "media"
        case .instantMedia: kind = "instantMedia"
        }
        let message = entry.message
        return .record([
            "kind": .string(kind),
            "group": message?.groupInfo.map { .int(Int($0.stableId)) } ?? .null,
            "messageId": message.map { .int(Int($0.id.id)) } ?? .null,
            "peer": message.map { .int(Int($0.id.peerId.toInt64())) } ?? .null,
            "rich": .bool(message?.richText != nil),
        ])
    }

    private static func thumbnail(for item: MGalleryItem) -> LoomMediaImages.Item? {
        let account = item.context.account
        if let photo = item as? MGalleryPhotoItem, let dimensions = photo.media.representations.first?.dimensions.size {
            let reference = photo.entry.reference(for: photo.media)
            return .init(media: photo.media, dimensions: dimensions) { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true, applyOrientation: true)
            }
        }
        if let peerPhoto = item as? MGalleryPeerPhotoItem, let dimensions = peerPhoto.media.representations.first?.dimensions.size {
            let reference = peerPhoto.entry.reference(for: peerPhoto.media)
            return .init(media: peerPhoto.media, dimensions: dimensions) { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale)
            }
        }
        let file = (item as? MGalleryGIFItem)?.media ?? (item as? MGalleryVideoItem)?.media
        if let file {
            let reference = item.entry.reference(for: file)
            return .init(media: file, dimensions: file.videoSize) { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        }
        return nil
    }
}
