import CoreGraphics
import FoundationUtils
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

func ChatThemeSelectorLoomController(context: any AccountContextProtocol, peer: Peer, installed: ChatTheme?, chatTheme: Signal<ChatThemeAssets.Choice, NoError>, preview: @escaping (ChatThemeAssets.Choice?) -> Void, onResult: @escaping (Value) -> Void) -> LoomScreenController? {
    guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
    let assets = ChatThemeAssets(context, peer, installed, chatTheme, preview)
    let screen = LoomScreens.make(.bundled(id: "chat.themeSelector", bundle: .module), environment: environment, account: context, images: assets.images, onResult: onResult) as? LoomScreenController
    if let screen {
        assets.files = screen.stickerFiles
        _ = screen.hostObject("themes.chat") { assets }
    }
    return screen
}

public final class ChatThemeAssets {
    public typealias Choice = (ChatTheme?, TelegramPresentationTheme)
    public typealias Tile = (theme: ChatTheme, wallpaper: Int, image: String, palette: Value, emoji: String?, sticker: String)
    public typealias Catalog = (tiles: [Tile], wallpaper: Int, appearanceBubbled: Bool, kind: String, more: Bool)
    private typealias Thumbnail = (item: ChatTheme, theme: TelegramPresentationTheme, image: CGImage?)
    private let context: any AccountContextProtocol
    private let peer: Peer
    private let installed: ChatTheme?
    private let current: Signal<Choice, NoError>
    private let preview: (Choice?) -> Void
    private let gifts: UniqueGiftChatThemesContext
    private let artwork = LoomPickedImages(limit: .max)
    private let bubbles = theme.bubbled
    private var tokens: [String: String] = [:]
    private var wallpapers: [ThemeWallpaper] = []
    private var choices: [String: Choice] = [:]
    private var opening: Choice?
    private var selected: Choice?
    private var wallpaper: ThemeWallpaper?
    let images: any LoomPeerAvatarSource
    weak var files: LoomStickerFiles?

    init(_ context: any AccountContextProtocol, _ peer: Peer, _ installed: ChatTheme?, _ current: Signal<Choice, NoError>, _ preview: @escaping (Choice?) -> Void) {
        self.context = context
        self.peer = peer
        self.installed = installed
        self.current = current
        self.preview = preview
        gifts = UniqueGiftChatThemesContext(account: context.account)
        images = LoomPeerAvatars.make(account: context.account, fallback: artwork, placeholderFont: { _ in .avatar(11) })
    }

    private func token(_ wallpaper: ThemeWallpaper) -> Int {
        if let index = wallpapers.firstIndex(of: wallpaper) { return index }
        wallpapers.append(wallpaper)
        return wallpapers.count - 1
    }

    public func binding(_ key: @escaping (ChatTheme?) -> String) -> (
        peer: PeerId, title: String, installed: ChatTheme?, bubbled: Bool, state: Signal<(ChatTheme?, Int, Int), NoError>,
        gifts: UniqueGiftChatThemesContext, catalog: (Bool) -> Signal<Catalog, NoError>, resolve: (String) -> ChatTheme?,
        preview: (String, Bool) -> Void, finish: () -> Void, wallpaper: (@escaping () -> Void) -> Void
    ) {
        let state = current |> deliverOnMainQueue |> map { [self] choice in
            opening = opening ?? choice
            wallpaper = choice.1.wallpaper
            return (opening?.0, token(choice.1.wallpaper), token(theme.wallpaper))
        }
        func choice(_ id: String) -> Choice? {
            choices[id] ?? [selected, opening].compactMap { $0 }.first { key($0.0) == id }
        }
        return (peer.id, peer.compactDisplayTitle, installed, bubbles, state, gifts,
            { [self] in catalog($0, key) }, { choice($0)?.0 }, { [self] id, bubbled in
                let item = choice(id)
                guard id == "none" || item != nil else { return }
                selected = item
                preview((item?.0, (item?.1 ?? theme).withUpdatedChatMode(bubbled)))
            }, { [preview] in preview(nil) }, { [self] done in
                if let wallpaper { ChatNavigationHooks.shared.showChatWallpaperSelector(context, wallpaper.wallpaper, peer, done, context.window) }
            })
    }

