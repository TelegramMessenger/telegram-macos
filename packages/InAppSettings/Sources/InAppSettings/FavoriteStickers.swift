import Postbox
import SwiftSignalKit
import TelegramCore

public func saveFavoriteSticker(_ file: TelegramMediaFile, engine: TelegramEngine, limit: Int) -> Signal<Int?, NoError> {
    saveFavoriteSticker(file, postbox: engine.account.postbox, limit: limit) { engine.stickers.loadedStickerPack(reference: $0, forceActualized: false) }
}

public func saveFavoriteSticker(_ file: TelegramMediaFile, postbox: Postbox, limit: Int, pack: (StickerPackReference) -> Signal<LoadedStickerPack, NoError>) -> Signal<Int?, NoError> {
    var words: Signal<[String]?, NoError> = .single([])
    for case let .Sticker(_, reference?, _) in file.attributes {
        words = pack(reference) |> mapToSignal { pack in
            switch pack {
            case .fetching: return .complete()
            case .none: return .single(nil)
            case let .result(_, items, _): return .single(items.first { $0.file.fileId == file.fileId }?.getStringRepresentationsOfIndexKeys() ?? [])
            }
        } |> take(1)
    }
    return words |> mapToSignal { words in
        guard let words else { return .single(nil) }
        return postbox.transaction { transaction in
            let count = transaction.getOrderedListItemIds(collectionId: Namespaces.OrderedItemList.CloudSavedStickers).count
            addSavedSticker(transaction: transaction, file: file, stringRepresentations: words, limit: limit)
            return count
        }
    }
}
