import EmojiCatalog
import LoomTelegramAPI
import SwiftSignalKit
import TelegramCore
import TelegramUtils

struct EmojiesInstalledView {
    let packs: [EmojiesPack]
    let lists: PickerEmojiData.Lists
}

typealias EmojiesFileResolver = LoomMediaBatch<EngineItemCollectionId, EngineMedia.Id, TelegramMediaFile>

extension LoomMediaBatch where Group == EngineItemCollectionId, Key == EngineMedia.Id, Item == TelegramMediaFile {
    func file(for item: EmojiesItem) -> TelegramMediaFile? {
        item.attached?.file._parse() ?? self.item(item.fileId)
    }

    func resolve(_ item: EmojiesItem, _ completion: @escaping (TelegramMediaFile?) -> Void) -> Disposable? {
        guard let pack = item.collectionId else { completion(file(for: item)); return nil }
        guard let cancel = resolve(item.fileId, in: pack, completion: completion) else { return nil }
        return ActionDisposable { Queue.mainQueue().justDispatch(cancel) }
    }

    func prefetch<S: Sequence>(_ items: S) where S.Element == EmojiesItem {
        for item in items where item.attached == nil {
            if let pack = item.collectionId { prefetch(item.fileId, in: pack) }
        }
    }
}
