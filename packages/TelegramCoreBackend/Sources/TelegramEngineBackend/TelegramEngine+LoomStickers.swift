import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    public static func resolveEmojiFiles(account: Account, ids: [Int64]) -> Signal<[Int64: TelegramMediaFile], NoError> {
        TelegramEngine(account: account).stickers.resolveInlineStickers(fileIds: ids)
    }

    package func loomReorderStickerPacks(namespace: EngineItemCollectionId.Namespace, ids: [Int64]) -> Signal<Void, NoError> {
        data.get(EngineData.Item.ItemCollections.InstalledPackInfos(namespace: namespace)) |> mapToSignal { [stickers] infos in
            let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
            let sorted = infos.enumerated().sorted { lhs, rhs in
                let left = order[lhs.element.id.id] ?? ids.count + lhs.offset, right = order[rhs.element.id.id] ?? ids.count + rhs.offset
                return left < right
            }.map(\.element.id)
            guard sorted != infos.map(\.id) else { return .single(Void()) }
            return stickers.reorderStickerPacks(namespace: namespace, itemIds: sorted) |> map { _ -> Void in } |> then(.single(Void()))
        }
    }

    package func loomReadInstalledPacks(namespace: EngineItemCollectionId.Namespace) -> Signal<[StickerPackCollectionInfo], NoError> {
        data.subscribe(EngineData.Item.ItemCollections.InstalledPackInfos(namespace: namespace)) |> map { $0.compactMap { $0.info as? StickerPackCollectionInfo } }
    }
}
