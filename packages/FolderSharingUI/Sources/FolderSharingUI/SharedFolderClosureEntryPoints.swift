import InputDataUI
import Localization
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TGUIKit

public enum JoinCloudFolderMode {
    case join(slug: String, content: ChatFolderLinkContents)
    case joinChats(updates: ChatFolderUpdates,content: ChatFolderLinkContents, filter: ChatListFilter)
    case remove(filter: ChatListFilter, peers: [Peer], default: [PeerId])
    case sharedLinks(filter: ChatListFilter, links:[ExportedChatFolderLink])
    var initialSelection: Set<PeerId>? {
        if case let .remove(_, _, defaults) = self {
            return Set(defaults)
        }
        return nil
    }

    var peers: [Peer] {
        switch self {
        case let .join(_, content), let .joinChats(_, content, _):
            return content.peers.map { $0._asPeer() }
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
    var alreadyMemberPeerIds: Set<PeerId> {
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
            return filter.folderSharingId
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
    _ = showModalProgress(signal: context.engine.peers.checkChatFolderLink(slug: slug), for: context.window).start(next: { content in
        if let controller = SharedFolderClosureController(context: context, environment: environment, content: .join(slug: slug, content: content)) {
            showModal(with: controller, for: context.window)
        }
    }, error: { error in
        switch error {
        case .generic:
            environment.alert( L.chatMessage.folderExpired)
        }
    })
}

public func shareSharedFolder(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, filter: ChatListFilter) -> Void {
    let signal = showModalProgress(signal: context.engine.peers.getExportedChatFolderLinks(id: filter.folderSharingId), for: context.window)

    _ = signal.start(next: { links in
        if let links = links, let controller = SharedFolderClosureController(context: context, environment: environment, content: .sharedLinks(filter: filter, links: links)) {
            showModal(with: controller, for: context.window)
        }
    })
}

public func deleteSharedFolder(context: any AccountContextProtocol, environment: FolderSharingUIEnvironment, filter: ChatListFilter) -> Void {

    let includePeers: Signal<[Peer], NoError> = context.engine.data.get(
        EngineDataList(filter.data!.includePeers.peers.map(TelegramEngine.EngineData.Item.Peer.Peer.init(id:)))) |> map {
            $0.compactMap { $0?._asPeer() }.filter { $0.isChannel || $0.isSupergroup || $0.isGroup }
        }

    let defaultPeers:Signal<[PeerId], NoError> = context.engine.peers.requestLeaveChatFolderSuggestions(folderId: filter.folderSharingId)

    _ = showModalProgress(signal: combineLatest(includePeers, defaultPeers), for: context.window).start(next: { includePeers, defaultPeers in

        let invoke:()->Void = {
            _ = context.engine.peers.leaveChatFolder(folderId: filter.folderSharingId, removePeerIds: []).start()
        }
        if defaultPeers.isEmpty {
            if filter.data?.hasSharedLinks == true {
                environment.confirmAction( header: L.sharedFolder.confirmDelete, information: L.sharedFolder.confirmDeleteText, successHandler: {
                    invoke()
                })
            } else {
                environment.confirmAction( header: L.chatList.filterConfirmRemoveHeader, information: L.chatList.filterConfirmRemoveText, ok: L.chatList.filterConfirmRemoveOK, successHandler: {
                    invoke()
                })
            }
        } else if let controller = SharedFolderClosureController(context: context, environment: environment, content: .remove(filter: filter, peers: includePeers, default: defaultPeers)) {
            showModal(with: controller, for: context.window)
        }
    })

}
