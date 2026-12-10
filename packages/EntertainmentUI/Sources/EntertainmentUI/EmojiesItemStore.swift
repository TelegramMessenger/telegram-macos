import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

struct EmojiesItem: Equatable {
    struct Flags: OptionSet {
        let rawValue: UInt8
        static let premium = Flags(rawValue: 1 << 0)
        static let customEmoji = Flags(rawValue: 1 << 1)
        static let animatedSticker = Flags(rawValue: 1 << 2)
        static let bundle = Flags(rawValue: 1 << 3)
        static let template = Flags(rawValue: 1 << 4)
        static let labelIsStickerText = Flags(rawValue: 1 << 5)
    }

    let fileId: MediaId
    let collectionId: ItemCollectionId?
    let label: String
    let flags: Flags
    let attached: StickerPackItem?

    init(_ item: StickerPackItem) {
        self.init(accessor: item, collectionId: nil, attached: true)
    }

    init(file: TelegramMediaFile) {
        let item = StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: 0), file: file, indexKeys: [])
        self.init(accessor: item, collectionId: nil, attached: true, bundle: file.mimeType.hasPrefix("bundle"))
    }

    init(light item: StickerPackItem, collectionId: ItemCollectionId) {
        self.init(accessor: item, collectionId: collectionId, attached: false)
    }

    private init(accessor item: StickerPackItem, collectionId: ItemCollectionId?, attached: Bool, bundle: Bool = false) {
        let file = item.file
        var flags: Flags = []
        if file.isPremiumEmoji { flags.insert(.premium) }
        if file.isCustomEmoji { flags.insert(.customEmoji) }
        if file.isAnimatedSticker { flags.insert(.animatedSticker) }
        if file.isCustomTemplateEmoji { flags.insert(.template) }
        if bundle { flags.insert(.bundle) }
        let label: String
        if let alt = file.customEmojiAlt {
            label = alt
        } else if let text = file.stickerDisplayText {
            label = text
            flags.insert(.labelIsStickerText)
        } else {
            label = ""
        }
        self.fileId = file.fileId
        self.collectionId = collectionId
        self.label = label
        self.flags = flags
        self.attached = attached ? item : nil
    }

    var isPremium: Bool { flags.contains(.premium) }
    var isCustomEmoji: Bool { flags.contains(.customEmoji) }
    var isAnimatedSticker: Bool { flags.contains(.animatedSticker) }
    var isBundle: Bool { flags.contains(.bundle) }
    var isTemplate: Bool { flags.contains(.template) }
    var stickerText: String? { flags.contains(.labelIsStickerText) ? label : nil }
    var key: String { "\(fileId.namespace)_\(fileId.id)" }

    func matches(_ selected: EmojiesSectionRowItem.SelectedItem) -> Bool {
        switch selected.source {
        case let .custom(id):
            return fileId.id == id
        case let .builtin(emoji):
            return stickerText == emoji
        }
    }

    func stickerPackItem(_ file: TelegramMediaFile) -> StickerPackItem {
        attached ?? StickerPackItem(index: ItemCollectionItemIndex(index: 0, id: file.fileId.id), file: file, indexKeys: [])
    }

    static func parseKey(_ key: String) -> MediaId? {
        guard let separator = key.firstIndex(of: "_"), let namespace = Int32(key[..<separator]), let id = Int64(key[key.index(after: separator)...]) else {
            return nil
        }
        return MediaId(namespace: namespace, id: id)
    }

    static func ==(lhs: EmojiesItem, rhs: EmojiesItem) -> Bool {
        lhs.fileId == rhs.fileId
            && lhs.collectionId == rhs.collectionId
            && lhs.flags == rhs.flags
            && lhs.label == rhs.label
            && lhs.attached == rhs.attached
    }
}

final class EmojiesFileResolver {
    private struct Entry {
        var id: MediaId
        var file: TelegramMediaFile
        var previous: Int
        var next: Int
    }

