import Foundation
import TelegramRust

package struct NewsStickyAvatarRuns<ID: Hashable> {
    package struct Post {
        let id: ID
        let channel: AnyHashable
        let galleryTop, galleryHeight: CGFloat
        let galleryOffset: () -> CGFloat
        package init(id: ID, channel: AnyHashable, galleryTop: CGFloat, galleryHeight: CGFloat, galleryOffset: @escaping () -> CGFloat) {
            (self.id, self.channel, self.galleryTop, self.galleryHeight, self.galleryOffset) = (id, channel, galleryTop, galleryHeight, galleryOffset)
        }
    }

    package struct Feed {
        let count: Int
        let revision: Int?
        let row: (Int) -> ObjectIdentifier
        let height: (Int) -> CGFloat
        let post: (Int) -> Post?
        package init(count: Int, revision: Int?, row: @escaping (Int) -> ObjectIdentifier, height: @escaping (Int) -> CGFloat, post: @escaping (Int) -> Post?) {
            (self.count, self.revision, self.row, self.height, self.post) = (count, revision, row, height, post)
        }
    }

    private final class Storage {
        let id: UInt64
        var input: [UInt64] = []
        var output: [UInt64] = []
        init(source: UInt64) { var empty: UInt8 = 0; id = telegram_news_avatars_open(source, &empty, 0).object ?? 0 }
        deinit { if id != 0 { _ = loom_bridge_free(id) } }
    }

    package private(set) var placement = NewsStickyAvatars.Placement<ID>()
    private var storage: Storage?
    private var ids: [ID?] = []
    private var galleries: [(index: Int, top: CGFloat, bottom: CGFloat, offset: () -> CGFloat)] = []
    private var cachedRows: [ObjectIdentifier] = []
    private var cachedHeights: [CGFloat] = []
    private var cachedRevision: Int?
    private var cachedCount = 0

    package init() {}

    private mutating func ensureStorage() -> Storage {
        if isKnownUniquelyReferenced(&storage), let storage { return storage }
        let next = Storage(source: storage?.id ?? 0)
        storage = next
        return next
    }

    @_specialize(exported: true, where ID == AnyHashable)
    package mutating func suspend() -> Set<ID> {
        let affected = Set(placement.rows.compactMap { $0.value == .own ? nil : $0.key })
        placement = NewsStickyAvatars.Placement<ID>()
        if storage != nil {
            var a: UInt8 = 0, b: UInt8 = 0
            _ = telegram_news_avatars_suspend(ensureStorage().id, &a, 0, &b, 0)
        }
        return affected
    }

    @_specialize(exported: true, where ID == AnyHashable)
    package mutating func update(_ feed: Feed, viewportTop: CGFloat, viewportInset: CGFloat, viewportHeight: CGFloat) -> (changed: Set<ID>, rebuilt: Bool) {
        let visibleBottom = viewportTop + max(0, viewportHeight - viewportInset)
        let store = ensureStorage()
        let rebuilt = needsRebuild(feed)
        var changed = Set<ID>()
        store.input.removeAll(keepingCapacity: true)
        if rebuilt {
            ids.removeAll(keepingCapacity: true)
            ids.reserveCapacity(feed.count)
            galleries.removeAll(keepingCapacity: true)
            store.input.reserveCapacity(4 + feed.count * 5)
            store.input.append(contentsOf: [Double(viewportTop).bitPattern, Double(viewportInset).bitPattern, Double(viewportHeight).bitPattern, UInt64(feed.count)])
            var top: CGFloat = 0, lastChannel: AnyHashable?, channelCode: Int64 = 0, postCount = 0
            for index in 0 ..< feed.count {
                let height = feed.height(index), bottom = top + height
                if let post = feed.post(index) {
                    if lastChannel != post.channel { channelCode &+= 1; lastChannel = post.channel }
                    ids.append(post.id)
                    postCount += 1
                    var offset: CGFloat = 0
                    if post.galleryHeight > 0 {
                        galleries.append((index, top, bottom, post.galleryOffset))
                        if top < visibleBottom && bottom > viewportTop { offset = post.galleryOffset() }
                    }
                    store.input.append(contentsOf: [UInt64(bitPattern: channelCode), Double(height).bitPattern, Double(post.galleryTop).bitPattern, Double(post.galleryHeight).bitPattern, Double(offset).bitPattern])
                } else {
                    lastChannel = nil
                    ids.append(nil)
                    store.input.append(contentsOf: [0, Double(height).bitPattern, 0, 0, 0])
                }
                top = bottom
            }
            let needed = 1 + feed.count * 6
            if store.output.count < needed { store.output = [UInt64](repeating: 0, count: needed) }
            guard telegram_news_avatars_rebuild(store.id, store.input, store.input.count * 8, &store.output, store.output.count * 8) == TELEGRAM_RUST_DONE else { return (changed, rebuilt) }
            var next: [ID: NewsStickyAvatars.RowAvatar] = [:]
            next.reserveCapacity(postCount)
            for index in 0 ..< feed.count where store.output[1 + index * 2] != 0 {
                guard let id = ids[index] else { continue }
                let avatar = Self.decodeAvatar(store.output[1 + index * 2], store.output[2 + index * 2])
                next[id] = avatar
                if (placement.rows[id] ?? .own) != avatar { changed.insert(id) }
            }
            for (id, avatar) in placement.rows where (next[id] ?? .own) != avatar { changed.insert(id) }
            placement.rows = next
            placement.pinned = Self.decodePinned(store.output, start: 1 + feed.count * 2, count: Int(store.output[0]), ids: ids)
        } else {
            store.input.append(contentsOf: [Double(viewportTop).bitPattern, Double(viewportInset).bitPattern, Double(viewportHeight).bitPattern, 0])
            var offsetCount: UInt64 = 0
            var cursor = newsPartitionIndex(count: galleries.count) { galleries[$0].bottom <= viewportTop }
            while cursor < galleries.count, galleries[cursor].top < visibleBottom {
                let value = galleries[cursor].offset()
                if value != 0 {
                    store.input.append(UInt64(galleries[cursor].index))
                    store.input.append(Double(value).bitPattern)
                    offsetCount += 1
                }
                cursor += 1
            }
            store.input[3] = offsetCount
            let needed = 2 + ids.count * 7
            if store.output.count < needed { store.output = [UInt64](repeating: 0, count: needed) }
            guard telegram_news_avatars_scroll(store.id, store.input, store.input.count * 8, &store.output, store.output.count * 8) == TELEGRAM_RUST_DONE else { return (changed, rebuilt) }
            let updateCount = Int(store.output[0]), pinnedCount = Int(store.output[1])
            for item in 0 ..< updateCount {
                let base = 2 + item * 3
                guard let id = ids[Int(store.output[base])] else { continue }
                let packed = store.output[base + 1]
                placement.rows[id] = Self.decodeAvatar(packed & 0xFF, store.output[base + 2])
                if (packed >> 8) != 0 { changed.insert(id) }
            }
            placement.pinned = Self.decodePinned(store.output, start: 2 + updateCount * 3, count: pinnedCount, ids: ids)
        }
        return (changed, rebuilt)
    }

    private static func decodeAvatar(_ mode: UInt64, _ xBits: UInt64) -> NewsStickyAvatars.RowAvatar {
        let x = CGFloat(Double(bitPattern: xBits))
        return mode == 2 ? .init(mode: .own, x: x) : mode == 3 ? .init(mode: .end, x: x) : .init(mode: .hidden, x: 0)
    }

    private static func decodePinned(_ output: [UInt64], start: Int, count: Int, ids: [ID?]) -> [NewsStickyAvatars.Pinned<ID>] {
        (0 ..< count).compactMap { item in
            let b = start + item * 4
            guard let first = ids[Int(output[b])], let owner = ids[Int(output[b + 1])] else { return nil }
            return .init(id: first, owner: owner, x: CGFloat(Double(bitPattern: output[b + 2])), y: CGFloat(Double(bitPattern: output[b + 3])))
        }
    }

    private mutating func needsRebuild(_ feed: Feed) -> Bool {
        if let revision = feed.revision, cachedRevision == revision, cachedCount == feed.count { return false }
        let indices = 0 ..< feed.count
        if feed.revision == nil {
            guard !(feed.count == cachedRows.count && indices.allSatisfy { cachedRows[$0] == feed.row($0) && cachedHeights[$0] == feed.height($0) }) else { return false }
            cachedRows = indices.map(feed.row)
            cachedHeights = indices.map(feed.height)
        } else {
            cachedRows.removeAll(keepingCapacity: false)
            cachedHeights.removeAll(keepingCapacity: false)
        }
        (cachedRevision, cachedCount) = (feed.revision, feed.count)
        return true
    }
}
