import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

public final class LoomStickerSets {
    public typealias Edit = Signal<Bool, Void>
    public typealias Source = (references: [StickerPackReference], emoji: Bool, composer: () -> (Bool, Int64?, Bool),
                               bind: ([String: TelegramMediaFile]) -> Void, presentation: () -> AnyObject,
                               rename: (LoomCall, String, @escaping (String) -> Edit) -> Void,
                               pick: (LoomCall, String, [String], @escaping (ImportSticker) -> Edit) -> Void)
    private struct SetData {
        let info: StickerPackCollectionInfo
        var items: [StickerPackItem]
        var files: [String: TelegramMediaFile]
        var reference: StickerPackReference { .id(id: info.id.id, accessHash: info.accessHash) }
        var owned: Bool { info.id.namespace == Namespaces.ItemCollection.CloudStickerPacks && info.flags.contains(.isCreator) && !info.flags.contains(.isEmoji) }
    }

    private let source: Source
    private var staged: [LoadedStickerPack] = []
    private var revision = 0
    private var sets: [String: SetData] = [:]

    public init(_ source: Source) { self.source = source }

    private func tracking<T, E>(_ signal: Signal<T, E>) -> Signal<T, E> {
        let token = source.presentation()
        return signal |> afterDisposed { withExtendedLifetime(token) {} }
    }

