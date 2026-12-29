import EmojiCatalog
import InlineStickerLayer
import LoomCore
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

    func resolve(_ item: EmojiesItem, _ completion: @escaping (TelegramMediaFile) -> Void) -> Disposable? {
        if let attached = item.attached { completion(attached.file._parse()); return nil }
        guard let pack = item.collectionId, let cancel = resolve(item.fileId, in: pack, completion: completion) else { return nil }
        return ActionDisposable { Queue.mainQueue().justDispatch(cancel) }
    }

    func prefetch<S: Sequence>(_ items: S) where S.Element == EmojiesItem {
        for item in items where item.attached == nil {
            if let pack = item.collectionId { prefetch(item.fileId, in: pack) }
        }
    }
}
