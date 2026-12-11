import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import InAppSettings
import TelegramTheme
import TelegramContext
import InputDataUI
import InlineStickerLayer
import LoomCore
import LoomUI
import LoomTelegram

enum WidgetStickersLoomLibrary {
    static func mode(_ text: String) -> EmojiStickerSuggestionMode? {
        switch text {
        case "none": return EmojiStickerSuggestionMode.none
        case "installed": return .installed
        case "all": return .all
        default: return nil
        }
    }

    static func file(_ item: FeaturedStickerPackItem) -> TelegramMediaFile? {
        if let thumbnail = item.info._parse().thumbnail {
            return TelegramMediaFile(fileId: .init(namespace: 0, id: item.info.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: item.info.id.id, accessHash: item.info.accessHash), maskData: nil)], alternativeRepresentations: [])
        }
        return item.topItems.first?.file._parse()
    }

    private final class PackCatalog {
        weak var view: LoomView?
        private var nativePacks: [Int: FeaturedStickerPackItem] = [:]
        private var nextKey = 0
        private(set) var featured: [Value] = []

        private var shown: [LoomRecord] {
            (view?.runtime.value(of: "shownPacks")?.asList ?? []).compactMap {
                guard case let .record(record) = $0 else { return nil }
                return record
            }
        }

        func update(_ items: [FeaturedStickerPackItem]) {
            let retained = Set(shown.compactMap { $0["nativeKey"]?.asInt })
            nativePacks = nativePacks.filter { retained.contains($0.key) }
            featured = items.map { item in
                let key = nextKey
                nextKey += 1
                nativePacks[key] = item
                return .record(["id": .int(Int(item.info.id.id)), "title": .string(item.info.title), "nativeKey": .int(key)])
            }
        }

        func shownPack(_ id: String) -> FeaturedStickerPackItem? {
            guard let key = shown.first(where: { $0["id"]?.text == id })?["nativeKey"]?.asInt else { return nil }
            return nativePacks[key]
        }
    }

    static func make(context: any AccountContextProtocol) -> (LoomLibraries, LoomHostedLayerFactory) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let catalog = PackCatalog()
        let engine = context.engine
        let key = ApplicationSpecificPreferencesKeys.stickerSettings

        libraries.implementSource("widgetStickers.state") { _, call, update in
            catalog.view = call.origin as? LoomView
            let settings = engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: key)) |> map {
                $0?.get(StickerSettings.self) ?? StickerSettings.defaultSettings
            }
            let disposable = combineLatest(queue: .mainQueue(), settings, engine.widgetFeaturedStickerPacks()).start(next: { settings, featured in
                catalog.update(featured)
                update(.record([
                    "mode": .int(Int(settings.emojiStickerSuggestionMode.rawValue)),
                    "packs": .list(catalog.featured),
                    "randomOrder": .list(catalog.featured.indices.shuffled().map(Value.int)),
                ]))
            })
            return { disposable.dispose() }
        }

        libraries.implementAction("widgetStickers.setMode") { args, _ in
            guard let mode = self.mode(args.first?.text ?? "") else { return }
            _ = engine.preferences.update(id: key) { entry in
                let settings = entry?.get(StickerSettings.self) ?? StickerSettings.defaultSettings
                return EnginePreferencesEntry(settings.withUpdatedEmojiStickerSuggestionMode(mode))
            }.start()
        }

        libraries.implementAction("widgetStickers.preview") { args, _ in
            guard let id = args.first?.text, let item = catalog.shownPack(id) else { return }
            AppActions.perform(.widgetShowStickerPackPreview, context, (item.info.shortName, {
                guard let replacement = catalog.featured.randomElement() else { return }
                _ = catalog.view?.runtime.handle("packAdded", [.string(id), replacement])
            }))
        }

        libraries.implementAction("widgetStickers.openTrending") { _, _ in
            openTrending(context)
        }

        let layers: LoomHostedLayerFactory = { element in
            let name = element.style.image
            let prefix = "widgetStickers:"
            guard name.hasPrefix(prefix), let item = catalog.shownPack(String(name.dropFirst(prefix.count))), let file = self.file(item) else { return nil }
            return Sticker(account: context.account, file: file)
        }

        return (libraries, layers)
    }

    private static func openTrending<C: AccountContextProtocol>(_ context: C) {
        LoomScreens.open("stickers.featured", context: context, presentation: .push)
    }

    private final class Sticker: LoomHostedLayer {
        let layer = CALayer()
        private let account: Account
        private let file: TelegramMediaFile
        private weak var view: NSView?
        private var sticker: InlineStickerItemLayer?
        private var size: CGSize = .zero

        init(account: Account, file: TelegramMediaFile) {
            self.account = account
            self.file = file
        }

        func hosted(in view: NSView?) {
            self.view = view
            sticker?.superview = view
        }

        func update(_ element: Element, size: CGSize, scale: CGFloat, space: CGColorSpace, theme: LoomTheme) {
            guard size.width > 0, size.height > 0, size != self.size else { return }
            sticker?.removeFromSuperlayer()
            let sticker = InlineStickerItemLayer(account: account, file: file, size: size, playPolicy: .loop)
            sticker.superview = view
            sticker.isPlayable = true
            sticker.frame = CGRect(origin: .zero, size: size)
            layer.addSublayer(sticker)
            self.sticker = sticker
            self.size = size
        }
    }
}

private extension TelegramEngine {
    func widgetFeaturedStickerPacks() -> Signal<[FeaturedStickerPackItem], NoError> {
        account.viewTracker.featuredStickerPacks()
    }
}

final class WidgetStickersLoomImages: LoomImageSource {
    private let fallback: LoomImageSource?

    init(fallback: LoomImageSource?) {
        self.fallback = fallback
    }

    private func image(_ name: String) -> CGImage? {
        switch name {
        case "widgetStickers.none": return theme.icons.empty_chat_stickers_none
        case "widgetStickers.none.active": return theme.icons.empty_chat_stickers_none_active
        case "widgetStickers.mysets": return theme.icons.empty_chat_stickers_mysets
        case "widgetStickers.mysets.active": return theme.icons.empty_chat_stickers_mysets_active
        case "widgetStickers.allsets": return theme.icons.empty_chat_stickers_allsets
        case "widgetStickers.allsets.active": return theme.icons.empty_chat_stickers_allsets_active
        default: return nil
        }
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix("widgetStickers.") || fallback?.handles(name) == true
    }

    func appliesTransforms(_ name: String) -> Bool {
        !name.hasPrefix("widgetStickers.") && fallback?.appliesTransforms(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("widgetStickers.") else { return fallback?.loadImage(name, size: size, scale: scale, options: options, update: update) }
        update(image(name), false)
        return nil
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix("widgetStickers.") else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        update(image(name), false)
        return nil
    }
}

func WidgetStickersController(_ context: any AccountContextProtocol) -> ViewController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let (libraries, layers) = WidgetStickersLoomLibrary.make(context: context)
    let images = WidgetStickersLoomImages(fallback: (context as? LoomUIContextProviding)?.loomImages)
    let controller = LoomScreens.make(.bundled(id: "widget.stickers", bundle: .module), environment: environment, account: context, libraries: libraries, layers: layers, images: images)
    controller?.bar = .init(height: 0)
    return controller
}
