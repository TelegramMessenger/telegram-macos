import Cocoa
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramUtils
import InAppSettings
import SwiftSignalKit
import Postbox
import FeatureNavigation
import InputDataUI
import BasicAlerts
import Localization
import TelegramTheme
import LoomCore
import LoomUI

func chatListFolderDropIsEligible(_ filter: ChatListFilter, peer: Peer, state: SearchPeerFolderState) -> Bool {
    guard state.groupId != nil, peer.id.namespace != Namespaces.Peer.SecretChat,
          peer is TelegramUser || peer is TelegramGroup || peer is TelegramChannel || peer is TelegramCommunity else {
        return false
    }
    if filter == .allChats {
        return state.groupId == Namespaces.PeerGroup.archive
    }
    guard let data = filter.data, !(peer is TelegramCommunity && data.isShared) else {
        return false
    }
    return !data.includePeers.peers.contains(peer.id) && !data.includePeers.pinnedPeers.contains(peer.id) && !searchPeerFolderContains(filter, peer: peer, state: state)
}

func chatListFolderDropUpdate(_ filter: ChatListFilter, peer: Peer, state: SearchPeerFolderState, limit: Int) -> SearchPeerFolderUpdate {
    guard filter.data != nil, chatListFolderDropIsEligible(filter, peer: peer, state: state) else {
        return .unchanged
    }
    return searchPeerFolderUpdate(filter, peer: peer, state: state, limit: limit)
}

func chatListFolderDragPeer(_ entry: UIChatListEntry, savedMessages: Bool, isFrozen: Bool) -> Peer? {
    guard !savedMessages, !isFrozen, case let .chat(item, _, addition, _, _, _, _, hideContent, _, _, _, _) = entry,
          addition == nil, !hideContent, item.threadData == nil, case .chatList = item.id,
          item.renderedPeer.peerId.namespace != Namespaces.Peer.SecretChat,
          let peer = item.renderedPeer.peer?._asPeer(), peer.id == item.renderedPeer.peerId,
          peer is TelegramUser || peer is TelegramGroup || peer is TelegramChannel || peer is TelegramCommunity else {
        return nil
    }
    return peer
}

private struct ChatListFolderDragState {
    let peer: Peer
    let folders: SearchPeerFolderState
    let filters: [ChatListFilter]
}

private func chatListFolderDragState(peer: Peer, context: any AccountContextProtocol) -> Signal<ChatListFolderDragState?, NoError> {
    let state = combineLatest(searchPeerContextMenuSnapshot(peer: peer, context: context, canPin: false), context.engine.peers.updatedChatListFilters())
    |> deliverOnMainQueue
    |> map { snapshot, filters -> ChatListFolderDragState? in
        return ChatListFolderDragState(peer: snapshot.peer, folders: snapshot.folders, filters: filters)
    }
    return .single(nil) |> then(state)
}

final class ChatListFolderDragSource: NSObject, NSDraggingSource {
    let context: any AccountContextProtocol
    let peer: Peer
    let token = UUID().uuidString
    private(set) var isActive = true
    let validSurface: () -> Bool
    private var membership: ChatListFolderDragState?
    private let membershipDisposable = MetaDisposable()
    private(set) var revision = 0
    var verifiedSequence: Int?
    var presentation: ChatListFolderDragPresentation?

    init(context: any AccountContextProtocol, peer: Peer, validSurface: @escaping () -> Bool) {
        self.context = context
        self.peer = peer
        self.validSurface = validSurface
        super.init()
        membershipDisposable.set(chatListFolderDragState(peer: peer, context: context).start(next: { [weak self] state in
            guard let self, self.isActive else { return }
            self.membership = state
            self.revision += 1
        }))
    }

    func isEligible(for filter: ChatListFilter) -> Bool {
        guard let membership else { return false }
        let current: ChatListFilter
        if filter == .allChats {
            current = .allChats
        } else if let filter = membership.filters.first(where: { ChatListUIHooks.shared.chatListFilterId($0) == ChatListUIHooks.shared.chatListFilterId(filter) }) {
            current = filter
        } else {
            return false
        }
        return chatListFolderDropIsEligible(current, peer: membership.peer, state: membership.folders)
    }

