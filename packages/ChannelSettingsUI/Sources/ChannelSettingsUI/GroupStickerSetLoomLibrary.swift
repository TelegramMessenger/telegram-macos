import Cocoa
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

enum GroupStickerSetLoomLibrary {
    typealias Pack = GroupEmojiPackLoomLibrary.Pack

    private final class Session {
        var installed: [Pack] = []
        var initial: Pack?
        var resolved: Pack?

        func pack(id: String) -> Pack? {
            [resolved, initial].compactMap { $0 }.first { $0.id == id } ?? installed.first { $0.id == id }
        }

        func file(media: String) -> TelegramMediaFile? {
            [resolved, initial].compactMap { $0 }.first { $0.media == media }?.thumbnail
                ?? installed.first { $0.media == media }?.thumbnail
        }
    }

    static func record(_ pack: Pack, itemCount: Int, hasFirstItem: Bool? = nil) -> Value {
        guard case var .record(fields) = pack.record else { return pack.record }
        fields["itemCount"] = .int(itemCount)
        fields["hasFirstItem"] = hasFirstItem.map(Value.bool) ?? .null
        return .record(fields)
    }

    static func mentionParts(_ text: String) -> Value {
        let source = text as NSString
        let range = NSRange(location: 0, length: source.length)
        let matches = (try? NSRegularExpression(pattern: "@([A-Za-z0-9_]+)"))?.matches(in: text, range: range) ?? []
        var parts: [Value] = []
        var start = 0
        for match in matches {
            let textRange = NSRange(location: start, length: match.range.location - start)
            parts.append(.record(["text": .string(source.substring(with: textRange))]))
            parts.append(.record(["mention": .string(source.substring(with: match.range(at: 1)))]))
            start = NSMaxRange(match.range)
        }
        parts.append(.record(["text": .string(source.substring(from: start))]))
        return .list(parts)
    }

    static func initialState(context: any AccountContextProtocol) -> [String: Value] {
        [
            "urlPrefix": .string(context.meUrlPrefix),
            "urlDisplayPrefix": .string(context.meUrlDisplayPrefix),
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
            let item = TelegramEngine.EngineData.Item.ItemCollections.InstalledPackInfos(namespace: Namespaces.ItemCollection.CloudStickerPacks)
            let subscription = (context.engine.data.subscribe(item) |> deliverOnMainQueue).start(next: { entries in
                let installed: [(Pack, Value)] = entries.compactMap { entry in
                    guard let info = entry.info as? StickerPackCollectionInfo else { return nil }
                    let item = entry.firstItem as? StickerPackItem
                    let pack = Pack(info: info, item: item)
                    return (pack, record(pack, itemCount: Int(entry.count), hasFirstItem: item != nil))
                }
                session.installed = installed.map(\.0)
                update(.list(installed.map(\.1)))
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupStickerSet.initial") { _, _, update in
            let subscription = (context.engine.peers.peerSpecificStickerPack(peerId: peerId) |> deliverOnMainQueue).start(next: { data in
                if let (info, items) = data.packInfo {
                    let pack = Pack(info: info._parse(), item: items.first as? StickerPackItem)
                    session.initial = pack
                    update(.record(["ready": .bool(true), "pack": record(pack, itemCount: items.count)]))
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
                    resolved = record(pack, itemCount: items.count)
                }
                update(.record(["shortName": .string(name), "loading": .bool(loading), "pack": resolved]))
            })
            return { subscription.dispose() }
        }

        libraries.implement("groupStickerSet.mentionParts") { args in
            mentionParts(args[0].text)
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
            AppActions.perform(.channelSettingsOpenStickersBot, context, nil)
        }

        return libraries
    }
}
