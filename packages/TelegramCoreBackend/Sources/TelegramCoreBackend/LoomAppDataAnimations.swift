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
        return engine.stickers.loadedStickerPack(reference: .animatedEmoji, forceActualized: false) |> map { [name = hooks.stickerName] result in
            var files: [TelegramMediaFile] = []
            var candidates: [Value] = []
            if case let .result(_, items, _) = result {
                for item in items {
                    guard let text = item.file.stickerDisplayText, texts.contains(text) else { continue }
                    let file = item.file._parse()
                    files.append(file)
                    candidates.append(["id": .string(String(file.fileId.id)), "media": .string(name(file)), "stickerText": .string(text),
                                       "customEmojiText": .optionalString(item.file.customEmojiAlt)])
                }
            }
            return LoomAppDataUpdate(["requested": .list(requested.map(Value.string)), "candidates": .list(candidates)], native: files)
        }
    }

    func gifSource(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        guard let media = hooks.gifMedia(call) else { return {} }
        if requestRead.operation == .gifRestriction {
            emit(LoomAppDataUpdate(media.restriction().map { ["untilDate": .int(Int($0.0)), "personal": .bool($0.1)] } ?? .null))
            return {}
        }
        guard case .savedGifs(true) = requestRead.fields else {
            emit(LoomAppDataUpdate(["items": []]))
            return {}
        }
        let saved = engine.loomReadOrderedMedia(listId: Namespaces.OrderedItemList.CloudRecentGifs, limit: .max)
        return (saved |> deliverOnMainQueue).start(next: { entries in
            var page = AnimationPage()
            for entry in entries { page.append(entry.media._parse(), type: "gif", photo: false, media: true) }
            media.bind("recent", page.files, true)
            emit(LoomAppDataUpdate(["items": .list(page.items)]))
        }).dispose
    }

    func performGif(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let media = hooks.gifMedia(call) else { return }
        switch requestAction.fields {
        case .setGifSaved(let inputId, let inputSaved):
            guard let file = media.file(inputId) else { return }
            if inputSaved {
                _ = addSavedGif(postbox: engine.account.postbox, fileReference: .savedGif(media: file)).startStandalone()
            } else {
                _ = removeSavedGif(postbox: engine.account.postbox, mediaId: file.fileId).startStandalone()
            }
        case .cancelGifSearch(let inputKey): media.request(inputKey, nil)
        case .searchGifs(let inputEvent, let inputKey, let inputQuery, let inputCursor, let generation, let seconds):
            let key = inputKey, cursor = inputCursor
            var search = engine.gifSearchPage(query: inputQuery, cursor: cursor)
            if seconds > 0 { search = search |> delay(seconds, queue: .mainQueue()) }
            let request = MetaDisposable()
            media.request(key, request)
            request.set((search |> then(.single(nil)) |> take(1) |> deliverOnMainQueue).start(next: { [bind = media.bind] collection in
                var page = AnimationPage()
                for result in collection?.results ?? [] {
                    switch result {
                    case let .externalReference(item):
                        page.append(nil, result: result.id, type: item.type, photo: item.content?.dimensions != nil, media: item.content != nil)
                    case let .internalReference(item):
                        page.append(item.file, result: result.id, type: item.type, photo: item.image?.representations.isEmpty == false, media: item.file != nil)
                    }
                }
                bind(key, page.files, cursor.isEmpty)
                call.send(inputEvent, [.string(key), .string(inputQuery), .string(cursor), .int(generation), .list(page.items), .string(collection?.nextOffset ?? "")])
            }))
        default: break
        }
    }
}

private struct AnimationPage {
    var items: [Value] = []
    var files: [String: TelegramMediaFile] = [:]
    private var seen = Set<String>()

    mutating func append(_ file: TelegramMediaFile?, result: String = "", type: String, photo: Bool, media: Bool) {
        let id = file.map { "\($0.fileId.namespace)_\($0.fileId.id)" } ?? "result_" + result
        guard seen.insert(id).inserted else { return }
        files[id] = file
        items.append(["id": .string(id), "file": .bool(file != nil), "type": .string(type), "hasPhoto": .bool(photo), "hasMedia": .bool(media)])
    }
}
