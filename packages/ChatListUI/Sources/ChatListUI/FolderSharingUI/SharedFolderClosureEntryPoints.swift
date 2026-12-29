import InputDataUI; import TelegramUtils
import SwiftSignalKit
import TelegramContext
import TelegramCore
import Foundation; import LoomCore; import LoomUI; import PlatformServices

public enum JoinCloudFolderMode {
    case join(slug: String, content: ChatFolderLinkContents)
    case joinChats(updates: ChatFolderUpdates,content: ChatFolderLinkContents, filter: ChatListFilter)
    case remove(filter: ChatListFilter, peers: [EnginePeer], default: [EnginePeer.Id])
    case sharedLinks(filter: ChatListFilter, links:[ExportedChatFolderLink])
    var initialSelection: [EnginePeer.Id]? {
        if case let .remove(_, _, defaults) = self {
            return defaults
        }
        return nil
    }

    var peers: [EnginePeer] {
        switch self {
        case let .join(_, content), let .joinChats(_, content, _):
            return content.peers
        case let .remove(_, peers, _):
            return peers
        case .sharedLinks:
            return []
        }
    }
    var title: String {
        switch self {
        case let .join(_, content), let .joinChats(_, content, _):
            return content.title?.text ?? ""
        case let .remove(filter, _, _):
            return filter.title
        case let .sharedLinks(filter, _):
            return filter.title
        }
    }
    var titleEntities: [MessageTextEntity] {
        switch self {
        case let .join(_, content), let .joinChats(_, content, _):
            return content.title?.entities ?? []
        case let .remove(filter, _, _):
            return filter.entities
        case let .sharedLinks(filter, _):
            return filter.entities
        }
    }
    var alreadyMemberPeerIds: Set<EnginePeer.Id> {
        switch self {
        case let .join(_, content):
            return content.alreadyMemberPeerIds
        case let .joinChats(_, content, _):
            return folderSharingJoinedChannelIds(content.peers)
        case .remove, .sharedLinks:
            return []
        }
    }
    var localFilterId: Int32? {
        switch self {
        case let .join(_, content), let .joinChats(_, content, _):
            return content.localFilterId
        case let .remove(filter, _, _), let .sharedLinks(filter, _):
            return filter.folderId
        }
    }
    var inviteLinks: [ExportedChatFolderLink]? {
        switch self {
        case let  .sharedLinks(_, links):
            return links
        default:
            return nil
        }
    }
}

public func loadAndShowSharedFolder(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, slug: String) -> Void {
    let progress = LoomSpinnerBinding.current
    let work = withLoomSpinner(context.engine.peers.checkChatFolderLink(slug: slug), progress: progress, window: context.window).start(next: { content in
        LoomScreens.present("folder.sharing", context: context, native: ["environment": environment, "content": JoinCloudFolderMode.join(slug: slug, content: content)])
    }, error: { error in
        switch error {
        case .generic:
            LoomAppUI.info(L.chatMessage.folderExpired, for: context.window)
        }
    })
    progress?.bind(work)
}

private func whenLoaded<T>(_ signal: Signal<T, NoError>, context: any AccountContextProtocol, _ show: @escaping (T) -> Void) {
    let progress = LoomSpinnerBinding.current
    let request = withLoomSpinner(signal |> take(1), progress: progress, window: context.window, delay: 0).start(next: show)
    progress?.bind(request)
}

public func shareSharedFolder(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, filter: ChatListFilter) -> Void {
    whenLoaded(context.engine.peers.getExportedChatFolderLinks(id: filter.folderId), context: context) { links in
        guard let links else { return LoomAppUI.info(L.unscoped.unknownError, for: context.window) }
        LoomScreens.present("folder.sharing", context: context, native: ["environment": environment, "content": JoinCloudFolderMode.sharedLinks(filter: filter, links: links)])
    }
}

public func deleteSharedFolder(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, filter: ChatListFilter) -> Void {

    let includePeers: Signal<[EnginePeer], NoError> = context.engine.data.get(
        EngineDataList(filter.data!.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map {
            $0.compactMap { $0 }.filter { if case .channel = $0 { true } else if case .legacyGroup = $0 { true } else { false } }
        }

    let defaultPeers:Signal<[EnginePeer.Id], NoError> = context.engine.peers.requestLeaveChatFolderSuggestions(folderId: filter.folderId)

    whenLoaded(combineLatest(includePeers, defaultPeers), context: context) { includePeers, defaultPeers in
        if defaultPeers.isEmpty {
            let shared = filter.data?.hasSharedLinks == true
            LoomAppUI.ask(shared ? L.sharedFolder.confirmDeleteText : L.chatList.filterConfirmRemoveText, title: shared ? L.sharedFolder.confirmDelete : L.chatList.filterConfirmRemoveHeader,
                          ok: shared ? L.alert.ok : L.chatList.filterConfirmRemoveOK, for: context.window) {
                if $0.ok { _ = context.engine.peers.leaveChatFolder(folderId: filter.folderId, removePeerIds: []).start() }
            }
        } else {
            LoomScreens.present("folder.sharing", context: context, native: ["environment": environment, "content": JoinCloudFolderMode.remove(filter: filter, peers: includePeers, default: defaultPeers)])
        }
    }
}
