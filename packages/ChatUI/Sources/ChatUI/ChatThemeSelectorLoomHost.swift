import FoundationUtils
import InputDataUI
import LoomApp; import LoomCore
import LoomTelegramAPI
import LoomUI
import Strings
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import TelegramMedia
import TelegramTheme
import TelegramUtils
import ThemeSettings

public final class ChatThemeAssets: LoomScreenLibrary, LoomPageBackend {
    public typealias Choice = (ChatTheme?, TelegramPresentationTheme)
    private typealias Thumbnail = (item: ChatTheme, theme: TelegramPresentationTheme, image: LoomPixelImage?)
    private let context: any AccountContextProtocol
    private let peer: EnginePeer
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
    private let images: any LoomPeerAvatarSource
    private weak var files: LoomStickerFiles?

    init(_ context: any AccountContextProtocol, _ peer: EnginePeer, _ installed: ChatTheme?, _ current: Signal<Choice, NoError>, _ preview: @escaping (Choice?) -> Void) {
        self.context = context
        self.peer = peer
        self.installed = installed
        self.current = current
        self.preview = preview
        gifts = UniqueGiftChatThemesContext(account: context.account)
        images = LoomPeerAvatars.make(account: context.account, fallback: artwork, placeholderFont: { _ in .avatar(11) })
    }

    public func bind(_ screen: inout LoomScreenConfiguration) { screen.images = images }
    public func attach(_ screen: LoomScreenController) { files = screen.stickerFiles }

    private static func themeId(_ theme: ChatTheme?) -> String {
        switch theme {
        case let .emoticon(value): return "emoji:" + value
        case let .gift(.unique(gift), _): return "gift:" + gift.slug
        case let .gift(.generic(gift), _): return "gift:" + String(gift.id)
        case nil: return "none"
        }
    }

    private static func themeOwner(_ theme: ChatTheme?) -> EnginePeer.Id? {
        guard case let .gift(.unique(gift), _) = theme else { return nil }
        return gift.themePeerId
    }

    private func token(_ wallpaper: ThemeWallpaper) -> Int {
        if let index = wallpapers.firstIndex(of: wallpaper) { return index }
        wallpapers.append(wallpaper)
        return wallpapers.count - 1
    }

    private func choice(_ id: String) -> Choice? {
        choices[id] ?? [selected, opening].compactMap { $0 }.first { Self.themeId($0.0) == id }
    }

    public func observe(_ request: LoomReadRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend, _ emit: @escaping (LoomAppDataUpdate) -> Void) -> (() -> Void)? {
        if request.operation == .chatTheme {
            return (current |> deliverOnMainQueue).start(next: { [self] choice in
                opening = opening ?? choice
                wallpaper = choice.1.wallpaper
                let selected = opening?.0
                emit(LoomAppDataUpdate([
                    "peerId": .string(String(peer.id.toInt64())), "peer": .string(peer._asPeer().compactDisplayTitle),
                    "selectedOwner": .string(Self.themeOwner(selected).map { String($0.toInt64()) } ?? ""),
                    "selected": .string(Self.themeId(selected)), "installed": .string(Self.themeId(installed)),
                    "bubbled": .bool(bubbles), "wallpaper": .int(token(choice.1.wallpaper)),
                    "defaultWallpaper": .int(token(theme.wallpaper))
                ]))
            }).dispose
        }
        guard case let .chatThemeCatalog(bubbled) = request.fields else { return nil }
        return catalog(bubbled).start(next: { emit(LoomAppDataUpdate($0)) }).dispose
    }

