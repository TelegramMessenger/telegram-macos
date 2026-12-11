import Foundation
import SwiftSignalKit

struct MediaId: Hashable {
    let namespace: Int32
    let id: Int64
}

struct ItemCollectionId: Hashable {
    let id: Int64
}

final class TelegramMediaFile {
    let fileId: MediaId

    init(_ id: Int) {
        fileId = MediaId(namespace: 1, id: Int64(id))
    }

    func _parse() -> TelegramMediaFile { self }
}

final class StickerPackItem {
    let file: TelegramMediaFile
    init(_ file: TelegramMediaFile) { self.file = file }
}

struct EmojiesItem {
    let collectionId: ItemCollectionId?
    let fileId: MediaId
    let attached: StickerPackItem?
}

final class Postbox {
    let packs: [[StickerPackItem]]

    init(count: Int) {
        packs = (0 ..< count).map { pack in
            (0 ..< 64).map { StickerPackItem(TelegramMediaFile(pack * 64 + $0)) }
        }
    }

    func items(_ pack: Int) -> [EmojiesItem] {
        packs[pack].map { EmojiesItem(collectionId: ItemCollectionId(id: Int64(pack)), fileId: $0.file.fileId, attached: nil) }
    }

    func transaction<T>(_ body: @escaping (Postbox) -> T) -> Signal<T, NoError> {
        .single(body(self))
    }

    func getItemCollectionItems(collectionId: ItemCollectionId) -> [AnyObject] {
        packs[Int(collectionId.id)]
    }
}

func heapKiB() -> Int {
    var stats = malloc_statistics_t()
    malloc_zone_statistics(nil, &stats)
    return stats.size_in_use / 1024
}

func fetch(_ items: [EmojiesItem], _ resolver: EmojiesFileResolver) {
    var received = 0
    let disposables = items.compactMap { item in
        resolver.resolve(item) { file in
            precondition(file.fileId == item.fileId)
            received += 1
        }
    }
    let deadline = Date(timeIntervalSinceNow: 5)
    while received < items.count && deadline.timeIntervalSinceNow > 0 {
        _ = RunLoop.main.run(mode: .default, before: Date(timeIntervalSinceNow: 0.001))
    }
    disposables.forEach { $0.dispose() }
    precondition(received == items.count)
}

func verify(_ store: Postbox) {
    let items = store.items(0)
    for limit in [0, 1, 2, 16] {
        let resolver = EmojiesFileResolver(postbox: store, limit: limit)
        var expected = [Int]()
        var random = UInt64(711)
        for _ in 0 ..< 500 {
            random = random &* 6364136223846793005 &+ 1
            let id = Int((random >> 32) % 23)
            let item = items[id]
            let present = expected.contains(id)
            let file = resolver.file(for: item)
            precondition((file != nil) == present)
            if present {
                precondition(file === store.packs[0][id].file)
                expected.removeAll { $0 == id }
            } else {
                fetch([item], resolver)
            }
            expected.append(id)
            if expected.count > limit { expected.removeFirst() }
            precondition(resolver.cachedCount == expected.count)
        }
        resolver.reset()
        precondition(resolver.cachedCount == 0 && items.allSatisfy { resolver.file(for: $0) == nil })
        let attached = EmojiesItem(collectionId: nil, fileId: items[0].fileId, attached: store.packs[0][0])
        precondition(resolver.file(for: attached) === store.packs[0][0].file && resolver.cachedCount == 0)
    }
}

let mode = CommandLine.arguments.dropFirst().first ?? "hits"
let store = Postbox(count: 24)
if mode == "verify" {
    verify(store)
    print("verified eviction order, zero and unit limits, reset, misses, attached files and returned identities")
    exit(0)
}
precondition(["single", "hits", "full", "churn", "mixed"].contains(mode))
let pages = store.packs.indices.map(store.items)
let initial = Array(pages.prefix(mode == "hits" || mode == "single" ? 1 : 6).joined())
let before = heapKiB()
var resolver: EmojiesFileResolver? = EmojiesFileResolver(postbox: store)
weak var observed = resolver
fetch(initial, resolver!)
let opened = heapKiB()
var checksum: Int64 = 0
var accesses = 0
if mode == "churn" || mode == "mixed" {
    for index in 0 ..< 384 {
        let items = pages[(index + 6) % pages.count]
        fetch(items, resolver!)
        if mode == "mixed" {
            for _ in 0 ..< 4 {
                for item in items {
                    checksum &+= resolver!.file(for: item)!.fileId.id
                    accesses += 1
                }
            }
        }
    }
} else {
    let items = mode == "single" ? Array(initial.prefix(1)) : initial
    for offset in 0 ..< 131072 {
        let file = resolver!.file(for: items[offset % items.count])!
        checksum &+= file.fileId.id
        accesses += 1
    }
}
let used = heapKiB()
let count = resolver!.cachedCount
resolver!.reset()
let reset = heapKiB()
resolver = nil
RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
precondition(observed == nil)
let idle = heapKiB()
print("mode=\(mode) cached=\(count) accesses=\(accesses) checksum=\(checksum) beforeKiB=\(before) openKiB=\(opened) usedKiB=\(used) resetKiB=\(reset) idleKiB=\(idle) growthKiB=\(used - opened)")
