import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentFolderLink: Equatable {
    public let title: String
    public let link: String
    public let chats: [String]
    public let isRevoked: Bool

    public init(title: String, link: String, chats: [String], isRevoked: Bool) {
        self.title = title
        self.link = link
        self.chats = chats
        self.isRevoked = isRevoked
    }

    public var json: [String: Any] {
        var object: [String: Any] = ["title": title, "link": link, "chats": chats.count]
        if isRevoked {
            object["revoked"] = true
        }
        return object
    }
}

public protocol LocalAgentFolderLinksEnvironment: AnyObject {
    func folderLinks(_ folder: LocalAgentFolder) -> [LocalAgentFolderLink]?
    func shareFolder(_ folder: LocalAgentFolder, title: String, chats: [LocalAgentChat]) -> Result<LocalAgentFolderLink, LocalAgentActionError>
    func revokeFolderLink(_ folder: LocalAgentFolder, link: String) -> String?
}

public extension LocalAgentFolderLinksEnvironment {
    func folderLinks(_ folder: LocalAgentFolder) -> [LocalAgentFolderLink]? {
        return nil
    }

    func shareFolder(_ folder: LocalAgentFolder, title: String, chats: [LocalAgentChat]) -> Result<LocalAgentFolderLink, LocalAgentActionError> {
        return .failure(.failed("folder links are not supported here"))
    }

    func revokeFolderLink(_ folder: LocalAgentFolder, link: String) -> String? {
        return "folder links are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performFolderLinks(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "folder_links":
            return folder(params).flatMap { folder in
                guard let links = self.environment.folderLinks(folder) else {
                    return .failure(.failed(L10n.folderLinksActionsLinksLoadFailed(folder.title)))
                }
                return .success(["folder": folder.json, "links": links.map(\.json), "note": links.isEmpty ? "No invite links yet; share_folder makes one." : "Anyone with a link can add the folder and join its groups and channels."])
            }
        case "share_folder":
            return folder(params).flatMap { folder in
                guard let inFolder = self.environment.chats(inFolder: folder.id, limit: 200) else {
                    return .failure(.failed(L10n.folderLinksActionsChatsLoadFailed(folder.title)))
                }
                var shared = inFolder.filter { $0.kind == .group || $0.kind == .channel }
                if let wanted = params["chats"] as? [Any], !wanted.isEmpty {
                    let references = wanted.map { "\($0)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
                    shared = shared.filter { chat in references.contains { $0 == chat.id || $0 == chat.title.lowercased() || $0 == chat.username.map { "@" + $0.lowercased() } } }
                }
                guard !shared.isEmpty else {
                    return .failure(.failed(L10n.folderLinksActionsNoShareableChats(folder.title)))
                }
                let title = LocalAgentActionDispatcher.string(params["title"]).flatMap { $0.isEmpty ? nil : String($0.prefix(64)) } ?? folder.title
                let names = shared.prefix(8).map(\.title).joined(separator: ", ") + (shared.count > 8 ? " and \(shared.count - 8) more" : "")
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderLinksActionsShareFolderTitle, text: L10n.folderLinksActionsCreateLinkConfirmation(folder.title, names), actionTitle: L10n.folderLinksActionsCreateLink)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    self.environment.shareFolder(folder, title: title, chats: shared).map { link -> Any in
                        ["folder": folder.json, "link": link.json, "shared": shared.map(\.json)]
                    }
                }
            }
        case "revoke_folder_link":
            return folder(params).flatMap { folder in
                guard let link = LocalAgentActionDispatcher.string(params["link"]), !link.isEmpty else {
                    return .failure(.invalid("link is required; folder_links lists them"))
                }
                guard let links = self.environment.folderLinks(folder), let match = links.first(where: { $0.link == link || $0.link.hasSuffix("/" + link) }) else {
                    return .failure(.invalid("“\(folder.title)” has no link \(link); folder_links lists them"))
                }
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.folderLinksActionsDeleteFolderLinkTitle, text: L10n.folderLinksActionsDeleteLinkConfirmation(match.link, folder.title), actionTitle: L10n.folderLinksActionsDelete)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    if let error = self.environment.revokeFolderLink(folder, link: match.link) {
                        return .failure(.failed(error))
                    }
                    return .success(["folder": folder.json, "deleted": match.link])
                }
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private func exportedLinks(_ folder: LocalAgentFolder) -> [ExportedChatFolderLink]? {
        return wait(context.engine.peers.getExportedChatFolderLinks(id: folder.id), timeout: 15).flatMap { $0 }
    }

    private func folderLink(_ link: ExportedChatFolderLink) -> LocalAgentFolderLink {
        return LocalAgentFolderLink(title: link.title, link: link.link, chats: link.peerIds.map { String($0.toInt64()) }, isRevoked: link.isRevoked)
    }

    func folderLinks(_ folder: LocalAgentFolder) -> [LocalAgentFolderLink]? {
        return exportedLinks(folder)?.map(folderLink)
    }

    func shareFolder(_ folder: LocalAgentFolder, title: String, chats: [LocalAgentChat]) -> Result<LocalAgentFolderLink, LocalAgentActionError> {
        let peerIds = chats.compactMap(peerId)
        var failure: ExportChatFolderError?
        let signal = context.engine.peers.exportChatFolder(filterId: folder.id, title: title, peerIds: peerIds) |> map(Optional.init) |> `catch` { error -> Signal<ExportedChatFolderLink?, NoError> in
            failure = error
            return .single(nil)
        }
        guard let result = wait(signal, timeout: 20) else {
            return .failure(.failed("Telegram didn't answer in time."))
        }
        guard let link = result else {
            switch failure {
            case let .sharedFolderLimitExceeded(limit, _), let .limitExceeded(limit, _):
                return .failure(.failed(L10n.folderLinksActionsSharedFoldersLimitReachedOther(Int(limit))))
            case let .tooManyChannels(limit, _), let .tooManyChannelsInAccount(limit, _):
                return .failure(.failed(L10n.folderLinksActionsChatLimitReachedOther(Int(limit))))
            case .someUserTooManyChannels:
                return .failure(.failed(L10n.folderLinksActionsChatsNotShareable))
            default:
                return .failure(.failed(L10n.folderLinksActionsShareFolderFailed))
            }
        }
        return .success(folderLink(link))
    }

    func revokeFolderLink(_ folder: LocalAgentFolder, link: String) -> String? {
        guard let exported = exportedLinks(folder)?.first(where: { $0.link == link }) else {
            return L10n.folderLinksActionsLinkNotFound
        }
        switch finish(context.engine.peers.deleteChatFolderLink(filterId: folder.id, link: exported), timeout: 15) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.folderLinksActionsDeleteLinkFailed
        case .none:
            return L10n.folderLinksActionsDeleteLinkTimedOut
        }
    }
}
