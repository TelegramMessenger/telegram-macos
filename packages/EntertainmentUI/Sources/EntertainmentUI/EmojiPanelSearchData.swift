import LoomCore
import TelegramCore
import Postbox

struct EmojiPanelSearchData {
    let values: [String]?
    let isLoading: Bool
    var files: [TelegramMediaFile] = []
    var packs = FoundStickerSets()
    var context: EmojiSearchContext?
}

struct EmojiPanelSearchPack {
    let info: StickerPackCollectionInfo
    let items: [StickerPackItem]
    let installed: Bool
}

func panelEmojiMatchingPacks(_ packs: FoundStickerSets, installedIds: Set<ItemCollectionId>) -> [EmojiPanelSearchPack] {
    guard !packs.infos.isEmpty, !packs.entries.isEmpty, let runtime = PanelEmojiCatalog.makeRuntime() else { return [] }
    var tokens: [ItemCollectionId: Int] = [:]
    func token(_ id: ItemCollectionId) -> Int {
        if let existing = tokens[id] { return existing }
        let next = tokens.count
        tokens[id] = next
        return next
    }

    let infos = packs.infos.compactMap { collectionId, value, _, installed in
        (value as? StickerPackCollectionInfo).map { (id: collectionId, info: $0, installed: installed) }
    }
    let infoValues: [Value] = infos.enumerated().map { index, entry in
        ["index": .int(index), "pack": .int(token(entry.id)), "installed": .bool(entry.installed), "local": .bool(installedIds.contains(entry.id))]
    }
    let items = packs.entries.compactMap { entry in
        (entry.item as? StickerPackItem).map { (pack: entry.index.collectionId, item: $0) }
    }
    let itemValues: [Value] = items.enumerated().map { index, entry in
        let id = entry.item.file.fileId
        return ["index": .int(index), "pack": .int(token(entry.pack)), "media": .string("\(id.namespace):\(id.id)")]
    }
    guard runtime.handle("searchPacks", [.list(infoValues), .list(itemValues)]),
          let rows = runtime.value(of: "matchingPacks")?.asList else { return [] }
    return rows.compactMap { value in
        guard case let .record(row) = value, let index = row["index"]?.asInt, infos.indices.contains(index),
              let selected = row["items"]?.asList else { return nil }
        let files = selected.compactMap { value in
            value.asInt.flatMap { items.indices.contains($0) ? items[$0].item : nil }
        }
        return EmojiPanelSearchPack(info: infos[index].info, items: files, installed: row["installed"] == .bool(true))
    }
}
