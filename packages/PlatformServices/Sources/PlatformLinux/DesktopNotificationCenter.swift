import Foundation
import PlatformServices

public enum DesktopNotificationSignal {
    case closed(UInt32)
    case invoked(UInt32, action: String)
    case replied(UInt32, text: String)
    case serverChanged
}

public protocol DesktopNotificationBus: AnyObject {
    func observe(_ handler: @escaping (DesktopNotificationSignal) -> Void) -> PlatformObservation
    func capabilities(_ reply: @escaping ([String]?) -> Void)
    func notify(_ call: DesktopNotificationCall, replaces: UInt32, reply: @escaping (UInt32?) -> Void)
    func close(id: UInt32)
}

public enum DesktopNotificationError: Error {
    case unavailable
    case rejected
    case cancelled
}

public final class DesktopNotificationCenter: PlatformNotifications {
    private enum Server {
        case connecting
        case ready(DesktopNotificationCapabilities)
        case unavailable
    }

    private struct Post {
        var request: PlatformNotificationRequest
        let completion: ((Error?) -> Void)?
    }

    public weak var delegate: PlatformNotificationsDelegate?

    private let bus: DesktopNotificationBus
    private let isolate: (@escaping () -> Void) -> Void
    private let deliver: (@escaping () -> Void) -> Void
    private let lock = NSLock()
    private var supported = true
    private var observation: PlatformObservation?
    private var server = Server.connecting
    private var connection = 0
    private var store = DesktopNotificationStore()
    private var replies: [String: PlatformNotificationReplyAction] = [:]
    private var queued: [Post] = []
    private var sent: [UInt64: Post] = [:]
    private var waiting: [(DesktopNotificationCapabilities?) -> Void] = []