    private let postbox: Postbox
    private let limit: Int
    private var slots: [MediaId: Int] = [:]
    private var entries: [Entry] = []
    private var oldest = -1
    private var newest = -1
    private var waiters: [MediaId: Bag<(TelegramMediaFile) -> Void>] = [:]
    private var pending: [ItemCollectionId: Set<MediaId>] = [:]
    private var inflight = Set<MediaId>()
    private var flushScheduled = false
    private let fetches = DisposableDict<Int>()
    private var fetchCounter = 0
    private var activeFetches = Set<Int>()

    init(postbox: Postbox, limit: Int = 384) {
        self.postbox = postbox
        self.limit = limit
    }

    deinit {
        fetches.dispose()
    }

    var cachedCount: Int { entries.count }

    func file(for item: EmojiesItem) -> TelegramMediaFile? {
        if let attached = item.attached {
            return attached.file._parse()
        }
        guard let slot = slots[item.fileId] else { return nil }
        markNewest(slot)
        return entries[slot].file
    }

    func resolve(_ item: EmojiesItem, _ completion: @escaping (TelegramMediaFile) -> Void) -> Disposable? {
        if let file = file(for: item) {
            completion(file)
            return nil
        }
        guard let collectionId = item.collectionId else { return nil }
        let id = item.fileId
        let bag = waiters[id] ?? Bag()
        waiters[id] = bag
        let index = bag.add(completion)
        enqueue(id, collectionId: collectionId)
        return ActionDisposable { [weak self, weak bag] in
            Queue.mainQueue().justDispatch {
                guard let self, let bag else { return }
                bag.remove(index)
                if bag.isEmpty, self.waiters[id] === bag {
                    self.waiters.removeValue(forKey: id)
                }
            }
        }
    }

    func prefetch<S: Sequence>(_ items: S) where S.Element == EmojiesItem {
        for item in items where item.attached == nil && slots[item.fileId] == nil {
            if let collectionId = item.collectionId {
                enqueue(item.fileId, collectionId: collectionId)
            }
        }
    }

    func reset() {
        slots.removeAll()
        entries.removeAll()
        oldest = -1
        newest = -1
        pending.removeAll()
        inflight.removeAll()
        waiters.removeAll()
        for key in activeFetches {
            fetches.set(nil, forKey: key)
        }
        activeFetches.removeAll()
    }

    private func markNewest(_ slot: Int) {
        guard newest != slot else { return }
        let previous = entries[slot].previous
        let next = entries[slot].next
        if previous >= 0 {
            entries[previous].next = next
        } else {
            oldest = next
        }
        entries[next].previous = previous
        entries[newest].next = slot
        entries[slot].previous = newest
        entries[slot].next = -1
        newest = slot
    }

    private func store(_ file: TelegramMediaFile, for id: MediaId) {
        guard limit > 0 else { return }
        let slot = entries.count < limit ? entries.count : oldest
        if let existing = slots.updateValue(slot, forKey: id) {
            slots[id] = existing
            entries[existing].file = file
            markNewest(existing)
            return
        }
        if slot == entries.count {
            entries.append(Entry(id: id, file: file, previous: newest, next: -1))
            if newest >= 0 {
                entries[newest].next = slot
            } else {
                oldest = slot
            }
            newest = slot
        } else {
            slots.removeValue(forKey: entries[slot].id)
            entries[slot].id = id
            entries[slot].file = file
            markNewest(slot)
        }
    }

    private func enqueue(_ id: MediaId, collectionId: ItemCollectionId) {
        guard !inflight.contains(id) else { return }
        inflight.insert(id)
        pending[collectionId, default: []].insert(id)
        guard !flushScheduled else { return }
        flushScheduled = true
        DispatchQueue.main.async { [weak self] in
            self?.flush()
        }
    }

