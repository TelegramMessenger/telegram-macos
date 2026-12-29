import TelegramContext; import Foundation; import TelegramCore
import TelegramUtils
import SwiftSignalKit
import InputDataUI
import TelegramTheme
import LoomCore
import LoomUI
import PlatformServices

func chatListFolderDropIsEligible(_ filter: ChatListFilter, peer: EnginePeer, state: SearchPeerFolderState) -> Bool {
    let raw = peer._asPeer()
    guard state.groupId != nil, peer.id.namespace != Namespaces.Peer.SecretChat,
          raw is TelegramUser || raw is TelegramGroup || raw is TelegramChannel || raw is TelegramCommunity else {
        return false
    }
    if filter == .allChats {
        return state.groupId == Namespaces.PeerGroup.archive
    }
    guard let data = filter.data, !(raw is TelegramCommunity && data.isShared) else {
        return false
    }
    return !data.includePeers.peers.contains(peer.id) && !data.includePeers.pinnedPeers.contains(peer.id) && !searchPeerFolderContains(filter, peer: peer, state: state)
}

func chatListFolderDropUpdate(_ filter: ChatListFilter, peer: EnginePeer, state: SearchPeerFolderState, limit: Int) -> SearchPeerFolderUpdate {
    guard filter.data != nil, chatListFolderDropIsEligible(filter, peer: peer, state: state) else {
        return .unchanged
    }
    return searchPeerFolderUpdate(filter, peer: peer, state: state, limit: limit)
}

func chatListFolderDragPeer(_ entry: UIChatListEntry, savedMessages: Bool, isFrozen: Bool) -> EnginePeer? {
    guard !savedMessages, !isFrozen, case let .chat(item, _, addition, _, _, _, _, hideContent, _, _, _, _) = entry,
          addition == nil, !hideContent, item.threadData == nil, case .chatList = item.id,
          item.renderedPeer.peerId.namespace != Namespaces.Peer.SecretChat,
          let peer = item.renderedPeer.peer, peer.id == item.renderedPeer.peerId,
          peer._asPeer() is TelegramUser || peer._asPeer() is TelegramGroup || peer._asPeer() is TelegramChannel || peer._asPeer() is TelegramCommunity else {
        return nil
    }
    return peer
}

final class ChatListFolderDragSource {
    let context: any AccountContextProtocol
    let peer: EnginePeer
    let token = UUID().uuidString
    private(set) var isActive = true
    let validSurface: () -> Bool
    private var membership: (peer: EnginePeer, folders: SearchPeerFolderState, filters: [ChatListFilter])?
    private let membershipDisposable = MetaDisposable()
    private(set) var revision = 1
    var verifiedSequence: Int?
    let presentation: ChatListFolderDragPresentation
    private var session: AnyObject?

    init(context: any AccountContextProtocol, peer: EnginePeer, presentation: ChatListFolderDragPresentation, validSurface: @escaping () -> Bool) {
        self.context = context
        self.peer = peer
        self.validSurface = validSurface
        self.presentation = presentation
        let state = combineLatest(searchPeerContextMenuSnapshot(peer: peer, context: context, canPin: false), context.engine.peers.updatedChatListFilters())
        membershipDisposable.set((state |> deliverOnMainQueue).start(next: { [weak self] snapshot, filters in
            guard let self, self.isActive else { return }
            self.membership = (snapshot.peer, snapshot.folders, filters)
            self.revision += 1
        }))
    }

    func begin(from view: LoomView, event: PlatformInputEvent, frame: CGRect) -> Bool {
        session = Hosts.current.dragToken(token, ChatListFolderDrop.pasteboardType, from: view, owner: self, event: event, frame: frame, image: presentation.image, size: presentation.imageSize, moved: { [weak self] point in
            self?.presentation.move(to: point)
        }, ended: { [weak self] point, frame in
            self?.stopObserving()
            if let frame { self?.presentation.dragFrame = frame }
            self?.presentation.ended(at: point)
        })
        return session != nil
    }

    func isEligible(for filter: ChatListFilter) -> Bool {
        guard let membership else { return false }
        let current: ChatListFilter? = filter == .allChats ? .allChats : membership.filters.first { $0.folderId == filter.folderId }
        guard let current else { return false }
        return chatListFolderDropIsEligible(current, peer: membership.peer, state: membership.folders)
    }

    private func stopObserving() {
        isActive = false
        membershipDisposable.dispose()
        membership = nil
    }

    func consume() {
        stopObserving()
        presentation.invalidate()
    }

    func accept(destination: (() -> CGRect?)?) {
        stopObserving()
        presentation.accept(destination: destination)
    }

    deinit {
        membershipDisposable.dispose()
    }
}

enum ChatListFolderDrop {
    static let pasteboardType = PlatformPasteboardType("org.telegram.chat-folder-peer")

    private static func source(_ drop: PlatformDrop, context: any AccountContextProtocol, filter: ChatListFilter?) -> ChatListFolderDragSource? {
        guard let source = drop.source as? ChatListFolderDragSource, source.isActive, source.validSurface(),
              source.context.account === context.account, !context.isFrozen, !source.context.isFrozen,
              drop.allowsCopy,
              source.peer.id.namespace != Namespaces.Peer.SecretChat,
              source.peer._asPeer() is TelegramUser || source.peer._asPeer() is TelegramGroup || source.peer._asPeer() is TelegramChannel || source.peer._asPeer() is TelegramCommunity else {
            return nil
        }
        if source.verifiedSequence != drop.sequence {
            guard drop.pasteboard.string(forType: pasteboardType) == source.token else {
                return nil
            }
            source.verifiedSequence = drop.sequence
        }
        if let filter, !source.isEligible(for: filter) {
            return nil
        }
        return source
    }

