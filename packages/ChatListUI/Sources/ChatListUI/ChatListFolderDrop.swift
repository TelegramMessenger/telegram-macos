import TelegramContext; import Foundation; import TelegramCore
import TelegramUtils
import SwiftSignalKit
import InputDataUI
import TelegramTheme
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
    private(set) static weak var current: ChatListFolderDragSource?
    let token = UUID().uuidString
    private(set) var isActive = true
    var point = CGPoint.zero
    weak var follower: ChatListFolderDropSurface?
    let validSurface: () -> Bool
    private var membership: (peer: EnginePeer, folders: SearchPeerFolderState, filters: [ChatListFilter])?
    private let membershipDisposable = MetaDisposable()
    private(set) var revision = 1
    let presentation: ChatListFolderDragPresentation
    private var session: AnyObject?

    init(context: any AccountContextProtocol, peer: EnginePeer, presentation: ChatListFolderDragPresentation, validSurface: @escaping () -> Bool) {
        self.context = context
        self.peer = peer
        self.validSurface = validSurface
        self.presentation = presentation
        Self.current = self
        let state = combineLatest(searchPeerContextMenuSnapshot(peer: peer, context: context, canPin: false), context.engine.peers.updatedChatListFilters())
        membershipDisposable.set((state |> deliverOnMainQueue).start(next: { [weak self] snapshot, filters in
            guard let self, self.isActive else { return }
            self.membership = (snapshot.peer, snapshot.folders, filters)
            self.revision += 1
            self.follower?.update(self)
        }))
    }

    func begin(from view: any LoomPageView, event: PlatformInputEvent, frame: CGRect) -> Bool {
        session = Hosts.current.dragToken(token, from: view, event: event, frame: frame, image: presentation.image, size: presentation.imageSize, moved: { [weak self] point in
            guard let self else { return }
            self.point = point
            self.presentation.move(to: point)
            self.follower?.update(self)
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
        (isActive, follower) = (false, nil)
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
    static func accepts(_ source: ChatListFolderDragSource, context: any AccountContextProtocol, filter: ChatListFilter? = nil) -> Bool {
        let peer = source.peer._asPeer()
        return source.isActive && source.validSurface() && source.context.account === context.account && !context.isFrozen && !source.context.isFrozen
            && peer.id.namespace != Namespaces.Peer.SecretChat && (peer is TelegramUser || peer is TelegramGroup || peer is TelegramChannel || peer is TelegramCommunity)
            && filter.map(source.isEligible) != false
    }

    static func perform(_ source: ChatListFolderDragSource, context: any AccountContextProtocol, filter: ChatListFilter, destinationFrame: @escaping () -> CGRect?, completed: @escaping (Bool) -> Void) -> Bool {
        guard accepts(source, context: context, filter: filter) else { return false }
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
    static func install(on loomView: any LoomPageView, context: any AccountContextProtocol, peer: @escaping (String) -> EnginePeer?) {
        let old = loomView as? LoomView, pointer = old.map { $0.plugin(ChatListFolderLoomPointer.self) } ?? ChatListFolderLoomPointer()
        if old == nil { pointer?.follow(loomView) }
        pointer?.candidate = { [weak loomView] point in
            guard let loomView, let id = loomView.hitID(at: point, where: { $0.hasPrefix("avatar-") }),
                  let surface = ChatListFolderLoomSurface(view: loomView, id: id) else { return nil }
            let key = String(id.dropFirst("avatar-".count))
            guard peer(key) != nil else { return nil }
            let matches: (String) -> Bool = { $0.hasPrefix("folder-drag-mark-") && $0.hasSuffix("-" + key) }
            let decorations: [ChatListFolderLoomSurface]
            if let old = loomView as? LoomView, !old.showsRustRows {
                guard let avatar = old.placement(id: id), context.layout != .minimisize || !avatar.target.canMoveRow else { return nil }
                decorations = avatar.matchingTargets(inAncestor: key, where: matches).compactMap { ChatListFolderLoomSurface(view: old, id: $0.placement(in: old).id) }
            } else {
                guard context.layout != .minimisize || loomView.displayedPart(id: id)?.movable == false else { return nil }
                decorations = loomView.namedParts(in: key).filter(matches).compactMap { ChatListFolderLoomSurface(view: loomView, id: $0) }
            }
            return ChatListFolderLoomPointer.Candidate(avatar: surface, decorations: decorations, eligible: { [weak loomView] in
                loomView?.window != nil && peer(key) != nil
            }, begin: { [weak loomView] event, candidate in
                guard let loomView, let current = peer(key), let frame = candidate.avatar.frame,
                      let presentation = ChatListFolderDragPresentation(origin: candidate.avatar, decorations: candidate.decorations, ink: theme.colors.text.cgColor) else { return nil }
                let source = ChatListFolderDragSource(context: context, peer: current, presentation: presentation, validSurface: { [weak loomView] in
                    guard let loomView, loomView.window != nil, !loomView.isRevealActive, (loomView as? LoomView)?.isReordering != true else { return false }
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
