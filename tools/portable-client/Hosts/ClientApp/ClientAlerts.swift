import CLoomHost
import Foundation
import PlatformServices
import Postbox
import SwiftSignalKit
import TelegramCore

final class ClientAlerts {
    typealias Batch = [([Message], PeerGroupId, Bool, MessageHistoryThreadData?)]

    private let account: Account
    private let engine: TelegramEngine
    private let labels: ClientLabels
    private let chat: () -> PeerAndThreadId?
    private let open: (PeerId, Message?) -> Void
    private let incoming = ValuePipe<Batch>()
    private let deferral = PasscodeLockDeferral()
    private let opening = MetaDisposable()
    private let reading = MetaDisposable()
    private let disposables = DisposableSet()
    private var history = NotificationHistory()
    private var alerted: Set<PeerId> = []
    private var settings = InAppNotificationSettings.defaultSettings
    private var locked = false
    private var activation: NSObjectProtocol?

    init(_ account: Account, engine: TelegramEngine, manager: ClientAlertSettings.Manager, labels: ClientLabels, locked: Signal<Bool, NoError>, chat: @escaping () -> PeerAndThreadId?, open: @escaping (PeerId, Message?) -> Void) {
        (self.account, self.engine, self.labels, self.chat, self.open) = (account, engine, labels, chat, open)
        L.text = { labels.text($0) }
        ClientAlertSettings.prepare(manager)
        let notifications = Platform.current.notifications, postbox = account.postbox, own = account.peerId
        notifications.delegate = self
        notifications.setCategories([PlatformNotificationCategory(identifier: ClientAlert.replyCategory, reply: PlatformNotificationReplyAction(
            identifier: ClientAlert.replyCategory, title: labels.text("Notification.Reply"), buttonTitle: labels.text("Notification.Title.Reply"), placeholder: labels.text("Notification.Input.Reply")))])
        notifications.authorizationStatus { if $0 == .notDetermined { notifications.requestAuthorization { _ in } } }
        activation = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.didBecomeActive), object: nil, queue: nil) { _ in loom_host_redraw() }
        let alerts = incoming.signal() |> mapToQueue { batch -> Signal<([ClientAlert], InAppNotificationSettings), NoError> in
            let found = postbox.transaction { transaction in Self.alerts(batch, own: own, transaction) }
            return combineLatest(found, appNotificationSettings(accountManager: manager) |> take(1))
        }
        disposables.add((locked |> deliverOnMainQueue).start(next: { [weak self] in self?.lock($0) }))
        disposables.add((appNotificationSettings(accountManager: manager) |> deliverOnMainQueue).start(next: { [weak self] in self?.settings = $0 }))
        disposables.add((alerts |> deliverOnMainQueue).start(next: { [weak self] in self?.post($0, $1) }))
        disposables.add(account.stateManager.notificationMessages.start(next: { [weak self] in self?.receive($0) }))
        disposables.add((renderedTotalUnreadCount(accountManager: manager, postbox: postbox) |> deliverOnMainQueue).start(next: { count, _ in Self.badge(count) }))
    }

    deinit {
        opening.dispose()
        reading.dispose()
        disposables.dispose()
        activation.map(NotificationCenter.default.removeObserver)
        Self.forget(account.id)
        if Platform.current.notifications.delegate == nil { Self.badge(0) }
    }

    var isWatched: Bool { !locked && ClientWindow.isWatched }

    func receive(_ batch: Batch) { incoming.putNext(batch) }

    private static func alerts(_ batch: Batch, own: PeerId, _ transaction: Transaction) -> [ClientAlert] {
        let global = transaction.getPreferencesEntry(key: PreferencesKeys.globalNotifications)?.get(GlobalNotificationSettings.self)?.effective ?? .defaultSettings
        return batch.flatMap { messages, _, isUnread, topic in
            messages.compactMap { message in
                ClientAlert(message, isUnread: isUnread, topic: topic, own: own, global: global, peer: transaction.getPeerNotificationSettings(id: message.id.peerId) as? TelegramPeerNotificationSettings)
            }
        }
    }

    private func post(_ alerts: [ClientAlert], _ settings: InAppNotificationSettings) {
        let scene = ClientScene(locked: locked, focused: ClientWindow.isFocused, chat: chat()), now = Int32(Date().timeIntervalSince1970)
        for alert in alerts {
            let key = NotificationKey.message(alert.message.id)
            guard !history.contains(key) else { continue }
            history.record(key)
            guard alert.isWanted(settings, in: scene, now: now) else { continue }
            Platform.current.notifications.post(alert.request(account.id, own: account.peerId, settings: settings, scene: scene, labels: labels), completion: nil)
            alerted.insert(alert.message.id.peerId)
        }
        guard !alerted.isEmpty else { return }
        reading.set(account.postbox.combinedView(keys: [.unreadCounts(items: alerted.map { .peer(id: $0, handleThreads: true) })]).start(next: { [weak self] _ in self?.forgetRead() }))
    }

    private func lock(_ locked: Bool) {
        self.locked = locked
        if locked {
            Self.forget(account.id)
            alerted = []
        }
        deferral.updateLocked(locked)
    }

    private static func badge(_ count: Int32) {
        let application = Platform.current.application, label = count > 0 ? String(count) : nil
        if application.dockBadgeLabel != label { application.dockBadgeLabel = label }
    }

    private static func remove(_ choose: @escaping ([PlatformDeliveredNotification], @escaping ([String]) -> Void) -> Void) {
        let notifications = Platform.current.notifications
        notifications.delivered { choose($0) { if !$0.isEmpty { notifications.removeDelivered(identifiers: $0) } } }
        notifications.pending { choose($0) { if !$0.isEmpty { notifications.removePending(identifiers: $0) } } }
    }

    private static func forget(_ account: AccountRecordId) { remove { $1($0.filter { $0.userInfo["accountId"] as? Int64 == account.int64 }.map(\.identifier)) } }

    private func forgetRead() {
        let postbox = account.postbox, id = account.id
        Self.remove { notifications, done in
            guard !notifications.isEmpty else { return }
            let _ = postbox.transaction { readNotificationIdentifiers(notifications, accountId: id, transaction: $0) }.start(next: done)
        }
    }

    private func route(_ facts: [String: Any], reply: String?) {
        if deferral.deferWhileLocked({ [weak self] in self?.route(facts, reply: reply) }) { return ClientWindow.bringForward() }
        guard facts["accountId"] as? Int64 == account.id.int64, let id = getNotificationMessageId(userInfo: facts, for: "reply") else { return ClientWindow.bringForward() }
        if let reply { return send(reply, to: id) }
        ClientWindow.bringForward()
        opening.set((account.postbox.transaction { $0.getMessage(id) } |> deliverOnMainQueue).start(next: { [open] in open(id.peerId, $0) }))
    }

    private func read(_ index: MessageIndex) {
        let messages = engine.messages, id = index.id
        let _ = account.postbox.transaction { $0.getPeer(id.peerId)?.isForum == true ? $0.getMessage(id)?.threadId : nil }.start(next: { topic in
            guard let topic else { return _ = messages.applyMaxReadIndexInteractively(index: index).start() }
            _ = messages.markForumThreadAsRead(peerId: id.peerId, threadId: topic).start()
        })
    }

    private func send(_ text: String, to id: MessageId) {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let account = account
        let _ = (account.postbox.transaction { notificationReplyDestination(for: id, peer: $0.getPeer(id.peerId), threadId: $0.getMessage(id)?.threadId) } |> mapToSignal { place in
            enqueueMessages(account: account, peerId: id.peerId, messages: [.message(text: text, attributes: [], inlineStickers: [:], mediaReference: nil, threadId: place.threadId, replyToMessageId: place.replyTo,
                                                                                    replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])])
        }).start()
    }
}

extension ClientAlerts: PlatformNotificationsDelegate {
    func platformNotificationDelivered(_ notification: PlatformDeliveredNotification) {
        Queue.mainQueue().async { [weak self] in
            guard let self, self.settings.requestUserAttention, !ClientWindow.isFocused else { return }
            Platform.current.application.requestUserAttention(.informational)
        }
    }

    func platformNotification(_ notification: PlatformDeliveredNotification, didReceive response: PlatformNotificationResponse) {
        let facts = notification.userInfo
        Queue.mainQueue().async { [weak self] in
            guard let self else { return }
            switch response {
            case .opened: self.route(facts, reply: nil)
            case let .replied(text): self.route(facts, reply: text)
            case .dismissedWithButton:
                guard !self.locked, let (id, index) = notificationReadTarget(facts), id == self.account.id else { return }
                self.read(index)
            }
        }
    }
}
