import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentFolderLinkAndStickersEnvironment: AnyObject {
    func previewFolderLink(_ slug: String) -> (title: String, chats: [LocalAgentChat], joined: Set<String>)?
    func joinFolderLink(_ slug: String, chats: [LocalAgentChat]) -> String?
    func setGroupStickerSet(_ chat: LocalAgentChat, name: String?) -> String?
}

public extension LocalAgentFolderLinkAndStickersEnvironment {
    func previewFolderLink(_ slug: String) -> (title: String, chats: [LocalAgentChat], joined: Set<String>)? {
        return nil
    }

    func joinFolderLink(_ slug: String, chats: [LocalAgentChat]) -> String? {
        return "shared folders are not supported here"
    }

    func setGroupStickerSet(_ chat: LocalAgentChat, name: String?) -> String? {
        return "group sticker sets are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    static func folderLinkSlug(_ value: Any?) -> String? {
        guard let text = LocalAgentActionDispatcher.string(value)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        let slug: String
        if let range = text.range(of: "addlist/") {
            slug = String(text[range.upperBound...]).components(separatedBy: CharacterSet(charactersIn: "?/#")).first ?? ""
        } else if let range = text.range(of: "slug=") {
            slug = String(text[range.upperBound...]).components(separatedBy: "&").first ?? ""
        } else {
            slug = text
        }
        return slug.range(of: "^[A-Za-z0-9_-]{4,64}$", options: .regularExpression) != nil ? slug : nil
    }

    func performFolderLinkAndStickers(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "add_shared_folder":
            guard let slug = LocalAgentActionDispatcher.folderLinkSlug(params["link"]) else {
                return .failure(.invalid("link is a t.me/addlist/… link"))
            }
            guard let preview = environment.previewFolderLink(slug) else {
                return .failure(.failed(L10n.folderLinkAndStickersActionsFolderLinkUnavailable))
            }
            let visible = self.visible(preview.chats, permissions: permissions)
            let missing = visible.filter { !preview.joined.contains($0.id) }
            var result: [String: Any] = ["folder": preview.title, "chats": visible.map { chat -> [String: Any] in
                var object = chat.json
                object["joined"] = preview.joined.contains(chat.id)
                return object
            }]
            guard params["join"] as? Bool == true else {
                result["note"] = L10n.folderLinkAndStickersActionsJoinMissingChatsOther(Int(missing.count))
                return .success(result)
            }
            guard !missing.isEmpty else {
                result["joined"] = 0
                result["note"] = L10n.folderLinkAndStickersActionsAlreadyJoined
                return .success(result)
            }
            let names = missing.prefix(8).map { "“\($0.title)”" }.joined(separator: ", ") + (missing.count > 8 ? " and \(missing.count - 8) more" : "")
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderLinkAndStickersActionsAddFolderTitle(preview.title), text: L10n.folderLinkAndStickersActionsAddFolderConfirmation(names), actionTitle: L10n.folderLinkAndStickersActionsAddFolder)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let problem = self.environment.joinFolderLink(slug, chats: missing) {
                    return .failure(.failed(problem))
                }
                result["joined"] = missing.count
                return .success(result)
            }
        case "group_sticker_set":
            return chat(params, permissions: permissions).flatMap { chat in
                guard chat.kind == .group else {
                    return .failure(.invalid("a group sticker set is for groups"))
                }
                let raw = LocalAgentActionDispatcher.string(params["set"])?.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "https://t.me/addstickers/", with: "")
                let name = (raw?.isEmpty ?? true) ? nil : raw
                let what = name.map { L10n.folderLinkAndStickersActionsSetGroupStickers($0, chat.title) } ?? L10n.folderLinkAndStickersActionsRemoveGroupStickers(chat.title)
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderLinkAndStickersActionsChangeGroupStickersTitle, text: L10n.folderLinkAndStickersActionsChangeConfirmation(what), actionTitle: L10n.folderLinkAndStickersActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let problem = self.environment.setGroupStickerSet(chat, name: name) {
                        return .failure(.failed(problem))
                    }
                    return .success(["chat": chat.json, "set": name ?? "none"])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    func previewFolderLink(_ slug: String) -> (title: String, chats: [LocalAgentChat], joined: Set<String>)? {
        let check = context.engine.peers.checkChatFolderLink(slug: slug) |> map(Optional.init) |> `catch` { _ -> Signal<ChatFolderLinkContents?, NoError> in
            return .single(nil)
        }
        guard let found = wait(check |> take(1), timeout: 20), let contents = found else {
            return nil
        }
        let chats = contents.peers.map { chat(from: $0._asPeer(), unread: nil) }
        let joined = Set(contents.alreadyMemberPeerIds.map { String($0.toInt64()) })
        return (contents.title?.text ?? "Shared folder", chats, joined)
    }

    func joinFolderLink(_ slug: String, chats: [LocalAgentChat]) -> String? {
        let peerIds = chats.compactMap { peerId($0) }
        let join = context.engine.peers.joinChatFolderLink(slug: slug, peerIds: peerIds) |> map { _ in true } |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
        switch wait(join |> take(1), timeout: 30) {
        case true?:
            return nil
        case false?:
            return L10n.folderLinkAndStickersActionsAddFolderFailed
        case nil:
            return L10n.folderLinkAndStickersActionsAddFolderTimedOut
        }
    }

    func setGroupStickerSet(_ chat: LocalAgentChat, name: String?) -> String? {
        guard let peerId = peerId(chat) else {
            return "That chat isn't available."
        }
        var info: StickerPackCollectionInfo?
        if let name {
            let loaded = context.engine.stickers.loadedStickerPack(reference: .name(name), forceActualized: false) |> filter { pack in
                if case .fetching = pack {
                    return false
                }
                return true
            }
            guard let pack = wait(loaded |> take(1), timeout: 20), case let .result(accessor, _, _) = pack else {
                return L10n.folderLinkAndStickersActionsStickerSetNotFound(name)
            }
            info = accessor._parse()
        }
        let update = context.engine.peers.updateGroupSpecificStickerset(peerId: peerId, info: info) |> map { _ in true } |> `catch` { _ -> Signal<Bool, NoError> in
            return .single(false)
        }
        switch wait(update |> then(.single(true)) |> take(1), timeout: 20) {
        case true?:
            return nil
        case false?:
            return L10n.folderLinkAndStickersActionsChangeStickerSetFailed
        case nil:
            return L10n.folderLinkAndStickersActionsChangeStickerSetTimedOut
        }
    }
}
