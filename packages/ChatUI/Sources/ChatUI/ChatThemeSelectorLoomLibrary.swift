import Cocoa
import FoundationUtils
import InputDataUI
import LoomCore
import LoomTelegram
import LoomUI
import Postbox
import ShortPeerRow
import Strings
import SwiftSignalKit
import TelegramContext
import DiceCache
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import TGUIKit
import ThemeSettings

enum ChatThemeSelectorLoomLibrary {
    typealias Preview = (ChatTheme?, TelegramPresentationTheme)
    typealias Capabilities = (libraries: LoomLibraries, images: LoomPeerAvatars)

    static func make(context: any AccountContextProtocol, peer: Peer, installed: ChatTheme?, chatTheme: Signal<Preview, NoError>, preview: @escaping (Preview?) -> Void) -> Capabilities {
        let session = Session(context: context)
        let gifts = UniqueGiftChatThemesContext(account: context.account)
        let ownerRequest = MetaDisposable()
        let openingBubbled = theme.bubbled
        let stickers = accountChatThemes(for: context)
        |> map { themes in
            Set(themes.compactMap { theme, _ in
                if case let .emoticon(emoji) = theme { return emoji }
                return nil
            })
        }
        |> distinctUntilChanged
        |> mapToSignal { context.diceCache.animatedEmojies(for: $0) }

        let libraries = LoomLibraries([LoomTelegramLibraries.chatThemeSelector])
        libraries.implementSource("chatThemeSelector.session") { _, _, update in
            let disposable = (chatTheme |> deliverOnMainQueue).start(next: { current in
                if session.openingTheme == nil { session.openingTheme = current }
                session.currentWallpaper = current.1.wallpaper
                update(.record([
                    "peer": .string(peer.compactDisplayTitle),
                    "selected": .string(id(session.openingTheme?.0)),
                    "installed": .string(id(installed)),
                    "bubbled": .bool(openingBubbled),
                    "wallpaper": session.wallpaperToken(current.1.wallpaper),
                    "defaultWallpaper": session.wallpaperToken(theme.wallpaper)
                ]))
            })
            return { disposable.dispose() }
        }
        libraries.implementSource("chatThemeSelector.catalog") { args, call, update in
            let bubbled = args[0].isTruthy
            let files = (call.origin as? NSView).flatMap { LoomStickerFiles.owner(of: $0) }
            let previews = combineLatest(queue: resourcesQueue, accountChatThemes(for: context), gifts.state)
            |> mapToSignal { standard, giftState -> Signal<([ThemeTuple], Bool), NoError> in
                let appearance = appAppearance.presentation
                var thumbnails = giftState.themes.compactMap { item -> Signal<ThemeTuple, NoError>? in
                    guard case let .gift(gift, settings) = item, let unique = gift.unique,
                          let setting = settings.first(where: { $0.baseTheme.palette.isDark == appearance.colors.isDark }),
                          let wallpaper = setting.wallpaper else { return nil }
                    let presentation = appearance
                        .withUpdatedWallpaper(ThemeWallpaper(wallpaper: wallpaper.uiWallpaper(unique), associated: nil))
                        .withUpdatedColors(setting.palette)
                    let rendered = thumbnail(item, presentation: presentation, bubbled: bubbled)
                    if backgroundExists(presentation.wallpaper.wallpaper, palette: presentation.colors) { return rendered }
                    let loading = ThemeTuple(chatTheme: item, theme: presentation, index: 0)
                    return .single(loading) |> then(moveWallpaperToCache(postbox: context.account.postbox, wallpaper: presentation.wallpaper.wallpaper) |> mapToSignal { _ in rendered })
                }
                if case .ready(canLoadMore: false) = giftState.dataState {
                    thumbnails += standard.map { thumbnail($0.0, presentation: $0.1, bubbled: bubbled) }
                }
                let canLoadMore = giftState.dataState == .ready(canLoadMore: true)
                let results = thumbnails.isEmpty ? Signal<[ThemeTuple], NoError>.single([]) : combineLatest(thumbnails)
                return results |> map { ($0, canLoadMore) }
            }
            let owners = gifts.state
            |> map { state in
                Set(state.themes.compactMap { item in owner(of: item) })
            }
            |> distinctUntilChanged
            |> mapToSignal { ids -> Signal<[Peer], NoError> in
                let lookups = ids.map { context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: $0)) }
                guard !lookups.isEmpty else { return .single([]) }
                return combineLatest(lookups) |> map { $0.compactMap { $0?._asPeer() } }
            }
            let disposables = DisposableSet()
            disposables.add((owners |> deliverOnMainQueue).start(next: session.images.update))
            disposables.add((combineLatest(previews, stickers) |> deliverOnMainQueue).start(next: { previews, stickers in
                update(session.catalog(previews.0, canLoadMore: previews.1, stickers: stickers, files: files))
            }))
            return { disposables.dispose() }
        }
        libraries.implementAction("chatThemeSelector.preview") { args, _ in
            let id = args[0].text
            let chosen = session.preview(for: id)
            guard id == "none" || chosen != nil else { return }
            session.previewedTheme = chosen
            preview((chosen?.0, (chosen?.1 ?? theme).withUpdatedChatMode(args[1].isTruthy)))
        }
        libraries.implementAction("chatThemeSelector.checkOwner") { args, call in
            let id = args[0].text
            let event = args[1].text
            let chosen = session.preview(for: id)
            guard id == "none" || chosen != nil else {
                call.send(event, [.string(id), "missing", ""])
                return
            }
            guard let owner = owner(of: chosen?.0), owner != peer.id else {
                call.send(event, [.string(id), "available", ""])
                return
            }
            ownerRequest.set((context.engine.data.get(TelegramEngine.EngineData.Item.Peer.Peer(id: owner)) |> deliverOnMainQueue).start(next: { owner in
                if let owner {
                    call.send(event, [.string(id), "transfer", .string(owner._asPeer().displayTitle)])
                } else {
                    call.send(event, [.string(id), "missing", ""])
                }
            }))
        }
        libraries.implementAction("chatThemeSelector.apply") { args, _ in
            let id = args[0].text
            let chosen = session.preview(for: id)
            guard id == "none" || chosen != nil else { return }
            let bubbled = args[1].isTruthy
            let request = context.engine.themes.setChatTheme(peerId: peer.id, chatTheme: chosen?.0)
            _ = (request |> deliverOnMainQueue).startStandalone(completed: { preview(nil) })
            if theme.bubbled != bubbled {
                let accountManager = context.sharedContext.accountManager
                _ = updateThemeInteractivetly(accountManager: accountManager, f: { $0.withUpdatedBubbled(bubbled) }).startStandalone()
            }
        }
        libraries.implementAction("chatThemeSelector.chooseWallpaper") { args, call in
            guard let wallpaper = session.currentWallpaper else { return }
            ChatNavigationHooks.shared.showChatWallpaperSelector(context, wallpaper.wallpaper, peer, {
                call.send(args[0].text, [])
            }, context.window)
        }
        libraries.implementAction("chatThemeSelector.removeWallpaper") { _, _ in
            _ = context.engine.themes.setChatWallpaper(peerId: peer.id, wallpaper: nil, forBoth: false).startStandalone()
        }
        libraries.implementAction("chatThemeSelector.loadMore") { _, _ in gifts.loadMore() }
        return (libraries, session.images)
    }

    static func id(_ theme: ChatTheme?) -> String {
        switch theme {
        case let .emoticon(emoji): return "emoji:" + emoji
        case let .gift(gift, _):
            if let unique = gift.unique { return "gift:" + unique.slug }
            if let generic = gift.generic { return "gift:" + String(generic.id) }
            return "gift"
        case nil: return "none"
        }
    }

    private static func owner(of item: ChatTheme?) -> PeerId? {
        guard case let .gift(gift, _) = item else { return nil }
        return gift.unique?.themePeerId
    }

    private static func thumbnail(_ item: ChatTheme, presentation: TelegramPresentationTheme, bubbled: Bool) -> Signal<ThemeTuple, NoError> {
        let background = bubbled ? presentation.backgroundMode : .color(color: presentation.chatBackground)
        return generateChatThemeThumb(palette: presentation.colors, bubbled: bubbled, backgroundMode: background)
        |> map { ThemeTuple(chatTheme: item, image: $0, theme: presentation, index: 0) }
    }

    final class Session {
        private let artwork = LoomImagePipeline()
        let images: LoomPeerAvatars
        private let imagePrefix = "chatThemeThumbnail:" + UUID().uuidString + ":"
        private var thumbnails: [String: (name: String, image: CGImage)] = [:]
        private var items: [String: ThemeTuple] = [:]
        private var wallpapers: [ThemeWallpaper] = []
        var openingTheme: Preview?
        var previewedTheme: Preview?
        var currentWallpaper: ThemeWallpaper?

        init(context: any AccountContextProtocol) {
            images = LoomPeerAvatars(account: context.account, fallback: artwork, placeholderFont: { _ in .avatar(11) })
            artwork.register(imagePrefix) { [weak self] name, _, _, _, update in
                guard let separator = name.firstIndex(of: "#") else { return nil }
                let id = String(name[name.index(after: separator)...])
                let art = self?.thumbnails[id]
                update(art?.name == name ? art?.image : nil, true)
                return nil
            }
        }

        func wallpaperToken(_ wallpaper: ThemeWallpaper) -> Value {
            if let index = wallpapers.firstIndex(of: wallpaper) { return .int(index) }
            wallpapers.append(wallpaper)
            return .int(wallpapers.count - 1)
        }

        func preview(for id: String) -> Preview? {
            if let item = items[id] { return (item.chatTheme, item.theme) }
            if let previewedTheme, ChatThemeSelectorLoomLibrary.id(previewedTheme.0) == id { return previewedTheme }
            if let openingTheme, ChatThemeSelectorLoomLibrary.id(openingTheme.0) == id { return openingTheme }
            return nil
        }

        func catalog(_ entries: [ThemeTuple], canLoadMore: Bool, stickers: [String: StickerPackItem], files: LoomStickerFiles?) -> Value {
            let defaultTheme = ThemeTuple(theme: theme, index: -1)
            var themes: [Value] = []
            var wallpaperTokens = ["none": wallpaperToken(defaultTheme.theme.wallpaper)]
            var nextItems = ["none": defaultTheme]
            var nextThumbnails: [String: (name: String, image: CGImage)] = [:]
            for entry in entries {
                let id = ChatThemeSelectorLoomLibrary.id(entry.chatTheme)
                guard nextItems[id] == nil else { continue }
                nextItems[id] = entry

                var fields: [String: Value] = ["id": .string(id)]
                var file: TelegramMediaFile?
                switch entry.chatTheme {
                case let .emoticon(value):
                    let emoji = value.strippedEmoji
                    fields["emoji"] = .string(emoji)
                    file = stickers[emoji]?.file._parse()
                case let .gift(gift, _):
                    if let unique = gift.unique {
                        fields["giftTitle"] = .string(unique.title)
                        fields["giftNumber"] = .int(Int(unique.number))
                        file = unique.file
                    }
                case nil:
                    break
                }

                var imageName = ""
                if let image = entry.image {
                    imageName = thumbnails[id].flatMap { $0.image === image ? $0.name : nil } ?? imagePrefix + UUID().uuidString + "#" + id
                    nextThumbnails[id] = (imageName, image)
                }
                fields["sticker"] = .string(file.flatMap { files?.register($0) } ?? "")
                fields["avatar"] = .string(owner(of: entry.chatTheme).map(LoomPeerAvatars.name) ?? "")
                fields["image"] = .string(imageName)
                wallpaperTokens[id] = wallpaperToken(entry.theme.wallpaper)
                themes.append(.record(fields))
            }
            items = nextItems
            thumbnails = nextThumbnails
            let appearance = theme
            let wallpaperKind: String
            switch appearance.wallpaper.wallpaper {
            case .color: wallpaperKind = "color"
            case .none: wallpaperKind = "none"
            default: wallpaperKind = "other"
            }
            return .record([
                "themes": .list(themes),
                "wallpapers": .record(wallpaperTokens),
                "canLoadMore": .bool(canLoadMore),
                "appearanceBubbled": .bool(appearance.bubbled),
                "wallpaperKind": .string(wallpaperKind),
            ])
        }
    }
}
