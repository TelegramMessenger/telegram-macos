import Foundation
import TelegramCore
import SwiftSignalKit
import LockdownMode

public final class HTMLWidgetPublicData {
    private struct Key: Hashable {
        let account: ObjectIdentifier
        let messageId: EngineMessage.Id
        let state: ObjectIdentifier
    }

    private final class Entry {
        weak var state: HTMLBubbleState?
        let widgetId: Int64
        let poll: () -> Signal<Never, NoError>
        let subscription = MetaDisposable()
        var polling = false

        init(state: HTMLBubbleState, widgetId: Int64, poll: @escaping () -> Signal<Never, NoError>) {
            self.state = state
            self.widgetId = widgetId
            self.poll = poll
        }

        deinit {
            subscription.dispose()
        }
    }

    public static let shared = HTMLWidgetPublicData()
    private var entries: [Key: Entry] = [:]
    private var lockdownObserver: NSObjectProtocol?

    private init() {
        lockdownObserver = LockdownMode.observe { [weak self] _ in
            guard let self else { return }
            for key in Array(self.entries.keys) {
                self.update(key)
            }
        }
    }

    public func attach(state: HTMLBubbleState, widget: TelegramMediaWidget, account: Account, messages: TelegramEngine.Messages, messageId: EngineMessage.Id) {
        attachEntry(state: state, account: account, messageId: messageId, widgetId: widget.widgetId,
                    poll: { messages.pollWidgetPublicData(messageId: messageId, widgetId: $0) })
    }

    public func attachProfile(state: HTMLBubbleState, account: Account, peers: TelegramEngine.Peers, botId: EnginePeer.Id) {
        attachEntry(state: state, account: account,
                    messageId: EngineMessage.Id(peerId: botId, namespace: HTMLWidgetContext.profileNamespace, id: 0),
                    widgetId: botId.toInt64(),
                    poll: { _ in peers.pollBotProfileWidgetPublicData(botId: botId) })
    }

    private func attachEntry(state: HTMLBubbleState, account: Account, messageId: EngineMessage.Id, widgetId: Int64?, poll: @escaping (Int64) -> Signal<Never, NoError>) {
        let key = Key(account: ObjectIdentifier(account), messageId: messageId, state: ObjectIdentifier(state))
        let attach = { [weak state] in
            self.entries = self.entries.filter { $0.value.state != nil }
            guard let state else { return }
            guard let widgetId else {
                self.entries.removeValue(forKey: key)
                state.widgetWatchHandler = nil
                return
            }
            if let current = self.entries[key], current.state === state, current.widgetId == widgetId {
                self.update(key)
                return
            }
            self.entries[key] = Entry(state: state, widgetId: widgetId, poll: { poll(widgetId) })
            state.widgetWatchHandler = { self.update(key) }
            self.update(key)
        }
        if Thread.isMainThread { attach() } else { DispatchQueue.main.async(execute: attach) }
    }

    private func update(_ key: Key) {
        guard let entry = entries[key] else { return }
        guard let state = entry.state else {
            entries.removeValue(forKey: key)
            return
        }
        let polling = LockdownMode.effectiveRule(for: .miniApps) == .allow && state.widgetVisible && state.twidgetHost?.diagnostics.watchesPublicData == true
        guard polling != entry.polling else { return }
        entry.polling = polling
        entry.subscription.set(polling ? entry.poll().start() : nil)
    }
}
