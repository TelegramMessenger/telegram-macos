import Cocoa
import EntertainmentUI
import Foundation
import InlineStickerLayer
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramContext
import DiceCache
import TelegramCore
import TGUIKit

enum GroupEmojiPackLoomLibrary {
    struct Pack {
        let info: StickerPackCollectionInfo
        let thumbnail: TelegramMediaFile?

        init(info: StickerPackCollectionInfo, item: StickerPackItem?) {
            self.info = info
            if let thumbnail = info.thumbnail {
                self.thumbnail = TelegramMediaFile(fileId: MediaId(namespace: 0, id: info.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: info.id.id, accessHash: info.accessHash), maskData: nil)], alternativeRepresentations: [])
            } else {
                thumbnail = item?.file._parse()
            }
        }

        var id: String { String(info.id.id) }
        var media: String {
            thumbnail.map { "groupEmojiPack:\(id):\($0.resource.id.stringRepresentation)" } ?? ""
        }
        var record: Value {
            .record(["id": .string(id), "title": .string(info.title), "shortName": .string(info.shortName), "count": .int(Int(info.count)), "media": .string(media)])
        }

        static func from(_ entries: [(ItemCollectionId, ItemCollectionInfo, ItemCollectionItem?)]) -> [Pack] {
            var seen = Set<ItemCollectionId>()
            return entries.compactMap { id, info, item in
                guard let info = info as? StickerPackCollectionInfo, let item = item as? StickerPackItem,
                      seen.insert(id).inserted else { return nil }
                return Pack(info: info, item: item)
            }
        }
    }

    private final class Session {
        var installed: [Pack] = []
        var results: [Pack] = []
        var initial: Pack?
        var resolved: Pack?
        var applied: Pack?
        var confirmed: Pack?

        func pack(id: String) -> Pack? {
            [resolved, applied, initial].compactMap { $0 }.first { $0.id == id }
                ?? results.first { $0.id == id }
                ?? installed.first { $0.id == id }
        }

        func file(media: String) -> TelegramMediaFile? {
            [resolved, applied, initial, confirmed].compactMap { $0 }.first { $0.media == media }?.thumbnail
                ?? results.first { $0.media == media }?.thumbnail
                ?? installed.first { $0.media == media }?.thumbnail
        }
    }

    static func initialState(context: any AccountContextProtocol, selected: StickerPackCollectionInfo?) -> [String: Value] {
        [
            "prefix": .string(context.meUrlPrefix + "addstickers/"),
            "pastePrefix": .string(context.meUrlDisplayPrefix + "addstickers/"),
            "applied": selected.map { Pack(info: $0, item: nil).record } ?? .null,
            "input": .string(selected?.shortName ?? ""),
        ]
    }

    static func make(context: any AccountContextProtocol, selected: StickerPackCollectionInfo?, updated: @escaping (StickerPackCollectionInfo?) -> Void) -> LoomLibraries {
        let libraries = LoomLibraries([LoomTelegramLibraries.groupEmojiPack, LoomTelegramLibraries.stickerPreview])
        let session = Session()
        session.applied = selected.map { Pack(info: $0, item: nil) }
        let layers = thumbnailLayers(context: context) { session.file(media: $0) }
        let publish: (Value) -> Void = { value in
            guard case let .record(fields) = value, let id = fields["id"]?.asString else { return }
            if id.isEmpty {
                session.applied = nil
            } else {
                guard let pack = session.confirmed, pack.id == id else { return }
                session.applied = pack
            }
            session.confirmed = nil
            updated(session.applied?.info)
        }
        var bound = false

        libraries.implementSource("groupEmojiPack.installed") { _, call, update in
            if let view = call.origin as? NSView, let screen = LoomScreenController.owner(of: view) {
                screen.layers = layers
                if !bound {
                    bound = true
                    for (key, value) in initialState(context: context, selected: selected) {
                        screen.set(key, value)
                    }
                    screen.observe("published", publish)
                }
            }
            let subscription = (context.diceCache.emojies |> deliverOnMainQueue).start(next: { view in
                session.installed = Pack.from(view.collectionInfos)
                update(.list(session.installed.map(\.record)))
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupEmojiPack.initial") { _, _, update in
            guard let selected else { return {} }
            let reference = StickerPackReference.id(id: selected.id.id, accessHash: selected.accessHash)
            let subscription = (context.engine.stickers.loadedStickerPack(reference: reference, forceActualized: false) |> deliverOnMainQueue).start(next: { result in
                if case let .result(info, items, _) = result {
                    let pack = Pack(info: info._parse(), item: items.first)
                    session.initial = pack
                    update(pack.record)
                }
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupEmojiPack.search") { args, _, update in
            let query = args[0].text
            guard !query.isEmpty else {
                session.results = []
                update(.null)
                return {}
            }
            session.results = []
            update(.record(["query": .string(query), "loading": .bool(true), "items": .list([])]))
            let subscription = (context.engine.stickers.searchEmojiSetsRemotely(query: query) |> deliverOnMainQueue).start(next: { result in
                session.results = Pack.from(result.infos.map { ($0.0, $0.1, $0.2) })
                update(.record(["query": .string(query), "loading": .bool(false), "items": .list(session.results.map(\.record))]))
            })
            return { subscription.dispose() }
        }

        libraries.implementSource("groupEmojiPack.resolve") { args, _, update in
            let name = args[0].text
            guard !name.isEmpty else {
                session.resolved = nil
                update(.null)
                return {}
            }
            session.resolved = nil
            let subscription = (context.engine.stickers.loadedStickerPack(reference: .name(name), forceActualized: false) |> deliverOnMainQueue).start(next: { result in
                let loading: Bool
                switch result {
                case .fetching:
                    loading = true
                case .none:
                    loading = false
                    session.resolved = nil
                case let .result(info, items, _):
                    loading = false
                    session.resolved = items.first.map { Pack(info: info._parse(), item: $0) }
                }
                update(.record(["shortName": .string(name), "loading": .bool(loading), "pack": session.resolved?.record ?? .null]))
            })
            return { subscription.dispose() }
        }

        implementShortName(libraries)

        libraries.implementAction("groupEmojiPack.preview") { args, call in
            guard let pack = session.pack(id: args[0].text) else { return }
            let remove = args[1].isTruthy
            let references: [StickerPackPreviewSource] = [.emoji(.id(id: pack.info.id.id, accessHash: pack.info.accessHash))]
            if let preview = StickerPackPreviewModalController(context, peerId: nil, references: references, onAdd: {
                session.confirmed = pack
                call.send("previewApplied", [pack.record, .bool(remove)])
            }, source: remove ? .removeGroupEmojiPack : .installGroupEmojiPack) {
                showModal(with: preview, for: context.window)
            }
        }

        libraries.implementAction("stickerPreview.openBot") { _, _ in
            AppActions.perform(.entertainmentOpenStickersBot, context, nil)
        }

        return libraries
    }

    static func implementShortName(_ libraries: LoomLibraries) {
        libraries.implement("groupEmojiPack.shortName") { args in
            let text = args[0].text
            let prefix = args[1].text
            let range = prefix.isEmpty ? nil : text.range(of: prefix)
            let name = range.map { String(text[$0.upperBound...]) } ?? text
            let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_/"))
            return .string(name.trimmingCharacters(in: allowed.inverted))
        }
    }

    static func thumbnailLayers(context: any AccountContextProtocol, file: @escaping (String) -> TelegramMediaFile?) -> LoomHostedLayerFactory {
        { element in
            guard element.style.image.hasPrefix("groupEmojiPack:"), let thumbnail = file(element.style.image) else { return nil }
            return Thumbnail(account: context.account, file: thumbnail, lite: context.isLite(.emoji))
        }
    }

    private final class Thumbnail: LoomHostedLayer {
        let layer = CALayer()
        private let account: Account
        private let file: TelegramMediaFile
        private let lite: Bool
        private weak var view: NSView?
        private var sticker: InlineStickerItemLayer?
        private var color: NSColor?
        private var size: CGSize = .zero

        init(account: Account, file: TelegramMediaFile, lite: Bool) {
            self.account = account
            self.file = file
            self.lite = lite
        }

        func hosted(in view: NSView?) {
            self.view = view
            sticker?.superview = view
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            let color = theme.colors["text"].flatMap { NSColor(cgColor: $0) } ?? .labelColor
            guard size.width > 0, size.height > 0, size != self.size || color != self.color else { return }
            sticker?.removeFromSuperlayer()
            let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: lite ? .framesCount(1) : .loop, textColor: color, fetchMode: .whileVisible)
            sticker.superview = view
            sticker.isVisibleForFetching = true
            sticker.isPlayable = true
            sticker.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(sticker)
            self.sticker = sticker
            self.size = size
            self.color = color
        }
    }
}