    private func stopObserving() {
        membershipDisposable.dispose()
        membership = nil
    }

    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext) -> NSDragOperation {
        return context == .withinApplication ? .copy : []
    }

    func ignoreModifierKeys(for session: NSDraggingSession) -> Bool {
        return true
    }

    func draggingSession(_ session: NSDraggingSession, movedTo screenPoint: NSPoint) {
        presentation?.move(to: session.draggingLocation)
    }

    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        isActive = false
        stopObserving()
        session.enumerateDraggingItems(options: [], for: nil, classes: [NSPasteboardItem.self], searchOptions: [:]) { [weak self] item, _, _ in
            self?.presentation?.dragFrame = item.draggingFrame
        }
        presentation?.ended(at: session.draggingLocation)
    }

    func consume() {
        isActive = false
        stopObserving()
        presentation?.invalidate()
    }

    func accept(destination: (() -> NSView?)?) {
        isActive = false
        stopObserving()
        presentation?.accept(destination: destination)
    }

    deinit {
        membershipDisposable.dispose()
    }
}

public enum ChatListFolderDrop {
    public static let pasteboardType = NSPasteboard.PasteboardType("org.telegram.chat-folder-peer")

    private static func source(_ sender: NSDraggingInfo, context: any AccountContextProtocol, filter: ChatListFilter?) -> ChatListFolderDragSource? {
        guard let source = sender.draggingSource as? ChatListFolderDragSource, source.isActive, source.validSurface(),
              source.context.account === context.account, !context.isFrozen, !source.context.isFrozen,
              sender.draggingSourceOperationMask.contains(.copy),
              source.peer.id.namespace != Namespaces.Peer.SecretChat,
              source.peer is TelegramUser || source.peer is TelegramGroup || source.peer is TelegramChannel || source.peer is TelegramCommunity else {
            return nil
        }
        if source.verifiedSequence != sender.draggingSequenceNumber {
            guard sender.draggingPasteboard.string(forType: pasteboardType) == source.token else {
                return nil
            }
            source.verifiedSequence = sender.draggingSequenceNumber
        }
        if let filter, !source.isEligible(for: filter) {
            return nil
        }
        return source
    }

    static func revision(_ sender: NSDraggingInfo) -> Int {
        return (sender.draggingSource as? ChatListFolderDragSource)?.revision ?? 0
    }

    static func canScroll(_ sender: NSDraggingInfo, context: any AccountContextProtocol) -> Bool {
        return source(sender, context: context, filter: nil) != nil
    }

    public static func validate(_ sender: NSDraggingInfo, context: any AccountContextProtocol, filter: ChatListFilter) -> NSDragOperation {
        return source(sender, context: context, filter: filter) == nil ? [] : .copy
    }

    public static func perform(_ sender: NSDraggingInfo, context: any AccountContextProtocol, filter: ChatListFilter, destination: (() -> NSView?)? = nil, completed: @escaping (Bool) -> Void = { _ in }) -> Bool {
        guard let source = source(sender, context: context, filter: filter) else {
            return false
        }
        source.accept(destination: destination)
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
                if let presentation = source.presentation {
                    presentation.complete(added: changed, completed: completed)
                } else {
                    completed(changed)
                }
            })
            return true
        }
        let filterId = ChatListUIHooks.shared.chatListFilterId(filter)
        _ = (searchPeerContextMenuSnapshot(peer: source.peer, context: context, canPin: false)
        |> take(1)
        |> deliverOnMainQueue
        |> mapToSignal { snapshot -> Signal<SearchPeerFolderUpdate, NoError> in
            guard !context.isFrozen else {
                return .single(.unchanged)
            }
            let limit = context.isPremium ? context.premiumLimits.dialog_filters_chats_limit_premium : context.premiumLimits.dialog_filters_chats_limit_default
            let result = Atomic<SearchPeerFolderUpdate>(value: .unchanged)
            return context.engine.peers.updateChatListFiltersInteractively { list in
                guard !context.isFrozen else { return list }
                var list = list
                if let index = list.firstIndex(where: { ChatListUIHooks.shared.chatListFilterId($0) == filterId }) {
                    let update = chatListFolderDropUpdate(list[index], peer: snapshot.peer, state: snapshot.folders, limit: limit)
                    _ = result.swap(update)
                    if case let .updated(data) = update {
                        list[index] = list[index].withUpdatedData(data)
                    }
                }
                return list
            } |> map { _ in result.with { $0 } }
        }
        |> deliverOnMainQueue).start(next: { result in
            let added: Bool
            if case .updated = result {
                added = true
            } else {
                added = false
            }
            if let presentation = source.presentation {
                presentation.complete(added: added, completed: completed)
            } else {
                completed(added)
            }
            if case .includeLimitReached = result {
                if context.isPremium {
                    alert(for: context.window, info: L.chatList.filterIncludeLimitReached)
                } else {
                    AppActions.perform(.featureShowPremiumLimit, context, (.chatInFolders, nil))
                }
            }
        })
        return true
    }
}