    public init(bus: DesktopNotificationBus, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) }) {
        let queue = DispatchQueue(label: "org.telegram.desktop-notifications")
        self.bus = bus
        self.isolate = isolate ?? { queue.async(execute: $0) }
        self.deliver = deliver
        observation = bus.observe { [weak self] signal in self?.run { $0.receive(signal) } }
        run { $0.connect() }
    }

    deinit {
        observation?.cancel()
        waiting.forEach { body in deliver { body(nil) } }
        queued.forEach { finish($0, .cancelled) }
        sent.sorted { $0.key < $1.key }.forEach { finish($0.value, .cancelled) }
    }

    public var isSupported: Bool { lock.withLock { supported } }

    public func setCategories(_ categories: [PlatformNotificationCategory]) {
        run { center in
            center.replies = [:]
            for category in categories { center.replies[category.identifier] = category.reply }
        }
    }

    public func requestAuthorization(_ completion: @escaping (Bool) -> Void) {
        whenConnected { completion($0 != nil) }
    }

    public func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        whenConnected { completion($0 == nil ? .unsupported : .authorized) }
    }

    public func soundsEnabled(_ completion: @escaping (Bool) -> Void) {
        whenConnected { completion($0?.sound == true) }
    }

    public func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        run(ifReleased: { completion?(DesktopNotificationError.cancelled) }) {
            $0.submit(Post(request: request, completion: completion))
        }
    }

    public func delivered(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run(ifReleased: { completion([]) }) { center in
            let delivered = center.store.delivered
            center.deliver { completion(delivered) }
        }
    }

    public func pending(_ completion: @escaping ([PlatformDeliveredNotification]) -> Void) {
        run(ifReleased: { completion([]) }) { center in
            let queued = center.queued.map { PlatformDeliveredNotification(identifier: $0.request.identifier, userInfo: $0.request.userInfo) }
            let pending = center.store.pending + queued
            center.deliver { completion(pending) }
        }
    }

    public func removeDelivered(identifiers: [String]) {
        run { $0.apply($0.store.removeDelivered(identifiers: identifiers)) }
    }

    public func removePending(identifiers: [String]) {
        run { center in
            let removed = center.store.cancelPending(identifiers: identifiers)
            let removedSent = removed.tickets.compactMap { center.sent.removeValue(forKey: $0) }
            let removedQueued = center.queued.filter { identifiers.contains($0.request.identifier) }
            center.queued.removeAll { identifiers.contains($0.request.identifier) }
            for id in removed.banners.values { center.bus.close(id: id) }
            (removedSent + removedQueued).forEach { center.finish($0, .cancelled) }
        }
    }

    private func run(ifReleased fallback: (() -> Void)? = nil, _ body: @escaping (DesktopNotificationCenter) -> Void) {
        isolate { [weak self, deliver] in
            if let self = self { body(self) }
            else if let fallback = fallback { deliver(fallback) }
        }
    }

    private func whenConnected(_ body: @escaping (DesktopNotificationCapabilities?) -> Void) {
        run(ifReleased: { body(nil) }) { center in
            switch center.server {
            case .connecting: center.waiting.append(body)
            case let .ready(capabilities): center.deliver { body(capabilities) }
            case .unavailable: center.deliver { body(nil) }
            }
        }
    }

    private func connect() {
        connection += 1
        let current = connection
        server = .connecting
        bus.capabilities { [weak self] names in
            self?.run { center in
                guard center.connection == current, case .connecting = center.server else { return }
                center.connected(names.map(DesktopNotificationCapabilities.init))
            }
        }
    }

    private func connected(_ capabilities: DesktopNotificationCapabilities?) {
        server = capabilities.map(Server.ready) ?? .unavailable
        lock.withLock { supported = capabilities != nil }
        let (waiting, queued) = (self.waiting, self.queued)
        self.waiting = []
        self.queued = []
        waiting.forEach { body in deliver { body(capabilities) } }
        queued.forEach(submit)
    }

    private func submit(_ post: Post) {
        switch server {
        case .connecting:
            let key = DesktopNotificationStore.Key(post.request)
            let previous = queued.firstIndex { DesktopNotificationStore.Key($0.request) == key }
            queued.append(post)
            if let previous = previous { finish(queued.remove(at: previous), .cancelled) }
        case .unavailable:
            finish(post, .unavailable)
        case let .ready(capabilities):
            let reply = post.request.categoryIdentifier.flatMap { replies[$0] }
            let update = store.post(post.request, call: DesktopNotificationCall(post.request, reply: reply, capabilities: capabilities))
            for case let .notify(ticket, _, _) in update.commands { sent[ticket] = post }
            apply(update)
        }
    }

    private func receive(_ signal: DesktopNotificationSignal) {
        switch signal {
        case let .closed(id):
            store.closed(id: id)
        case let .invoked(id, action):
            apply(store.invoked(id: id, action: action))
        case let .replied(id, text):
            apply(store.replied(id: id, text: text))
        case .serverChanged:
            let unsent = store.serverLost().compactMap { sent.removeValue(forKey: $0) }
            let abandoned = sent.sorted { $0.key < $1.key }.map(\.value)
            sent = [:]
            queued = unsent + queued
            abandoned.forEach { finish($0, .cancelled) }
            connect()
        }
    }

    private func acknowledge(_ ticket: UInt64, id: UInt32?) {
        let id = id ?? 0
        apply(store.acknowledge(ticket: ticket, id: id))
        if let post = sent.removeValue(forKey: ticket) { finish(post, id == 0 ? .rejected : nil) }
    }

    private func apply(_ update: DesktopNotificationStore.Update) {
        for ticket in update.supersededTickets { sent[ticket]?.request.image = nil }
        for event in update.events {
            deliver { [weak self] in
                switch event {
                case let .delivered(notification): self?.delegate?.platformNotificationDelivered(notification)
                case let .response(notification, response): self?.delegate?.platformNotification(notification, didReceive: response)
                }
            }
        }
        for command in update.commands {
            switch command {
            case let .notify(ticket, replaces, call):
                bus.notify(call, replaces: replaces) { [weak self] id in self?.run { $0.acknowledge(ticket, id: id) } }
            case let .close(id):
                bus.close(id: id)
            }
        }
    }

    private func finish(_ post: Post, _ error: DesktopNotificationError?) {
        guard let completion = post.completion else { return }
        deliver { completion(error) }
    }
}
