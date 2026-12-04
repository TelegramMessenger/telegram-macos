import Cocoa
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum FeaturedStickerPacksLoomLibrary {
    static func record(_ featured: [FeaturedStickerPackItem], installed: Set<ItemCollectionId>, files: LoomStickerFiles?) -> Value {
        .record([
            "ready": .bool(true),
            "installedIds": .record(Dictionary(uniqueKeysWithValues: installed.map { (collectionKey($0), .bool(true)) })),
            "items": .list(featured.map { item in
                let info = item.info._parse()
                let pack = CustomEmojiLoomLibrary.Pack(info: info, topItem: item.topItems.first, count: info.count)
                return .record([
                    "id": .string(String(info.id.id)),
                    "collectionKey": .string(collectionKey(info.id)),
                    "title": .string(info.title),
                    "shortName": .string(info.shortName),
                    "count": .int(Int(info.count)),
                    "thumbnail": .string(pack.thumbnail.flatMap { files?.register($0) } ?? ""),
                ])
            }),
        ])
    }

    private static func collectionKey(_ id: ItemCollectionId) -> String {
        "\(id.namespace):\(id.id)"
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.featuredStickers])
        let namespace = Namespaces.ItemCollection.CloudStickerPacks
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let postbox = context.account.postbox
        let featured = context.account.viewTracker.featuredStickerPacks()

        libraries.implementSource("featuredStickers.packs") { _, call, update in
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let disposable = (combineLatest(postbox.combinedView(keys: [key]), featured) |> deliverOnMainQueue).start(next: { view, featured in
                let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[namespace]
                guard let entries else {
                    update(record([], installed: [], files: files))
                    return
                }
                update(record(featured, installed: Set(entries.map { $0.id }), files: files))
            })
            return { disposable.dispose() }
        }
        libraries.implementAction("featuredStickers.open") { args, _ in
            if let preview = AppActions.perform(.stickerSettingsMakeStickerPackPreview, context, (nil, [.stickers(.name(args[0].text))])) ?? nil {
                showModal(with: preview, for: context.window)
            }
        }
        return libraries
    }
}