    private static func thumbnail(_ item: ChatTheme, presentation: TelegramPresentationTheme, bubbled: Bool) -> Signal<Thumbnail, NoError> {
        let background = bubbled ? presentation.backgroundMode : .color(color: presentation.chatBackground)
        return chatThemeThumbnailBackground(palette: presentation.colors, bubbled: bubbled, backgroundMode: background)
        |> map { (item, presentation, $0) }
    }

    private func catalog(_ bubbled: Bool, _ key: @escaping (ChatTheme?) -> String) -> Signal<Catalog, NoError> {
        let context = self.context
        let standard = accountChatThemes(for: context)
        let stickers = standard |> map { items in
            Set(items.compactMap { item, _ -> String? in if case let .emoticon(emoji) = item { return emoji }; return nil })
        } |> distinctUntilChanged |> mapToSignal { context.diceCache.animatedEmojies(for: $0) }
        let previews = combineLatest(queue: resourcesQueue, standard, gifts.state)
        |> mapToSignal { standard, giftState -> Signal<([Thumbnail], Bool), NoError> in
            let appearance = appAppearance.presentation
            var thumbnails = giftState.themes.compactMap { item -> Signal<Thumbnail, NoError>? in
                guard let presentation = item.giftPresentation(for: appearance) else { return nil }
                let rendered = Self.thumbnail(item, presentation: presentation, bubbled: bubbled)
                guard let load = context.engine.cacheMissingChatWallpaper(presentation.wallpaper.wallpaper, for: presentation) else { return rendered }
                let loading: Thumbnail = (item, presentation, nil)
                return .single(loading) |> then(load |> mapToSignal { _ in rendered })
            }
            if case .ready(canLoadMore: false) = giftState.dataState {
                thumbnails += standard.map { Self.thumbnail($0.0, presentation: $0.1, bubbled: bubbled) }
            }
            let canLoadMore = giftState.dataState == .ready(canLoadMore: true)
            let results = thumbnails.isEmpty ? Signal<[Thumbnail], NoError>.single([]) : combineLatest(thumbnails)
            return results |> map { ($0, canLoadMore) }
        }
        return combineLatest(previews, stickers) |> deliverOnMainQueue |> map { [self] page, stickers in
            var next: [String: String] = [:]
            choices = ["none": (nil, theme)]
            let tiles = page.0.compactMap { item, style, image -> Tile? in
                let id = key(item)
                guard self.choices[id] == nil else { return nil }
                self.choices[id] = (item, style)
                let emoji: String?, file: TelegramMediaFile?
                switch item {
                case let .emoticon(value): (emoji, file) = (value.strippedEmoji, stickers[value.strippedEmoji]?.file._parse())
                case let .gift(gift, _): (emoji, file) = (nil, gift.unique?.file)
                }
                if let image {
                    next[id] = self.tokens[id].flatMap { self.artwork.image($0) === image ? $0 : nil } ?? self.artwork.add(image)
                }
                return (item, self.token(style.wallpaper), next[id] ?? "", image == nil ? .null : themeThumbnailPalette(style.colors),
                        emoji, file.flatMap { self.files?.register($0) } ?? "")
            }
            for (id, name) in tokens where next[id] != name { artwork.remove(name) }
            tokens = next
            let kind: String
            switch theme.wallpaper.wallpaper {
            case .color: kind = "color"
            case .none: kind = "none"
            default: kind = "other"
            }
            return (tiles, token(theme.wallpaper), theme.bubbled, kind, page.1)
        }
    }
}