enum ChatListFolderDrag {
    static func marks(of avatar: Element, key: String, in view: LoomView) -> [Element] {
        let suffix = "-" + key
        let matches: (Element) -> Bool = { $0.style.id.hasPrefix("folder-drag-mark-") && $0.style.id.hasSuffix(suffix) }
        var row: Element? = avatar
        while let current = row, current.style.id != key { row = current.parent }
        guard let row else {
            return view.elements(where: matches)
        }
        var result: [Element] = []
        var stack: [Element] = [row]
        while let element = stack.popLast() {
            guard !element.style.hidden else { continue }
            if matches(element) { result.append(element) }
            stack.append(contentsOf: element.children.filter { element.hostsChosenAlternative($0) })
        }
        return result
    }

    static func isReorderableRow(containing element: Element) -> Bool {
        var current: Element? = element
        while let node = current {
            if node.kind == .group, let list = node.parent, list.kind == .forEach, list.style.onMove != nil {
                return !node.style.moveDisabled && !node.children.contains { $0.style.moveDisabled }
            }
            current = node.parent
        }
        return false
    }

    static func install(on loomView: LoomView, context: any AccountContextProtocol, peer: @escaping (String) -> Peer?) {
        loomView.plugin(ChatListFolderLoomPointer.self)?.candidate = { [weak loomView] point in
            guard let loomView,
                  let avatar = loomView.deepestElement(at: point, where: { $0.style.id.hasPrefix("avatar-") }),
                  let surface = ChatListFolderLoomSurface(view: loomView, element: avatar) else { return nil }
            let key = String(avatar.style.id.dropFirst("avatar-".count))
            guard peer(key) != nil, context.layout != .minimisize || !isReorderableRow(containing: avatar) else { return nil }
            let decorations = marks(of: avatar, key: key, in: loomView).compactMap { ChatListFolderLoomSurface(view: loomView, element: $0) }
            return ChatListFolderLoomPointer.Candidate(avatar: surface, decorations: decorations, eligible: { [weak loomView] in
                loomView?.window != nil && peer(key) != nil
            }, begin: { [weak loomView] event, candidate in
                guard let loomView, let current = peer(key), let frame = candidate.avatar.frame,
                      let presentation = ChatListFolderDragPresentation(origin: candidate.avatar, decorations: candidate.decorations, shadowColor: theme.colors.text.withAlphaComponent(0.25), backgroundColor: theme.colors.background.withAlphaComponent(0)) else { return nil }
                let source = ChatListFolderDragSource(context: context, peer: current, validSurface: { [weak loomView] in
                    guard let loomView, loomView.window != nil, !loomView.isRevealActive, !loomView.isReordering else { return false }
                    return candidate.avatar.visibleFrame != nil && candidate.eligible()
                })
                source.presentation = presentation
                let pasteboard = NSPasteboardItem()
                pasteboard.setString(source.token, forType: ChatListFolderDrop.pasteboardType)
                let dragging = NSDraggingItem(pasteboardWriter: pasteboard)
                let inset: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 8 : 11
                dragging.setDraggingFrame(frame.insetBy(dx: -inset, dy: -inset), contents: presentation.draggingImage)
                presentation.lift()
                let session = loomView.beginDraggingSession(with: [dragging], event: event, source: source)
                session.animatesToStartingPositionsOnCancelOrFail = false
                return ChatListFolderLoomPointer.Session(cancel: { source.consume() }, isPresenting: { presentation.isPresenting })
            })
        }
    }
}
