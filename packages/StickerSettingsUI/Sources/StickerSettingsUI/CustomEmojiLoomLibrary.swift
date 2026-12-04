import Cocoa
import InAppSettings
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum CustomEmojiLoomLibrary {
    struct Pack {
        let info: StickerPackCollectionInfo
        let topItem: StickerPackItem?
        let count: Int32

        var thumbnail: TelegramMediaFile? {
            guard let thumbnail = info.thumbnail else { return topItem?.file._parse() }
            return TelegramMediaFile(
                fileId: MediaId(namespace: 0, id: info.id.id),
                partialReference: nil,
                resource: thumbnail.resource,
                previewRepresentations: [thumbnail],
                videoThumbnails: [],
                immediateThumbnailData: nil,
                mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker",
                size: nil,
                attributes: [.FileName(fileName: "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)],
                alternativeRepresentations: []
            )
        }
    }

    static func record(_ packs: [Pack], files: LoomStickerFiles?) -> Value {
        .record(["ready": .bool(true), "items": .list(packs.map { pack in
            .record([
                "id": .string(String(pack.info.id.id)),
                "title": .string(pack.info.title),
                "shortName": .string(pack.info.shortName),
                "count": .int(Int(pack.count)),
                "thumbnail": .string(pack.count > 0 ? pack.thumbnail.flatMap { files?.register($0) } ?? "" : ""),
            ])
        })])
    }

    static func make(context: any AccountContextProtocol) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.customEmoji, LoomTelegramLibraries.stickerPreview])
        let namespace = Namespaces.ItemCollection.CloudEmojiPacks
        let key: PostboxViewKey = .itemCollectionInfos(namespaces: [namespace])
        let postbox = context.account.postbox

        libraries.implementSource("customEmoji.packs") { _, call, update in
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let disposable = (postbox.combinedView(keys: [key]) |> deliverOnMainQueue).start(next: { view in
                let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[namespace] ?? []
                let packs = entries.compactMap { entry -> Pack? in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    return Pack(info: info, topItem: entry.firstItem as? StickerPackItem, count: entry.count)
                }
                update(record(packs, files: files))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("customEmoji.suggestion") { _, _, update in
            update(.bool(FastSettings.suggestSwapEmoji))
            return {}
        }
        libraries.implementAction("customEmoji.setSuggestion") { args, _ in
            FastSettings.toggleSwapEmoji(args[0].isTruthy)
        }
        libraries.implementAction("customEmoji.openPack") { args, _ in
            if let preview = AppActions.perform(.stickerSettingsMakeStickerPackPreview, context, (nil, [.emoji(.name(args[0].text))])) ?? nil {
                showModal(with: preview, for: context.window)
            }
        }
        libraries.implementAction("customEmoji.removePack") { args, _ in
            guard let id = Int64(args[0].text) else { return }
            _ = context.engine.stickers.removeStickerPackInteractively(id: ItemCollectionId(namespace: namespace, id: id), option: .delete).start()
        }
        libraries.implementAction("customEmoji.movePack") { args, _ in
            guard let id = Int64(args[0].text), let reference = Int64(args[1].text), id != reference else { return }
            let after = args[2].isTruthy
            _ = postbox.transaction { transaction -> Void in
                var infos = transaction.getItemCollectionsInfos(namespace: namespace)
                guard let source = infos.firstIndex(where: { $0.0.id == id }) else { return }
                let info = infos.remove(at: source)
                if let target = infos.firstIndex(where: { $0.0.id == reference }) {
                    infos.insert(info, at: after ? target + 1 : target)
                } else {
                    infos.append(info)
                }
                addSynchronizeInstalledStickerPacksOperation(transaction: transaction, namespace: namespace, content: .sync, noDelay: false)
                transaction.replaceItemCollectionInfos(namespace: namespace, itemCollectionInfos: infos)
            }.start()
        }
        libraries.implementAction("stickerPreview.openBot") { _, _ in
            AppActions.perform(.stickerSettingsOpenStickersBot, context)
        }
        return libraries
    }
}
