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
    func isInhibited(_ reply: @escaping (Bool?) -> Void)
}

public extension DesktopNotificationBus {
    func isInhibited(_ reply: @escaping (Bool?) -> Void) { reply(nil) }
}

public enum DesktopNotificationError: Error {
    case unavailable
    case rejected
    case cancelled
}

public final class DesktopNotificationCenter: DesktopNotifications {
    private enum Server {
        case connecting
        case ready(DesktopNotificationCapabilities)
        case unavailable
    }

    private struct Post {
        var request: PlatformNotificationRequest
        let completion: ((Error?) -> Void)?
    }

    private let bus: DesktopNotificationBus
    private let play: (String) -> Void
    private let soundPause: TimeInterval
    private var server = Server.connecting
    private var connection = 0
    private var store = DesktopNotificationStore()
    private var queued: [Post] = []
    private var sent: [UInt64: Post] = [:]
    private var waiting: [(DesktopNotificationCapabilities?) -> Void] = []
    private var lastSound = -TimeInterval.infinity
    private var quitting: NSObjectProtocol?

    public init(bus: DesktopNotificationBus, isolate: ((@escaping () -> Void) -> Void)? = nil,
                deliver: @escaping (@escaping () -> Void) -> Void = { DispatchQueue.main.async(execute: $0) },
                play: @escaping (String) -> Void = DesktopNotificationCenter.playSound, soundPause: TimeInterval = 0.5) {
        self.bus = bus
        self.play = play
        self.soundPause = soundPause
        super.init(label: "org.telegram.desktop-notifications", isolate: isolate, deliver: deliver)
        keep(bus.observe { [weak self] signal in self?.onQueue { $0.receive(signal) } })
        onQueue { $0.connect() }
    }

    deinit {
        quitting.map(NotificationCenter.default.removeObserver)
        waiting.forEach { body in dispatch { body(nil) } }
        queued.forEach { finish($0, .cancelled) }
        sent.sorted { $0.key < $1.key }.forEach { finish($0.value, .cancelled) }
    }

    public override func authorizationStatus(_ completion: @escaping (PlatformNotificationAuthorization) -> Void) {
        whenConnected { completion($0 == nil ? .unsupported : .authorized) }
    }

    public override func post(_ request: PlatformNotificationRequest, completion: ((Error?) -> Void)?) {
        onQueue(ifReleased: { completion?(DesktopNotificationError.cancelled) }) {
            $0.submit(Post(request: request, completion: completion))
        }
    }

    public override func deliveredItems() -> [PlatformDeliveredNotification] { store.delivered }

    public override func pendingItems() -> [PlatformDeliveredNotification] {
        store.pending + queued.map { PlatformDeliveredNotification($0.request) }
    }

    public override func removeDelivered(identifiers: [String]) {
        onQueue { $0.apply($0.store.removeDelivered(identifiers: identifiers)) }
    }

    public override func removePending(identifiers: [String]) {
        onQueue { center in
            let removed = center.store.cancelPending(identifiers: identifiers)
            let removedSent = removed.tickets.compactMap { center.sent.removeValue(forKey: $0) }
            let removedQueued = center.queued.filter { identifiers.contains($0.request.identifier) }
            center.queued.removeAll { identifiers.contains($0.request.identifier) }
            for id in removed.banners.values { center.bus.close(id: id) }
            (removedSent + removedQueued).forEach { center.finish($0, .cancelled) }
        }
    }

    private func whenConnected(_ body: @escaping (DesktopNotificationCapabilities?) -> Void) {
        onQueue(ifReleased: { body(nil) }) { center in
            switch center.server {
            case .connecting: center.waiting.append(body)
            case let .ready(capabilities): center.dispatch { body(capabilities) }
            case .unavailable: center.dispatch { body(nil) }
            }
        }
    }

    private func connect() {
        connection += 1
        let current = connection
        server = .connecting
        bus.capabilities { [weak self] names in
            self?.onQueue { center in
                guard center.connection == current, case .connecting = center.server else { return }
                center.connected(names.map(DesktopNotificationCapabilities.init))
            }
        }
    }

    private func connected(_ capabilities: DesktopNotificationCapabilities?) {
        server = capabilities.map(Server.ready) ?? .unavailable
        setSupported(capabilities != nil)
        let (waiting, queued) = (self.waiting, self.queued)
        self.waiting = []
        self.queued = []
        waiting.forEach { body in dispatch { body(capabilities) } }
        queued.forEach(submit)
    }

    private func submit(_ post: Post) {
        switch server {
        case .connecting:
            let key = DesktopNotifications.Key(post.request)
            let previous = queued.firstIndex { DesktopNotifications.Key($0.request) == key }
            queued.append(post)
            if let previous = previous { finish(queued.remove(at: previous), .cancelled) }
        case .unavailable:
            finish(post, .unavailable)
        case let .ready(capabilities):
            if quitting == nil {
                quitting = NotificationCenter.default.addObserver(forName: Platform.current.application.notification(.willTerminate), object: nil, queue: nil) { [weak self] _ in self?.removeAllBeforeQuitting() }
            }
            let call = DesktopNotificationCall(post.request, reply: replyAction(for: post.request.categoryIdentifier), capabilities: capabilities)
            let update = store.post(post.request, call: call)
            for case let .notify(ticket, _, _) in update.commands { sent[ticket] = post }
            apply(update)
        }
    }

    private func removeAllBeforeQuitting() {
        let removed = DispatchSemaphore(value: 0)
        onQueue(ifReleased: { removed.signal() }) { center in
            center.apply(center.store.removeDelivered(identifiers: center.store.delivered.map(\.identifier)))
            removed.signal()
        }
        _ = removed.wait(timeout: .now() + 1)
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
        guard let post = sent.removeValue(forKey: ticket) else { return }
        if id != 0 { playSound(of: post.request) }
        finish(post, id == 0 ? .rejected : nil)
    }

    private func playSound(of request: PlatformNotificationRequest) {
        guard case let .ready(capabilities) = server, !capabilities.sound, let sound = request.soundName else { return }
        bus.isInhibited { [weak self] isInhibited in
            guard !(isInhibited ?? capabilities.inhibitions) else { return }
            self?.onQueue { center in
                let now = ProcessInfo.processInfo.systemUptime
                guard now - center.lastSound >= center.soundPause else { return }
                center.lastSound = now
                center.dispatch { center.play(sound) }
            }
        }
    }

    public static func playSound(_ sound: String) {
        let sounds = Platform.current.sounds
        if sound.unicodeScalars.first == "/" { sounds.playInterfaceEffect(contentsOf: URL(fileURLWithPath: sound)) }
        else { sounds.sound(named: DesktopNotificationCall.soundName)?.play() }
    }

    private func apply(_ update: DesktopNotificationStore.Update) {
        for ticket in update.supersededTickets { sent[ticket]?.request.image = nil }
        for event in update.events {
            switch event {
            case let .delivered(notification): deliverDelivered(notification)
            case let .response(notification, response): deliverResponse(notification, response)
            }
        }
        for command in update.commands {
            switch command {
            case let .notify(ticket, replaces, call):
                bus.notify(call, replaces: replaces) { [weak self] id in self?.onQueue { $0.acknowledge(ticket, id: id) } }
            case let .close(id):
                bus.close(id: id)
            }
        }
    }

    private func finish(_ post: Post, _ error: DesktopNotificationError?) {
        guard let completion = post.completion else { return }
        dispatch { completion(error) }
    }
}
