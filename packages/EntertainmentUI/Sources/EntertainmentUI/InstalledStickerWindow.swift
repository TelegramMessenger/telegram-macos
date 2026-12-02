import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

final class InstalledStickerPage {
    static let capacity = 64

    let center: ItemCollectionViewEntryIndex
    let ids: Set<Int64>
    var initialFiles: [Int64: TelegramMediaFile]?

    init(center: ItemCollectionViewEntryIndex, items: [StickerPackItem], warm: Bool) {
        self.center = center
        ids = Set(items.map { $0.file.fileId.id })
        if warm {
            initialFiles = Dictionary(items.map { ($0.file.fileId.id, $0.file._parse()) }, uniquingKeysWith: { first, _ in first })
        }
    }

    func load(_ postbox: Postbox) -> Signal<[Int64: TelegramMediaFile], NoError> {
        let center = self.center
        let ids = self.ids
        return postbox.itemCollectionsView(orderedItemListCollectionIds: [], namespaces: [center.collectionId.namespace], aroundIndex: center, count: Self.capacity + 2)
            |> take(1)
            |> mapToSignal { view -> Signal<[Int64: TelegramMediaFile], NoError> in
                var files: [Int64: TelegramMediaFile] = [:]
                for entry in view.entries where entry.index.collectionId == center.collectionId {
                    if let item = entry.item as? StickerPackItem, ids.contains(item.file.fileId.id) {
                        files[item.file.fileId.id] = item.file._parse()
                    }
                }
                if files.count == ids.count { return .single(files) }
                return postbox.transaction { transaction in
                    var result = files
                    for case let item as StickerPackItem in transaction.getItemCollectionItems(collectionId: center.collectionId) {
                        let id = item.file.fileId.id
                        if ids.contains(id), result[id] == nil { result[id] = item.file._parse() }
                    }
                    return result
                }
            }
    }
}

final class InstalledStickerWindow {
    private final class Loaded {
        let page: InstalledStickerPage
        let result = Promise<[Int64: TelegramMediaFile]>()
        var files: [Int64: TelegramMediaFile]?

        init(_ page: InstalledStickerPage) { self.page = page }
    }

    private let loadFiles: (InstalledStickerPage) -> Signal<[Int64: TelegramMediaFile], NoError>
    private var recent: [Loaded] = []

    init(loadFiles: @escaping (InstalledStickerPage) -> Signal<[Int64: TelegramMediaFile], NoError>) {
        self.loadFiles = loadFiles
    }

    func reset() { recent.removeAll() }

    private func load(_ page: InstalledStickerPage) -> Loaded {
        let load: Loaded
        if let last = recent.last, last.page === page {
            load = last
        } else if let index = recent.firstIndex(where: { $0.page === page }) {
            load = recent.remove(at: index)
            recent.append(load)
        } else {
            load = Loaded(page)
            recent.append(load)
            if recent.count > 6 { recent.removeFirst() }
            if let initial = page.initialFiles {
                page.initialFiles = nil
                load.files = initial
                load.result.set(.single(initial))
            } else {
                load.result.set(loadFiles(page) |> deliverOnMainQueue |> map { [weak load] files in
                    load?.files = files
                    return files
                })
            }
        }
        return load
    }

    func prefetch(_ page: InstalledStickerPage) { _ = load(page) }

    func source(_ page: InstalledStickerPage, id: Int64) -> StickersPanelLoomLibrary.Source {
        let load = load(page)
        if let file = load.files?[id] { return .file(file) }
        return .loading(load.result.get() |> take(1) |> map { $0[id] })
    }
}
