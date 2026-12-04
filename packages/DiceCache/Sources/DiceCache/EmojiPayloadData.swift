import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox

typealias EmojiFile = (String, TelegramMediaFile)
typealias EmojiPayloadData = (String, Data?, TelegramMediaFile)

private func emojiStickerReference(_ file: TelegramMediaFile) -> StickerPackReference? {
    for attr in file.attributes {
        if case let .Sticker(_, reference, _) = attr {
            return reference
        }
    }
    return nil
}

func emojiResourceReference(_ file: TelegramMediaFile) -> MediaResourceReference {
    if let stickerReference = emojiStickerReference(file) {
        return FileMediaReference.stickerPack(stickerPack: stickerReference, media: file).resourceReference(file.resource)
    } else {
        return FileMediaReference.standalone(media: file).resourceReference(file.resource)
    }
}

func cachedEmojiPayloadData(files: [EmojiFile], cache: DicePayloadCache) -> [EmojiPayloadData]? {
    if files.isEmpty {
        return nil
    }
    var result: [EmojiPayloadData] = []
    result.reserveCapacity(files.count)
    for (symbol, file) in files {
        guard let data = cache.cachedValue(forKey: file.resource.id.stringRepresentation) else {
            return nil
        }
        result.append((symbol, data, file))
    }
    return result
}

func sameEmojiPayloadData(_ lhs: [EmojiPayloadData], _ rhs: [EmojiPayloadData]) -> Bool {
    if lhs.count != rhs.count {
        return false
    }
    for (left, right) in zip(lhs, rhs) {
        if left.0 != right.0 || left.2.resource.id != right.2.resource.id || left.1 != right.1 {
            return false
        }
    }
    return true
}

func emojiPayloadData(files: [EmojiFile], mediaBox: MediaBox, cache: DicePayloadCache, queue: Queue) -> Signal<[EmojiPayloadData], NoError> {
    if files.isEmpty {
        return .single([])
    }
    return Signal { subscriber in
        let disposable = DisposableSet()
        let resources = files.map { _, file in
            return mediaBox.resourceData(file.resource)
        }
        disposable.add((combineLatest(resources)
        |> deliverOn(queue)
        |> map { resources -> [EmojiPayloadData] in
            return zip(files, resources).map { value, resource in
                let data: Data?
                if resource.complete {
                    data = cache.value(forKey: value.1.resource.id.stringRepresentation, load: { resource.read() })
                } else {
                    data = nil
                }
                return (value.0, data, value.1)
            }
        }).start(next: subscriber.putNext, completed: subscriber.putCompletion))
        for (_, file) in files {
            disposable.add(fetchedMediaResource(mediaBox: mediaBox, userLocation: .other, userContentType: .other, reference: emojiResourceReference(file)).start())
        }
        return disposable
    }
    |> runOn(queue)
}
