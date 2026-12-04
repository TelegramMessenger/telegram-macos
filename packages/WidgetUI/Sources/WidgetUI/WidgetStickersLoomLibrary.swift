import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import InAppSettings
import TelegramTheme
import TelegramContext
import InputDataUI
import InlineStickerLayer
import LoomCore
import LoomUI
import LoomTelegram

enum WidgetStickersLoomLibrary {
    static let packCount = 3
    static let width: CGFloat = 290

    static func mode(_ mode: EmojiStickerSuggestionMode) -> String {
        switch mode {
        case .none: return "none"
        case .installed: return "installed"
        case .all: return "all"
        }
    }

    static func mode(_ text: String) -> EmojiStickerSuggestionMode? {
        switch text {
        case "none": return EmojiStickerSuggestionMode.none
        case "installed": return .installed
        case "all": return .all
        default: return nil
        }
    }

    static func id(_ item: FeaturedStickerPackItem) -> String {
        "\(item.info.id.id)"
    }

    static func file(_ item: FeaturedStickerPackItem) -> TelegramMediaFile? {
        if let thumbnail = item.info._parse().thumbnail {
            return TelegramMediaFile(fileId: MediaId(namespace: 0, id: item.info.id.id), partialReference: nil, resource: thumbnail.resource, previewRepresentations: [thumbnail], videoThumbnails: [], immediateThumbnailData: nil, mimeType: thumbnail.typeHint == .video ? "video/webm" : "application/x-tgsticker", size: nil, attributes: [.FileName(fileName: "sticker.tgs"), .Sticker(displayText: "", packReference: .id(id: item.info.id.id, accessHash: item.info.accessHash), maskData: nil)], alternativeRepresentations: [])
        }
        return item.topItems.first?.file._parse()
    }

    static func record(mode: EmojiStickerSuggestionMode, packs: [FeaturedStickerPackItem]) -> Value {
        .record([
            "mode": .string(self.mode(mode)),
            "packs": .list(packs.map { .record(["id": .string(id($0)), "title": .string($0.info.title), "media": .string("widgetStickers:" + id($0))]) }),
            "cellWidth": .double(packs.isEmpty ? Double(width) : Double(width / CGFloat(packs.count))),
        ])
    }

    static func replace(_ shown: [FeaturedStickerPackItem], at index: Int, from all: [FeaturedStickerPackItem]) -> [FeaturedStickerPackItem] {
        guard shown.indices.contains(index), let random = all.randomElement() else { return shown }
        var shown = shown
        shown[index] = random
        return shown
    }

    private final class Holder {
        var featured: [FeaturedStickerPackItem] = []
        var shown: [FeaturedStickerPackItem] = []
        var mode: EmojiStickerSuggestionMode = StickerSettings.defaultSettings.emojiStickerSuggestionMode
        var update: ((Value) -> Void)?
        let state = MetaDisposable()

        deinit {
            state.dispose()
        }
    }

    static func make(context: any AccountContextProtocol) -> (LoomLibraries, LoomHostedLayerFactory) {
        let libraries = LoomLibraries(LoomTelegramLibraries.declarations)
        let holder = Holder()
        let postbox = context.account.postbox

        func send() {
            holder.update?(record(mode: holder.mode, packs: holder.shown))
        }

        libraries.implementSource("widgetStickers.state") { _, _, update in
            holder.update = update
            let key = ApplicationSpecificPreferencesKeys.stickerSettings
            let preferencesKey: PostboxViewKey = .preferences(keys: Set([key]))
            let settings: Signal<StickerSettings, NoError> = postbox.combinedView(keys: [preferencesKey]) |> map { view in
                (view.views[preferencesKey] as? PreferencesView)?.values[key]?.get(StickerSettings.self) ?? StickerSettings.defaultSettings
            }
            holder.state.set(combineLatest(queue: .mainQueue(), settings, context.account.viewTracker.featuredStickerPacks()).start(next: { settings, featured in
                holder.mode = settings.emojiStickerSuggestionMode
                holder.featured = featured
                if holder.shown.isEmpty {
                    holder.shown = featured.randomElements(packCount)
                }
                send()
            }))
            return {
                holder.update = nil
                holder.state.set(nil)
            }
        }

        libraries.implementAction("widgetStickers.setMode") { args, _ in
            guard let mode = self.mode(args.first?.text ?? "") else { return }
            _ = updateStickerSettingsInteractively(postbox: postbox, {
                $0.withUpdatedEmojiStickerSuggestionMode(mode)
            }).start()
        }

        libraries.implementAction("widgetStickers.preview") { args, _ in
            guard let id = args.first?.text, let item = holder.shown.first(where: { self.id($0) == id }) else { return }
            AppActions.perform(.widgetShowStickerPackPreview, context, (item.info.shortName, {
                guard let index = holder.shown.firstIndex(where: { self.id($0) == id }) else { return }
                holder.shown = replace(holder.shown, at: index, from: holder.featured)
                send()
            }))
        }

        libraries.implementAction("widgetStickers.openTrending") { _, _ in
            openTrending(context)
        }

        let layers: LoomHostedLayerFactory = { element in
            let name = element.style.image
            guard name.hasPrefix("widgetStickers:"), let item = holder.shown.first(where: { "widgetStickers:" + self.id($0) == name }), let file = self.file(item) else { return nil }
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