    private func flush() {
        flushScheduled = false
        guard !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        fetchCounter &+= 1
        let key = fetchCounter
        activeFetches.insert(key)
        let signal = postbox.transaction { transaction -> [MediaId: TelegramMediaFile] in
            var result: [MediaId: TelegramMediaFile] = [:]
            for (collectionId, ids) in batch {
                var wanted = ids
                for item in transaction.getItemCollectionItems(collectionId: collectionId) {
                    guard let item = item as? StickerPackItem, wanted.remove(item.file.fileId) != nil else { continue }
                    result[item.file.fileId] = item.file._parse()
                    if wanted.isEmpty { break }
                }
            }
            return result
        } |> deliverOnMainQueue
        fetches.set(signal.start(next: { [weak self] result in
            guard let self else { return }
            self.activeFetches.remove(key)
            self.fetches.set(nil, forKey: key)
            for ids in batch.values {
                for id in ids {
                    self.inflight.remove(id)
                    let bag = self.waiters.removeValue(forKey: id)
                    guard let file = result[id] else { continue }
                    self.store(file, for: id)
                    for waiter in bag?.copyItems() ?? [] {
                        waiter(file)
                    }
                }
            }
        }), forKey: key)
    }
}

struct EmojiesInstalledPack {
    let info: StickerPackCollectionInfo
    let items: [EmojiesItem]
    let firstItem: StickerPackItem?
}

struct EmojiesInstalledView {
    let packs: [EmojiesInstalledPack]
    let lists: [OrderedItemListView]
}

final class EmojiesInstalledCache {
    fileprivate var packs: [ItemCollectionId: (token: Int, limit: Int, items: [EmojiesItem])] = [:]
}

enum EmojiesInstalledData {
    static func view(postbox: Postbox, namespace: ItemCollectionId.Namespace, orderedLists: [Int32], limit: Int, cache: Atomic<EmojiesInstalledCache>, filter: ((StickerPackItem) -> Bool)? = nil) -> Signal<EmojiesInstalledView, NoError> {
        let infosKey: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let listKeys: [PostboxViewKey] = orderedLists.map { .orderedItemList(id: $0) }
        return postbox.combinedView(keys: [infosKey] + listKeys) |> mapToSignal { view -> Signal<EmojiesInstalledView, NoError> in
            let lists = listKeys.compactMap { view.views[$0] as? OrderedItemListView }
            let entries = (view.views[infosKey] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
            return postbox.transaction { transaction -> EmojiesInstalledView in
                cache.with { cache -> EmojiesInstalledView in
                    var remaining = limit
                    var packs: [EmojiesInstalledPack] = []
                    var used = Set<ItemCollectionId>()
                    for entry in entries {
                        guard let info = entry.info as? StickerPackCollectionInfo else { continue }
                        let first = entry.firstItem as? StickerPackItem
                        used.insert(entry.id)
                        guard remaining > 0 else {
                            packs.append(EmojiesInstalledPack(info: info, items: [], firstItem: first))
                            continue
                        }
                        let token = EmojiPanelSkeletonPack.token(hash: info.hash, count: Int(entry.count), firstFileId: first?.file.fileId.id)
                        let items: [EmojiesItem]
                        if let cached = cache.packs[entry.id], cached.token == token, cached.limit >= remaining || cached.items.count < cached.limit {
                            items = Array(cached.items.prefix(remaining))
                        } else {
                            var read: [EmojiesItem] = []
                            for item in transaction.getItemCollectionItems(collectionId: entry.id) {
                                guard read.count < remaining else { break }
                                guard let item = item as? StickerPackItem else { continue }
                                if let filter, !filter(item) { continue }
                                read.append(EmojiesItem(light: item, collectionId: entry.id))
                            }
                            cache.packs[entry.id] = (token, remaining, read)
                            items = read
                        }
                        remaining -= items.count
                        packs.append(EmojiesInstalledPack(info: info, items: items, firstItem: first))
                    }
                    for id in Array(cache.packs.keys) where !used.contains(id) {
                        cache.packs.removeValue(forKey: id)
                    }
                    return EmojiesInstalledView(packs: packs, lists: lists)
                }
            }
        }
    }
}