    static func revision(_ drop: PlatformDrop) -> Int {
        return (drop.source as? ChatListFolderDragSource)?.revision ?? 0
    }

    static func canScroll(_ drop: PlatformDrop, context: any AccountContextProtocol) -> Bool {
        return source(drop, context: context, filter: nil) != nil
    }

    static func validate(_ drop: PlatformDrop, context: any AccountContextProtocol, filter: ChatListFilter) -> Bool {
        return source(drop, context: context, filter: filter) != nil
    }

    static func perform(_ drop: PlatformDrop, context: any AccountContextProtocol, filter: ChatListFilter, destinationFrame: @escaping () -> CGRect?, completed: @escaping (Bool) -> Void) -> Bool {
        guard let source = source(drop, context: context, filter: filter) else {
            return false
        }
        source.accept(destination: destinationFrame)
        if filter == .allChats {
            _ = (searchPeerContextMenuSnapshot(peer: source.peer, context: context, canPin: false)
            |> take(1)
            |> mapToSignal { snapshot -> Signal<Bool, NoError> in
                guard !context.isFrozen, chatListFolderDropIsEligible(.allChats, peer: snapshot.peer, state: snapshot.folders) else {
                    return .single(false)
                }
                return context.engine.peers.updatePeersGroupIdInteractively(peerIds: [snapshot.peer.id], groupId: .root)
                |> map { _ -> Bool in false }
                |> then(.single(true))
            }
            |> deliverOnMainQueue).start(next: { changed in
                source.presentation.complete(added: changed, completed: completed)
            })
            return true
        }
        let filterId = filter.folderId
        _ = (searchPeerContextMenuSnapshot(peer: source.peer, context: context, canPin: false)
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { snapshot -> Signal<SearchPeerFolderUpdate, NoError> in
            guard !context.isFrozen else {
                return .single(.unchanged)
            }
            let limit = context.limit(.folderChats)
            return updateChatListFolder(context: context, filterId: { filterId }, canUpdate: { !context.isFrozen }) { filter in
                chatListFolderDropUpdate(filter, peer: snapshot.peer, state: snapshot.folders, limit: limit)
            } |> deliverOnMainQueue
        }).start(next: { result in
            if case .updated = result {
                source.presentation.complete(added: true, completed: completed)
            } else {
                source.presentation.complete(added: false, completed: completed)
            }
            if case .includeLimitReached = result {
                AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil))
            }
        })
        return true
    }
}

enum ChatListFolderDrag {
    static func isReorderableRow(containing element: Element) -> Bool { element.canMoveRow }

    static func install(on loomView: LoomView, context: any AccountContextProtocol, peer: @escaping (String) -> EnginePeer?) {
        loomView.plugin(ChatListFolderLoomPointer.self)?.candidate = { [weak loomView] point in
            guard let loomView, let id = loomView.hitID(at: point, where: { $0.hasPrefix("avatar-") }),
                  let surface = ChatListFolderLoomSurface(view: loomView, id: id) else { return nil }
            let key = String(id.dropFirst("avatar-".count))
            guard peer(key) != nil else { return nil }
            let matches: (String) -> Bool = { $0.hasPrefix("folder-drag-mark-") && $0.hasSuffix("-" + key) }
            let decorations: [ChatListFolderLoomSurface]
            if loomView.showsRustRows {
                guard context.layout != .minimisize || loomView.displayedPart(id: id)?.movable == false else { return nil }
                decorations = loomView.namedParts(in: key).filter(matches).compactMap { ChatListFolderLoomSurface(view: loomView, id: $0) }
            } else {
                guard let avatar = loomView.placement(id: id), context.layout != .minimisize || !avatar.target.canMoveRow else { return nil }
                decorations = avatar.matchingTargets(inAncestor: key, where: matches).compactMap { ChatListFolderLoomSurface(view: loomView, id: $0.placement(in: loomView).id) }
            }
            return ChatListFolderLoomPointer.Candidate(avatar: surface, decorations: decorations, eligible: { [weak loomView] in
                loomView?.window != nil && peer(key) != nil
            }, begin: { [weak loomView] event, candidate in
                guard let loomView, let current = peer(key), let frame = candidate.avatar.frame,
                      let presentation = ChatListFolderDragPresentation(origin: candidate.avatar, decorations: candidate.decorations, ink: theme.colors.text.cgColor) else { return nil }
                let source = ChatListFolderDragSource(context: context, peer: current, presentation: presentation, validSurface: { [weak loomView] in
                    guard let loomView, loomView.window != nil, !loomView.isRevealActive, !loomView.isReordering else { return false }
                    return candidate.avatar.visibleFrame != nil && candidate.eligible()
                })
                let pickup = ChatListFolderDragMotion.pickupFrame(anchor: frame, reduced: Platform.current.accessibility.reduceMotion)
                presentation.lift()
                guard source.begin(from: loomView, event: event, frame: pickup) else {
                    source.consume()
                    return nil
                }
                return ChatListFolderLoomPointer.Session(cancel: { source.consume() }, isPresenting: { presentation.isPresenting })
            })
        }
    }
}