    func start(_ engine: TelegramEngine, _ requestRead: LoomReadRequest, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> () -> Void {
        if requestRead.operation == .composer {
            let (available, price, normal) = source.composer()
            emit(LoomAppDataUpdate(["hasChat": .bool(available), "paidMessageStars": price.map { .int(Int($0)) } ?? .null, "normalState": .bool(normal)]))
        } else if case let .setContents(snapshot) = requestRead.fields {
            if snapshot == revision { emit(LoomAppDataUpdate(contents())) }
        } else {
            let reads = source.references.map { engine.stickers.loadedStickerPack(reference: $0, forceActualized: true) }
            let signal: Signal<[LoadedStickerPack], NoError> = reads.isEmpty ? .single([]) : combineLatest(reads)
            let task = (tracking(signal) |> deliverOnMainQueue).start(next: { [weak self] results in
                guard let self else { return }
                self.revision += 1
                self.staged = results
                let statuses: [Value] = results.map {
                    switch $0 {
                    case .none: return "missing"
                    case .fetching: return "fetching"
                    case .result: return "found"
                    }
                }
                emit(LoomAppDataUpdate(["id": .int(self.revision), "statuses": .list(statuses)]))
            })
            return task.dispose
        }
        return {}
    }

    private func contents() -> Value {
        var media: [String: TelegramMediaFile] = [:]
        sets.removeAll(keepingCapacity: true)
        let packs = staged.compactMap { result -> Value? in
            guard case let .result(accessor, items, installed) = result else { return nil }
            let info = accessor._parse(), key = String(info.id.id)
            let kind = info.id.namespace == Namespaces.ItemCollection.CloudMaskPacks ? "masks"
                : info.id.namespace == Namespaces.ItemCollection.CloudEmojiPacks ? "emoji" : "stickers"
            var pack = SetData(info: info, items: items, files: [:])
            let files = items.map { item -> Value in
                let file = item.file._parse(), id = String(file.fileId.id)
                let premium = file.isPremiumSticker
                if sets[key] == nil, pack.files[id] == nil {
                    pack.files[id] = file
                    let suffix = key + "/" + id
                    media["packFile:" + suffix] = file
                    if premium {
                        media["packPremium:" + suffix] = file
                        if let effect = file.premiumEffect { media["packEffect:" + suffix] = file.withUpdatedResource(effect.resource) }
                    }
                }
                let mask = file.attributes.contains { if case .Sticker(_, _, .some) = $0 { return true }; return false }
                return ["id": .string(id), "emojiText": .optionalString(item.file.customEmojiAlt),
                        "stickerText": .optionalString(item.file.stickerDisplayText), "premium": .bool(premium), "mask": .bool(mask),
                        "dimensions": Self.dimensions(file.dimensions), "effectDimensions": premium ? Self.dimensions(file.premiumEffect?.dimensions) : .null]
            }
            if sets[key] == nil { sets[key] = pack }
            return ["id": .string(key), "kind": .string(kind), "title": .string(info.title), "name": .string(info.shortName),
                    "installed": .bool(installed), "own": .bool(pack.owned), "files": .list(files)]
        }
        source.bind(media)
        return ["id": .int(revision), "packs": .list(packs)]
    }

    private static func dimensions(_ size: PixelDimensions?) -> Value {
        guard let size else { return .null }
        return ["width": .double(Double(size.width)), "height": .double(Double(size.height))]
    }

    func perform(_ engine: TelegramEngine, _ requestAction: LoomActionRequest, _ call: LoomCall) {
        let stickers = engine.stickers
        if case let .installSets(keys) = requestAction.fields {
            let operations = keys.compactMap { sets[$0.text] }.map { stickers.addStickerPackInteractively(info: $0.info, items: $0.items) }
            if !operations.isEmpty { _ = tracking(combineLatest(operations)).start() }
            return
        }
        let key: String
        switch requestAction.fields {
        case .moveSticker(let id, _, _), .deleteSet(let id), .deleteSticker(_, let id, _), .renameSet(_, let id, _), .editSticker(_, let id, _, _): key = id
        default: return
        }
        guard let pack = sets[key], !source.emoji, pack.owned else {
            if case .deleteSticker(let event, _, _) = requestAction.fields { call.send(event, [false]) }
            return
        }
        let reference = pack.reference
        switch requestAction.fields {
        case .deleteSet:
            _ = tracking(stickers.deleteStickerSet(packReference: reference)).start()
        case .moveSticker(_, let inputFile, let index):
            guard let file = pack.files[inputFile], pack.items.indices.contains(index) else { return }
            _ = tracking(stickers.reorderSticker(sticker: .standalone(media: file), position: index)).start()
        case .deleteSticker(let inputEvent, _, let inputFile):
            let id = inputFile, event = inputEvent
            guard let file = pack.files[id] else { return call.send(event, [false]) }
            _ = (tracking(stickers.deleteStickerFromStickerSet(sticker: .stickerPack(stickerPack: reference, media: file))) |> deliverOnMainQueue).start(
                error: { _ in call.send(event, [false]) }, completed: { [weak self] in
                    self?.sets[key]?.items.removeAll { $0.file.fileId == file.fileId }
                    self?.sets[key]?.files[id] = nil
                    call.send(event, [true])
                })
        case .renameSet(let inputEvent, _, let inputTitle):
            source.rename(call, inputTitle) { title in
                call.send(inputEvent, [.string(title)])
                return stickers.renameStickerSetWithResult(packReference: reference, title: title) |> mapError { _ in () }
            }
        case .editSticker(let inputEvent, _, let inputOperation, let inputFile):
            let id = inputFile, previous = pack.files[id]
            guard Value.string(inputOperation) != "replace" || previous != nil else { return }
            let emojis = pack.items.first { $0.file.fileId == previous?.fileId }?.getStringRepresentationsOfIndexKeys() ?? []
            source.pick(call, inputOperation, emojis) { input in
                func status(_ value: Value) { call.send(inputEvent, [Value.string(inputOperation), value, Value.string(inputFile)]) }
                status("pending")
                let upload: Edit
                if let previous {
                    upload = stickers.replaceStickerWithResult(previousSticker: .stickerPack(stickerPack: reference, media: previous), sticker: input) |> mapError { _ in () }
                } else {
                    upload = stickers.addStickerToStickerSet(packReference: reference, sticker: input) |> mapError { _ in () }
                }
                return upload |> deliverOnMainQueue |> beforeNext { status($0 ? "done" : "failed") } |> mapError { _ in status("failed") }
            }
        default: break
        }
    }
}
