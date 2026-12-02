import Cocoa
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit
import EntertainmentUI

enum GroupStickerSetLoomLibrary {
    typealias Pack = GroupEmojiPackLoomLibrary.Pack

    private final class Session {
        var installed: [(pack: Pack, count: Int32, selectable: Bool)] = []
        var initial: Pack?
        var resolved: Pack?

        func pack(id: String) -> Pack? {
            [resolved, initial].compactMap { $0 }.first { $0.id == id } ?? installed.first { $0.pack.id == id }?.pack
        }

        func file(media: String) -> TelegramMediaFile? {
            [resolved, initial].compactMap { $0 }.first { $0.media == media }?.thumbnail
                ?? installed.first { $0.pack.media == media }?.pack.thumbnail
        }
    }

    static func record(_ pack: Pack, count: Int32, selectable: Bool = true) -> Value {
        guard case var .record(fields) = pack.record else { return pack.record }
        fields["count"] = .int(Int(count))
        fields["selectable"] = .bool(selectable)
        return .record(fields)
    }

    static func mentionLinks(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: "@([A-Za-z0-9_]+)") else { return text }
        return regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text), withTemplate: "[@$1]($1)")
    }

    static func initialState(context: any AccountContextProtocol) -> [String: Value] {
        [
            "prefix": .string(context.meUrlPrefix + "addstickers/"),
            "pastePrefix": .string(context.meUrlDisplayPrefix + "addstickers/"),
        ]
    }

    static func make(context: any AccountContextProtocol, peerId: PeerId) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupStickerSet, LoomTelegramLibraries.groupEmojiPack, LoomTelegramLibraries.stickerPreview])
        let session = Session()
        let layers = GroupEmojiPackLoomLibrary.thumbnailLayers(context: context) { session.file(media: $0) }
        var bound = false

        libraries.implementSource("groupStickerSet.installed") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.layers = layers
                if !bound {
                    bound = true
                    for (key, value) in initialState(context: context) {
                        screen.set(key, value)
                    }
                }
            }
            let key = PostboxViewKey.itemCollectionInfos(namespaces: [Namespaces.ItemCollection.CloudStickerPacks])
            let subscription = (context.account.postbox.combinedView(keys: [key]) |> deliverOnMainQueue).start(next: { view in
                let entries = (view.views[key] as? ItemCollectionInfosView)?.entriesByNamespace[Namespaces.ItemCollection.CloudStickerPacks] ?? []
                session.installed = entries.compactMap { entry in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    let item = entry.firstItem as? StickerPackItem
                    return (Pack(info: info, item: item), info.count == 0 ? entry.count : info.count, item != nil)
                }
                update(.list(session.installed.map { record($0.pack, count: $0.count, selectable: $0.selectable) }))
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupStickerSet.initial") { _, _, update in
            let subscription = (context.engine.peers.peerSpecificStickerPack(peerId: peerId) |> deliverOnMainQueue).start(next: { data in
                if let (info, items) = data.packInfo {
                    let pack = Pack(info: info._parse(), item: items.first as? StickerPackItem)
                    session.initial = pack
                    update(.record(["ready": .bool(true), "pack": record(pack, count: Int32(items.count))]))
                } else {
                    session.initial = nil
                    update(.record(["ready": .bool(true), "pack": .null]))
                }
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupStickerSet.resolve") { args, _, update in
            let name = args[0].text
            guard !name.isEmpty else {
                session.resolved = nil
                update(.null)
                return {}
            }
            session.resolved = nil
            let subscription = (context.engine.stickers.loadedStickerPack(reference: .name(name), forceActualized: false) |> deliverOnMainQueue).start(next: { result in
                var loading = false
                var resolved: Value = .null
                switch result {
                case .fetching:
                    loading = true
                case .none:
                    session.resolved = nil
                case let .result(info, items, _):
                    let pack = Pack(info: info._parse(), item: items.first)
                    session.resolved = pack
                    resolved = record(pack, count: Int32(items.count))
                }
                update(.record(["shortName": .string(name), "loading": .bool(loading), "pack": resolved]))
            })
            return { subscription.dispose() }
        }

        libraries.implement("groupStickerSet.mentionLinks") { args in
            .string(mentionLinks(args[0].text))
        }

        GroupEmojiPackLoomLibrary.implementShortName(libraries)

        libraries.implementAction("groupStickerSet.save") { args, call in
            let event = args[0].text
            let info = args[1].text.isEmpty ? nil : session.pack(id: args[1].text)?.info
            _ = showModalProgress(signal: context.engine.peers.updateGroupSpecificStickerset(peerId: peerId, info: info), for: context.window).start(next: { _ in
                call.send(event, [])
            }, error: { _ in
                call.send(event, [])
            })
        }

        libraries.implementAction("stickerPreview.openBot") { _, _ in
            AppActions.perform(.entertainmentOpenStickersBot, context, nil)
        }

        return libraries
    }
}
