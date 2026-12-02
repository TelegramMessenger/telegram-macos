import AlertsUI
import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum ArchivedStickerPacksLoomLibrary {
    static func record(_ packs: [ArchivedStickerPackItem]?, installed: Set<ItemCollectionId>, removing: Set<ItemCollectionId>, files: LoomStickerFiles?) -> Value {
        guard let packs else {
            return .record(["loaded": .bool(false), "empty": .bool(false), "items": .list([])])
        }
        let visible = packs.filter { !installed.contains($0.info.id) }
        return .record([
            "loaded": .bool(true),
            "empty": .bool(packs.isEmpty),
            "items": .list(visible.map { item in
                let pack = CustomEmojiLoomLibrary.Pack(info: item.info, topItem: item.topItems.first, count: item.info.count)
                return .record([
                    "id": .string(String(item.info.id.id)),
                    "title": .string(item.info.title),
                    "shortName": .string(item.info.shortName),
                    "count": .int(Int(item.info.count)),
                    "removing": .bool(removing.contains(item.info.id)),
                    "thumbnail": .string(pack.thumbnail.flatMap { files?.register($0) } ?? ""),
                ])
            }),
        ])
    }

    static func make(context: any AccountContextProtocol, archived: [ArchivedStickerPackItem]? = nil, updatedPacks: (([ArchivedStickerPackItem]?) -> Void)? = nil) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.archivedStickers, LoomTelegramLibraries.ui])
        libraries.useFullHeaderConfirmations(fallbackWindow: context.window)
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        let key: PostboxViewKey = .itemCollectionIds(namespaces: [namespace])
        let postbox = context.account.postbox
        let engine = context.engine

        let stickerPacks = Promise<[ArchivedStickerPackItem]?>()
        stickerPacks.set(.single(archived) |> then(engine.stickers.archivedStickerPacks() |> map { Optional($0) }))
        let removing = ValuePromise<Set<ItemCollectionId>>(Set(), ignoreRepeated: true)
        var removingValue = Set<ItemCollectionId>()
        let removeDisposables = DisposableDict<ItemCollectionId>()
        var current: [ArchivedStickerPackItem]?

        libraries.implementSource("archivedStickers.packs") { _, call, update in
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let installed: Signal<Set<ItemCollectionId>, NoError> = .single(Set()) |> then(postbox.combinedView(keys: [key]) |> map { view in
                (view.views[key] as? ItemCollectionIdsView)?.idsByNamespace[namespace] ?? Set()
            })
            let reported = stickerPacks.get().start(next: { packs in
                current = packs
                updatedPacks?(packs)
            })
            let disposable = (combineLatest(stickerPacks.get(), installed, removing.get()) |> deliverOnMainQueue).start(next: { packs, installed, removing in
                update(record(packs, installed: installed, removing: removing, files: files))
            })
            return {
                reported.dispose()
                disposable.dispose()
            }
        }
        libraries.implementAction("archivedStickers.open") { args, _ in
            if let preview = AppActions.perform(.stickerSettingsMakeStickerPackPreview, context, (nil, [.stickers(.name(args[0].text))])) ?? nil {
                showModal(with: preview, for: context.window)
            }
        }
        libraries.implementAction("archivedStickers.remove") { args, _ in
            guard let id = Int64(args[0].text), let info = current?.first(where: { $0.info.id.id == id })?.info, !removingValue.contains(info.id) else { return }
            removingValue.insert(info.id)
            removing.set(removingValue)
            let applyPacks: Signal<Void, NoError> = stickerPacks.get()
                |> filter { $0 != nil }
                |> take(1)
                |> deliverOnMainQueue
                |> mapToSignal { packs -> Signal<Void, NoError> in
                    if let packs {
                        stickerPacks.set(.single(packs.filter { $0.info.id != info.id }))
                    }
                    return .complete()
                }
            removeDisposables.set((engine.stickers.removeArchivedStickerPack(info: info) |> then(applyPacks) |> deliverOnMainQueue).start(completed: {
                removingValue.remove(info.id)
                removing.set(removingValue)
            }), forKey: info.id)
        }
        return libraries
    }
}
