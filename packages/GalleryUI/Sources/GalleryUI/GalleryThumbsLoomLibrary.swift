import Cocoa
import ChatHistoryModel
import TGUIKit
import SwiftSignalKit
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import LoomCore
import LoomTelegram
import LoomUI

final class GalleryThumbsLoomLibrary {
    let images = LoomMediaImages()
    private let state = ValuePromise<Value>(.record(["items": .list([]), "selectedKey": .null, "revision": .int(0), "animated": .bool(false)]))
    private var keys: [AnyHashable: String] = [:]
    private var itemsByKey: [String: MGalleryItem] = [:]
    private var imageKeys: Set<String> = []
    private var nextKey = 0
    private var revision = 0
    private var selectedKey: String?
    private var records: [Value] = []
    private var loomViewProvider: (() -> LoomView?)?
    private(set) var items: [MGalleryItem] = []

    func attach(_ provider: @escaping () -> LoomView?) {
        self.loomViewProvider = provider
    }

    func contains(_ hitView: NSView?, at windowPoint: NSPoint) -> Bool {
        guard let loomView = loomViewProvider?(), let hitView, hitView === loomView || hitView.isDescendant(of: loomView) else { return false }
        let point = loomView.convert(windowPoint, from: nil)
        return itemsByKey.keys.contains { key in
            guard let cell = loomView.element(id: key) else { return false }
            return loomView.absoluteFrame(cell).contains(point)
        }
    }

    private func publish(_ records: [Value], animated: Bool) {
        self.records = records
        state.set(.record(["items": .list(records), "selectedKey": selectedKey.map(Value.string) ?? .null, "revision": .int(revision), "animated": .bool(animated)]))
    }

    func install(into libraries: LoomLibraries, interactions: GalleryInteractions) {
        libraries.implementSource("galleryThumbs.state") { [self] _, _, update in
            let disposable = state.get().start(next: update)
            return { disposable.dispose() }
        }
        libraries.implementAction("galleryThumbs.select") { [self] args, _ in
            guard let key = args.first?.asString, let item = itemsByKey[key] else { return }
            interactions.select(item)
        }
    }

    @discardableResult
    func layoutItems(with galleryItems: [MGalleryItem], selectedIndex index: Int, animated: Bool) -> UpdateTransition<MGalleryItem> {
        let visibleItems = Self.visibleItems(galleryItems, selectedIndex: index)
        let (deleted, inserted, updated) = mergeListsStableWithUpdates(leftList: items, rightList: visibleItems)
        for index in deleted.reversed() {
            items.remove(at: index)
        }
        for (index, item, _) in inserted {
            items.insert(item, at: index)
            if item is MGalleryPhotoItem || item is MGalleryPeerPhotoItem {
                item.fetch()
            }
        }
        for (index, item, _) in updated {
            items[index] = item
        }

        let liveIds = Set(items.map(\.stableId))
        let obsoleteKeys = keys.filter { !liveIds.contains($0.key) }
        images.remove(Array(obsoleteKeys.values))
        for (id, key) in obsoleteKeys {
            keys[id] = nil
            itemsByKey[key] = nil
            imageKeys.remove(key)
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
        selectedKey = galleryItems.indices.contains(index) ? keys[galleryItems[index].stableId] : nil
        revision += 1
        publish(records, animated: animated)
        if animated {
            let published = revision
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self, self.revision == published else { return }
                self.publish(self.records, animated: false)
            }
        }

        return UpdateTransition(deleted: deleted, inserted: inserted.map { ($0.0, $0.1) }, updated: updated.map { ($0.0, $0.1) })
    }

    static func visibleItems(_ items: [MGalleryItem], selectedIndex: Int) -> [MGalleryItem] {
        let range = visibleRange(count: items.count, selectedIndex: selectedIndex) { items[$0].entry }
        return range.count > 1 ? Array(items[range]) : []
    }

    static func visibleRange(count: Int, selectedIndex: Int, entry: (Int) -> GalleryEntry) -> Range<Int> {
        let all = 0 ..< count
        if all.contains(where: {
            if case .instantMedia = entry($0) { return true }
            return false
        }) {
            return all
        }
        guard all.contains(selectedIndex) else { return 0 ..< 0 }
        guard case let .message(historyEntry) = entry(selectedIndex) else { return all }
        guard let message = historyEntry.message else { return 0 ..< 0 }

        let rich = message.richText != nil
        guard rich || message.groupInfo != nil else { return 0 ..< 0 }
        func matches(_ index: Int) -> Bool {
            guard let candidate = entry(index).message else { return false }
            if rich {
                return candidate.richText != nil && candidate.id.id == message.id.id && candidate.id.peerId == message.id.peerId
            }
            return candidate.groupInfo == message.groupInfo
        }
        var lower = selectedIndex
        var upper = selectedIndex + 1
        while lower > 0 && matches(lower - 1) { lower -= 1 }
        while upper < count && matches(upper) { upper += 1 }
        return lower ..< upper
    }

    private static func thumbnail(for item: MGalleryItem) -> LoomMediaImages.Item? {
        let account = item.context.account
        if let photo = item as? MGalleryPhotoItem, let dimensions = photo.media.representations.first?.dimensions.size {
            let reference = photo.entry.imageReference(photo.media)
            let access = photo.secureIdAccessContext
            return .init(media: photo.media, dimensions: dimensions) { scale in
                chatWebpageSnippetPhoto(account: account, imageReference: reference, scale: scale, small: true, secureIdAccessContext: access, applyOrientation: true)
            }
        }
        if let peerPhoto = item as? MGalleryPeerPhotoItem, let dimensions = peerPhoto.media.representations.first?.dimensions.size {
            let reference = peerPhoto.entry.imageReference(peerPhoto.media)
            return .init(media: peerPhoto.media, dimensions: dimensions) { scale in
                chatMessagePhoto(account: account, imageReference: reference, scale: scale)
            }
        }
        let file = (item as? MGalleryGIFItem)?.media ?? (item as? MGalleryVideoItem)?.media
        if let file {
            let reference = item.entry.fileReference(file)
            return .init(media: file, dimensions: file.videoSize) { scale in
                chatMessageVideo(account: account, fileReference: reference, scale: scale)
            }
        }
        return nil
    }
}
