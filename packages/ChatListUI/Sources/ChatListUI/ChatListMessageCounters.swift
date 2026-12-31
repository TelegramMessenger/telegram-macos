import Foundation
import LoomUI
import TelegramCore

final class ChatListMessageCounters {
    private let tracker: AccountViewTracker
    private var context: Int { ObjectIdentifier(self).hashValue }
    private var threads = Set<EnginePeerAndThreadId>()
    private var shown = false
    private var scheduled = false
    private var moving = false

    private init(tracker: AccountViewTracker) { self.tracker = tracker }
    deinit { tracker.endMessageCounterContext(context: context) }

    static func observe(_ view: any LoomPageView, tracker: AccountViewTracker, item: @escaping (String) -> EngineChatList.Item?) {
        let counters = ChatListMessageCounters(tracker: tracker)
        let refresh = { [weak view, counters] in
            guard let view, !counters.moving, !counters.scheduled else { return }
            counters.scheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak view, weak counters] in
                guard let view, let counters else { return }
                counters.scheduled = false
                if !counters.moving { counters.update(view, item: item) }
            }
        }
        let onUpdate = view.onUpdate
        view.onUpdate = { metrics in
            onUpdate?(metrics)
            refresh()
        }
        if let view = view as? LoomView {
            view.addScrollObserver { _ in refresh() }
            view.addLiveScrollObserver { element, started in
                guard element.style.id == ChatListLoomBody.rowScope else { return }
                counters.moving = started
                if !started { refresh() }
            }
            view.onVisibleRectChange = { _ in refresh() }
        }
        let changeWindow = view.onWindowChange
        view.onWindowChange = { change in
            changeWindow?(change)
            if case .attachment(nil) = change { counters.moving = false }
            refresh()
        }
        view.onHostHide = {
            counters.moving = false
            refresh()
        }
        view.onHostUnhide = refresh
        refresh()
    }

    private func update(_ view: any LoomPageView, item: (String) -> EngineChatList.Item?) {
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

    static func visibleThreads(in view: any LoomPageView, item: (String) -> EngineChatList.Item?) -> Set<EnginePeerAndThreadId> {
        var result = Set<EnginePeerAndThreadId>()
        for row in view.visibleRows(within: ChatListLoomBody.rowScope) {
            guard let key = row.key.asString, let chat = item(key) else { continue }
            let peerId = chat.renderedPeer.peerId
            guard peerId.namespace != Namespaces.Peer.SecretChat else { continue }
            result.insert(EnginePeerAndThreadId(peerId: peerId, threadId: nil))
            if case let .forum(threadId) = chat.id {
                result.insert(EnginePeerAndThreadId(peerId: peerId, threadId: threadId))
            }
        }
        return result
    }
}
