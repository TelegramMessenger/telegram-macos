import Foundation
import LoomUI
import Postbox
import TelegramCore

final class ChatListMessageCounters {
    private let tracker: AccountViewTracker
    private var context: Int { ObjectIdentifier(self).hashValue }
    private var threads = Set<PeerAndThreadId>()
    private var shown = false
    private var scheduled = false

    private init(tracker: AccountViewTracker) {
        self.tracker = tracker
    }

    deinit {
        tracker.endMessageCounterContext(context: context)
    }

    static func observe(_ view: LoomView, tracker: AccountViewTracker, item: @escaping (String) -> EngineChatList.Item?) {
        let counters = ChatListMessageCounters(tracker: tracker)
        let refresh = { [weak view, counters] in
            guard let view, !counters.scheduled else { return }
            counters.scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak view, weak counters] in
                guard let view, let counters else { return }
                counters.scheduled = false
                counters.update(view, item: item)
            }
        }
        let onUpdate = view.onUpdate
        view.onUpdate = { metrics in
            onUpdate?(metrics)
            refresh()
        }
        view.addScrollObserver { _ in refresh() }
        view.onWindowChange = { _ in refresh() }
        view.onHostHide = refresh
        view.onHostUnhide = refresh
        view.onVisibleRectChange = { _ in refresh() }
        refresh()
    }

    private func update(_ view: LoomView, item: (String) -> EngineChatList.Item?) {
        let isShown = view.window != nil && !view.isHiddenOrHasHiddenAncestor && !view.visibleRect.isEmpty
        if isShown {
            let visible = Self.visibleThreads(in: view, item: item)
            if threads != visible {
                threads = visible
                tracker.updateVisibleMessageCounters(context: context, threads: visible.map { ($0.peerId, $0.threadId) })
            }
        }
        if shown != isShown {
            shown = isShown
            tracker.updateMessageCounterContextShown(context: context, isShown: isShown)
        }
    }

    static func visibleThreads(in view: LoomView, item: (String) -> EngineChatList.Item?) -> Set<PeerAndThreadId> {
        guard let scroll = view.firstScroll() else { return [] }
        var frame = view.absoluteFrame(scroll)
        let top = max(scroll.contentInsetTop, view.scrollerInsets.top)
        frame.origin.y += top
        frame.size.height = max(0, frame.height - top - scroll.contentInsetBottom)
        let viewport = frame.intersection(view.visibleRect)
        guard !viewport.isEmpty else { return [] }
        var result = Set<PeerAndThreadId>()
        for list in view.runtime.lazyForEaches {
            guard let rows = list.lazyRows else { continue }
            for index in list.renderedRange where rows.indices.contains(index) {
                guard let row = rows[index], let content = row.layoutChildren.first,
                      !view.absoluteFrame(content).intersection(viewport).isEmpty,
                      let key = row.key.asString, let chat = item(key) else { continue }
                let peerId = chat.renderedPeer.peerId
                guard peerId.namespace != Namespaces.Peer.SecretChat else { continue }
                result.insert(PeerAndThreadId(peerId: peerId, threadId: nil))
                if case let .forum(threadId) = chat.id {
                    result.insert(PeerAndThreadId(peerId: peerId, threadId: threadId))
                }
            }
        }
        return result
    }
}
