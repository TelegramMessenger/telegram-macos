import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension TelegramEngine {
    func gifSearchPage(query: String, cursor: String?) -> Signal<ChatContextResultCollection?, NoError> {
        stickers.searchGifs(query: query, nextOffset: cursor ?? "")
    }
}

extension LoomAppDataAccountBackend {
    func animatedEmoji(_ requested: [String]) -> AppDataSignal {
        let texts = Set(requested)
        guard !texts.isEmpty else { return .single(LoomAppDataUpdate(["requested": [], "candidates": []])) }
        return engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> map { result in
            var files: [TelegramMediaFile] = []
            var candidates: [Value] = []
            if case let .result(_, items, _) = result {
                for item in items {
                    guard let text = item.file.stickerDisplayText, texts.contains(text) else { continue }
                    let file = item.file._parse()
                    files.append(file)
                    candidates.append(["id": .string(String(file.fileId.id)), "media": .string(file.stickerName), "stickerText": .string(text),
                                       "customEmojiText": .optionalString(item.file.customEmojiAlt)])
                }
            }
            return LoomAppDataUpdate(["requested": .list(requested.map(Value.string)), "candidates": .list(candidates)], native: files)
        }
    }
}