    public func perform(_ request: LoomActionRequest, _ call: LoomCall, _ backend: LoomAppDataAccountBackend) -> Bool {
        switch request.fields {
        case .moreChatThemes:
            gifts.loadMore()
        case .removeChatWallpaper:
            _ = (context.engine.changeChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: false) |> deliverOnMainQueue).startStandalone(error: { [context] _ in LoomAppUI.toast(L.unscoped.unknownError, for: context.window) })
        case .chatWallpaper(let id):
            if let wallpaper {
                LoomScreens.present("wallpaper.picker", context: context, state: ["chat": true], native: ["selected": wallpaper.wallpaper, "source": WallpaperSource.chat(peer), "complete": { (_: TelegramWallpaper?) in call.send(id, []) }], window: context.window)
            }
        case .previewChatTheme(let id, let inputBubbled):
            let item = choice(id)
            guard id == "none" || item != nil else { return true }
            selected = item
            preview((item?.0, (item?.1 ?? theme).withUpdatedChatMode(inputBubbled)))
        case .applyChatTheme(let id, let inputBubbled):
            let item = choice(id)?.0
            guard id == "none" || item != nil else { return true }
            _ = (context.engine.themes.setChatTheme(peerId: peer.id, chatTheme: item) |> deliverOnMainQueue).startStandalone(completed: { [preview] in preview(nil) })
            if bubbles != inputBubbled, let change = LoomActionRequest(.themeBubbles, [.bool(inputBubbled)]) { backend.perform(change, call) }
        default:
            return false
        }
        return true
    }

    private static func thumbnail(_ item: ChatTheme, size: CGSize, presentation: TelegramPresentationTheme, bubbled: Bool) -> Signal<Thumbnail, NoError> {
        let background = bubbled ? presentation.backgroundMode : .color(color: presentation.chatBackground.cgColor)
        return chatThemeThumbnailBackground(size: size, palette: presentation.colors, bubbled: bubbled, backgroundMode: background)
        |> map { (item, presentation, $0) }
    }

    private func catalog(_ bubbled: Bool) -> Signal<Value, NoError> {
        let screen = "chat.themeSelector", context = self.context, size = CGSize(width: LoomSkinHost.token("chatThemePreviewWidth", screen: screen) ?? 70, height: LoomSkinHost.token("chatThemePreviewHeight", screen: screen) ?? 80)
        let standard = accountChatThemes(for: context)
        let stickers = standard |> map { items in
            Set(items.compactMap { item, _ -> String? in if case let .emoticon(emoji) = item { return emoji }; return nil })
        } |> distinctUntilChanged |> mapToSignal { context.diceCache.animatedEmojies(for: $0) }
        let previews = combineLatest(queue: resourcesQueue, standard, gifts.state)
        |> mapToSignal { standard, giftState -> Signal<([Thumbnail], Bool), NoError> in
            let appearance = appAppearance.presentation
            var thumbnails = giftState.themes.compactMap { item -> Signal<Thumbnail, NoError>? in
                guard let presentation = item.giftPresentation(for: appearance) else { return nil }
                let rendered = Self.thumbnail(item, size: size, presentation: presentation, bubbled: bubbled)
                guard let load = context.engine.cacheMissingChatWallpaper(presentation.wallpaper.wallpaper, for: presentation) else { return rendered }
                let loading: Thumbnail = (item, presentation, nil)
                return .single(loading) |> then(load |> mapToSignal { _ in rendered })
            }
            if case .ready(canLoadMore: false) = giftState.dataState {
                thumbnails += standard.map { Self.thumbnail($0.0, size: size, presentation: $0.1, bubbled: bubbled) }
            }
            let canLoadMore = giftState.dataState == .ready(canLoadMore: true)
            let results = thumbnails.isEmpty ? Signal<[Thumbnail], NoError>.single([]) : combineLatest(thumbnails)
            return results |> map { ($0, canLoadMore) }
        }
        return combineLatest(previews, stickers) |> deliverOnMainQueue |> map { [self] page, stickers in
            var next: [String: String] = [:]
            var wallpapers: [String: Value] = ["none": .int(token(theme.wallpaper))]
            choices = ["none": (nil, theme)]
            let tiles: [Value] = page.0.compactMap { item, style, image in
                let id = Self.themeId(item)
                guard self.choices[id] == nil else { return nil }
                self.choices[id] = (item, style)
                wallpapers[id] = .int(self.token(style.wallpaper))
                let emoji: String?, file: TelegramMediaFile?
                switch item {
                case let .emoticon(value): (emoji, file) = (value.strippedEmoji, stickers[value.strippedEmoji]?.file._parse())
                case let .gift(gift, _): (emoji, file) = (nil, gift.unique?.file)
                }
                if let image {
                    next[id] = self.tokens[id].flatMap { self.artwork.image($0) === image ? $0 : nil } ?? self.artwork.add(image)
                }
                let imageName = next[id] ?? ""
                var fields: [String: Value] = [
                    "id": .string(id), "image": .string(imageName),
                    "sticker": .string(file.flatMap { self.files?.register($0) } ?? ""),
                    "avatar": .string(Self.themeOwner(item)?.avatarName ?? "")
                ]
                if let emoji { fields["emoji"] = .string(emoji) }
                if case let .gift(.unique(gift), _) = item {
                    fields["ownerId"] = .string(gift.themePeerId.map { String($0.toInt64()) } ?? "")
                    fields["giftTitle"] = .string(gift.title)
                    fields["giftNumber"] = .int(Int(gift.number))
                }
                if !imageName.isEmpty {
                    fields["palette"] = themeThumbnailPalette(style.colors)
                    fields["bubbled"] = .bool(bubbled)
                }
                return .record(fields)
            }
            for (id, name) in tokens where next[id] != name { artwork.remove(name) }
            tokens = next
            let kind: String
            switch theme.wallpaper.wallpaper {
            case .color: kind = "color"
            case .none: kind = "none"
            default: kind = "other"
            }
            return [
                "themes": .list(tiles), "wallpapers": .record(wallpapers), "canLoadMore": .bool(page.1),
                "appearanceBubbled": .bool(theme.bubbled), "wallpaperKind": .string(kind)
            ]
        }
    }
}
