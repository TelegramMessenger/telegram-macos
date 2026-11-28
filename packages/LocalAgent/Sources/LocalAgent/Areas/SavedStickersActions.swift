import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentSavedSticker: Equatable {
    public let id: String
    public let emoji: String?
    public let animated: Bool

    public init(id: String, emoji: String?, animated: Bool) {
        self.id = id
        self.emoji = emoji
        self.animated = animated
    }
}

public enum LocalAgentSavedStickerList: String, CaseIterable {
    case favorites
    case gifs
    case recent
}

public protocol LocalAgentSavedStickersEnvironment: AnyObject {
    func savedStickers(_ list: LocalAgentSavedStickerList) -> [LocalAgentSavedSticker]?
    func sendSavedSticker(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList, to chat: LocalAgentChat) -> String?
    func removeFromSavedStickers(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList) -> String?
    func clearRecentStickers() -> Bool
}

public extension LocalAgentSavedStickersEnvironment {
    func savedStickers(_ list: LocalAgentSavedStickerList) -> [LocalAgentSavedSticker]? {
        return nil
    }

    func sendSavedSticker(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList, to chat: LocalAgentChat) -> String? {
        return "saved stickers are not supported here"
    }

    func removeFromSavedStickers(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList) -> String? {
        return "saved stickers are not supported here"
    }

    func clearRecentStickers() -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performSavedStickers(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "saved_stickers" else {
            return nil
        }
        let name = LocalAgentActionDispatcher.string(params["list"]) ?? LocalAgentSavedStickerList.favorites.rawValue
        guard let list = LocalAgentSavedStickerList(rawValue: name) else {
            return .failure(.invalid("list is favorites, gifs or recent"))
        }
        if params["clear"] as? Bool == true {
            guard list == .recent else {
                return .failure(.invalid("only the recent list can be cleared; remove favorites or GIFs one by one"))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.savedStickersActionsClearRecentStickersTitle, text: L10n.savedStickersActionsClearRecentConfirmation, actionTitle: L10n.savedStickersActionsClear)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.clearRecentStickers() ? .success(["cleared": "recent"]) : .failure(.failed(L10n.savedStickersActionsClearRecentFailed))
            }
        }
        guard let items = environment.savedStickers(list) else {
            return .failure(.failed(L10n.savedStickersActionsListLoadFailed(list.rawValue)))
        }
        let listed = items.enumerated().map { index, item -> [String: Any] in
            var json: [String: Any] = ["index": index + 1, "animated": item.animated]
            if let emoji = item.emoji, !emoji.isEmpty {
                json["emoji"] = emoji
            }
            return json
        }
        let wantsSend = params["chat"] != nil
        let wantsRemove = params["remove"] as? Bool == true
        guard wantsSend || wantsRemove else {
            return .success(["list": list.rawValue, "count": items.count, "items": Array(listed.prefix(LocalAgentActionDispatcher.int(params["limit"], default: 50, range: 1...200))), "note": "Pass index with chat to send one, or index with remove: true to remove it."])
        }
        guard let index = (params["index"] as? NSNumber)?.intValue ?? LocalAgentActionDispatcher.string(params["index"]).flatMap({ Int($0) }) else {
            return .failure(.invalid("index is required: the number from the list"))
        }
        guard index >= 1, index <= items.count else {
            return .failure(.invalid(L10n.savedStickersActionsInvalidIndexOther(list.rawValue, items.count, index)))
        }
        let item = items[index - 1]
        let label = item.emoji.map { "the \($0) " } ?? "the "
        let what = list == .gifs ? label + L10n.savedStickersActionsGif : label + L10n.savedStickersActionsSticker
        if wantsRemove {
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.savedStickersActionsRemoveFromTitle(list.rawValue), text: L10n.savedStickersActionsRemoveConfirmation(what, String(index), list.rawValue), actionTitle: L10n.savedStickersActionsRemove)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.removeFromSavedStickers(item, from: list).map { .failure(.failed($0)) } ?? .success(["removed": listed[index - 1], "list": list.rawValue])
            }
        }
        return chat(params, permissions: permissions).flatMap { chat in
            self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.savedStickersActionsSendTitle, text: L10n.savedStickersActionsSendConfirmation(what, list.rawValue, chat.title), actionTitle: L10n.savedStickersActionsSend)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.sendSavedSticker(item, from: list, to: chat).map { .failure(.failed($0)) } ?? .success(["sent": listed[index - 1], "chat": chat.json])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    private static func collection(_ list: LocalAgentSavedStickerList) -> Int32 {
        switch list {
        case .favorites:
            return Namespaces.OrderedItemList.CloudSavedStickers
        case .gifs:
            return Namespaces.OrderedItemList.CloudRecentGifs
        case .recent:
            return Namespaces.OrderedItemList.CloudRecentStickers
        }
    }

    private func savedFiles(_ list: LocalAgentSavedStickerList) -> [TelegramMediaFile]? {
        let collection = TelegramAgentEnvironment.collection(list)
        return wait(context.account.postbox.transaction { transaction -> [TelegramMediaFile] in
            transaction.getOrderedListItems(collectionId: collection).compactMap { entry in
                if let item = entry.contents.get(SavedStickerItem.self) {
                    return item.file._parse()
                }
                return entry.contents.get(RecentMediaItem.self)?.media._parse()
            }
        }, timeout: 20)
    }

    private static func savedSticker(_ file: TelegramMediaFile) -> LocalAgentSavedSticker {
        var emoji: String?
        for attribute in file.attributes {
            if case let .Sticker(displayText, _, _) = attribute {
                emoji = displayText
            }
        }
        return LocalAgentSavedSticker(id: "\(file.fileId.namespace):\(file.fileId.id)", emoji: emoji, animated: file.isAnimatedSticker || file.isVideoSticker || file.isVideo)
    }

    private func savedFile(_ sticker: LocalAgentSavedSticker, in list: LocalAgentSavedStickerList) -> TelegramMediaFile? {
        return savedFiles(list)?.first { TelegramAgentEnvironment.savedSticker($0).id == sticker.id }
    }

    func savedStickers(_ list: LocalAgentSavedStickerList) -> [LocalAgentSavedSticker]? {
        return savedFiles(list)?.map(TelegramAgentEnvironment.savedSticker)
    }

    func sendSavedSticker(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList, to chat: LocalAgentChat) -> String? {
        guard let file = savedFile(sticker, in: list) else {
            return strings().savedStickersActionsItemUnavailable
        }
        return enqueue(file, to: chat, topic: nil) ? nil : strings().savedStickersActionsSendFailed
    }

    func removeFromSavedStickers(_ sticker: LocalAgentSavedSticker, from list: LocalAgentSavedStickerList) -> String? {
        guard let file = savedFile(sticker, in: list) else {
            return strings().savedStickersActionsItemUnavailable
        }
        switch list {
        case .favorites:
            return wait(TelegramCore.removeSavedSticker(postbox: context.account.postbox, mediaId: file.fileId) |> take(1), timeout: 20) != nil ? nil : strings().savedStickersActionsRemoveStickerFailed
        case .gifs:
            return wait(TelegramCore.removeSavedGif(postbox: context.account.postbox, mediaId: file.fileId), timeout: 20) != nil ? nil : strings().savedStickersActionsRemoveGifFailed
        case .recent:
            context.engine.stickers.removeRecentlyUsedSticker(fileReference: .standalone(media: file))
            return nil
        }
    }

    func clearRecentStickers() -> Bool {
        return finish(context.engine.stickers.clearRecentlyUsedStickers(), timeout: 20) != nil
    }
}
