import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    package func loomReadSyncedFeaturedStickerPacks() -> Signal<[FeaturedStickerPackItem], NoError> { account.viewTracker.featuredStickerPacks() }

    package func loomReorderStickerPacks(namespace: ItemCollectionId.Namespace, ids: [Int64]) -> Signal<Void, NoError> {
        account.postbox.transaction { transaction in
            let infos = transaction.getItemCollectionsInfos(namespace: namespace)
            let order = Dictionary(ids.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { first, _ in first })
            let sorted = infos.enumerated().sorted { lhs, rhs in
                let left = order[lhs.element.0.id] ?? ids.count + lhs.offset, right = order[rhs.element.0.id] ?? ids.count + rhs.offset
                return left < right
            }.map(\.element)
            guard sorted.map(\.0) != infos.map(\.0) else { return }
            addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
            transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: sorted)
        }
    }

    package func loomReadInstalledPacks(namespace: ItemCollectionId.Namespace) -> Signal<[StickerPackCollectionInfo], NoError> {
        account.postbox.combinedView(keys: [.itemCollectionInfos(namespaces: [namespace])]) |> map { view in
            guard let infos = view.views[.itemCollectionInfos(namespaces: [namespace])] as? ItemCollectionInfosView else { return [] }
            return (infos.entriesByNamespace[namespace] ?? []).compactMap { $0.info as? StickerPackCollectionInfo }
        }
    }
}
