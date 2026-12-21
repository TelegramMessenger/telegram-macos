import LoomCore
import LoomTelegramAPI
import Postbox
import SwiftSignalKit
import TelegramCore

extension LoomAppDataAccountBackend {
    public static func chatThemeId(_ theme: ChatTheme?) -> String {
        switch theme {
        case let .emoticon(value): return "emoji:" + value
        case let .gift(.unique(gift), _): return "gift:" + gift.slug
        case let .gift(.generic(gift), _): return "gift:" + String(gift.id)
        case nil: return "none"
        }
    }

    private static func themeOwner(_ theme: ChatTheme?) -> PeerId? {
        guard case let .gift(.unique(gift), _) = theme else { return nil }
        return gift.themePeerId
    }

    func observeChatThemes(_ requestRead: LoomReadRequest, _ call: LoomCall, _ emit: @escaping (Value) -> Void) -> () -> Void {
        guard let input = hooks.chatThemes(call) else { return {} }
        if requestRead.operation == .chatTheme {
            return input.state.start(next: { selected, wallpaper, fallback in
                emit(["peerId": .peerKey(input.peer), "peer": .string(input.title),
                    "selectedOwner": .string(Self.themeOwner(selected).map { String($0.toInt64()) } ?? ""), "selected": .string(Self.chatThemeId(selected)),
                    "installed": .string(Self.chatThemeId(input.installed)), "bubbled": .bool(input.bubbled),
                    "wallpaper": .int(wallpaper), "defaultWallpaper": .int(fallback)])
            }).dispose
        }
        guard case let .chatThemeCatalog(bubbled) = requestRead.fields else { return {} }
        return input.catalog(bubbled).start(next: { [hooks] catalog in
            var wallpapers: LoomRecord = ["none": .int(catalog.wallpaper)]
            let tiles: [Value] = catalog.tiles.map { tile in
                let id = Self.chatThemeId(tile.theme)
                wallpapers[id] = .int(tile.wallpaper)
                var fields: LoomRecord = ["id": .string(id), "image": .string(tile.image), "sticker": .string(tile.sticker),
                    "avatar": .string(Self.themeOwner(tile.theme).map(hooks.avatarName) ?? "")]
                if let emoji = tile.emoji { fields["emoji"] = .string(emoji) }
                if case let .gift(.unique(gift), _) = tile.theme {
                    fields["ownerId"] = .string(gift.themePeerId.map { String($0.toInt64()) } ?? "")
                    fields["giftTitle"] = .string(gift.title)
                    fields["giftNumber"] = .int(Int(gift.number))
                }
                if !tile.image.isEmpty { fields["palette"] = tile.palette; fields["bubbled"] = .bool(bubbled) }
                return .record(fields)
            }
            emit(["themes": .list(tiles), "wallpapers": .record(wallpapers), "canLoadMore": .bool(catalog.more),
                  "appearanceBubbled": .bool(catalog.appearanceBubbled), "wallpaperKind": .string(catalog.kind)])
        }).dispose
    }

    func performChatTheme(_ requestAction: LoomActionRequest, _ call: LoomCall) {
        guard let input = hooks.chatThemes(call) else { return }
        switch requestAction.fields {
        case .moreChatThemes: input.gifts.loadMore()
        case .removeChatWallpaper:
            _ = engine.themes.setChatWallpaper(peerId: input.peer, wallpaper: nil, forBoth: false).startStandalone()
        case .chatWallpaper(let id): input.wallpaper { call.send(id, []) }
        case .previewChatTheme(let id, let inputBubbled): input.preview(id, inputBubbled)
        case .applyChatTheme(let id, let inputBubbled):
            let item = input.resolve(id)
            guard id == "none" || item != nil else { return }
            _ = (engine.themes.setChatTheme(peerId: input.peer, chatTheme: item) |> deliverOnMainQueue).startStandalone(completed: input.finish)
            if input.bubbled != inputBubbled, let change = LoomActionRequest(.themeBubbles, [.bool(inputBubbled)]) { perform(change, call) }
        default: break
        }
    }
}
