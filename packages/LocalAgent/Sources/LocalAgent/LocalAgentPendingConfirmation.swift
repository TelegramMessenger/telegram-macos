import Foundation

public final class LocalAgentPendingConfirmation {
    public enum Outcome: String, Equatable {
        case approved
        case declined
        case expired
        case deferred
    }

    public enum Source: Equatable {
        case mac
        case bot
    }

    public static let remoteKinds: Set<String> = ["send_message", "send_file"]

    public let id: String
    public let confirmation: LocalAgentConfirmation
    public let expires: Date
    private let lock = NSLock()
    private var settled: (outcome: Outcome, source: Source)?
    private var observers: [(Outcome, Source) -> Void] = []

    public init(_ confirmation: LocalAgentConfirmation, timeout: TimeInterval, now: Date = Date(), id: String = UUID().uuidString) {
        self.id = id
        self.confirmation = confirmation
        self.expires = now.addingTimeInterval(timeout)
    }

    public var kind: String {
        return confirmation.draft?.tool ?? "confirm"
    }

    public var mayAskRemotely: Bool {
        return confirmation.lockdownCategory == nil && !confirmation.handsOff && LocalAgentPendingConfirmation.remoteKinds.contains(kind)
    }

    public var outcome: (outcome: Outcome, source: Source)? {
        lock.lock()
        defer { lock.unlock() }
        return settled
    }

    @discardableResult
    public func settle(_ outcome: Outcome, from source: Source) -> Bool {
        lock.lock()
        guard settled == nil else {
            lock.unlock()
            return false
        }
        settled = (outcome, source)
        let notify = observers
        observers = []
        lock.unlock()
        notify.forEach { $0(outcome, source) }
        return true
    }

    public func observe(_ body: @escaping (Outcome, Source) -> Void) {
        lock.lock()
        if let settled {
            lock.unlock()
            body(settled.outcome, settled.source)
            return
        }
        observers.append(body)
        lock.unlock()
    }
}

public protocol LocalAgentRemoteConfirming {
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String) -> Result<String, LocalAgentError>
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError>
    func resolveRemoteConfirm(id: String, outcome: LocalAgentPendingConfirmation.Outcome) -> Result<Bool, LocalAgentError>
}

public extension LocalAgentRemoteConfirming {
    func remoteConfirm(id: String, kind: String, title: String, text: String, action: String, lifetime: TimeInterval, resume: Bool) -> Result<String, LocalAgentError> {
        return remoteConfirm(id: id, kind: kind, title: title, text: text, action: action)
    }
}

extension LocalAgentClient: LocalAgentRemoteConfirming {}

final class LocalAgentPresentedPrompt {
    private let lock = NSLock()
    private var dismiss: (() -> Void)?
    private var closed = false

    func attach(_ body: @escaping () -> Void) {
        lock.lock()
        guard !closed else {
            lock.unlock()
            body()
            return
        }
        dismiss = body
        lock.unlock()
    }

    func close() {
        lock.lock()
        closed = true
        let body = dismiss
        dismiss = nil
        lock.unlock()
        body?()
    }
}

public enum LocalAgentRemoteConfirmation {
    public static func start(_ pending: LocalAgentPendingConfirmation, client: @escaping () -> LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated)) {
        guard pending.mayAskRemotely else { return }
        ask(pending, client: client, queue: queue, unanswered: {})
        pending.observe { outcome, source in
            guard source == .mac else { return }
            queue.async {
                _ = client().resolveRemoteConfirm(id: pending.id, outcome: outcome)
            }
        }
    }

    public static func prompt(_ pending: LocalAgentPendingConfirmation, client: @escaping () -> LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .userInitiated), main: DispatchQueue = .main, show: @escaping (@escaping (Bool) -> Void) -> () -> Void, completion: @escaping (LocalAgentPendingConfirmation.Outcome) -> Void) {
        let presented = LocalAgentPresentedPrompt()
        pending.observe { outcome, source in
            main.async {
                if source != .mac {
                    presented.close()
                }
                completion(outcome)
            }
        }
        let fallback = {
            guard pending.outcome == nil else { return }
            presented.attach(show { approved in
                pending.settle(approved ? .approved : .declined, from: .mac)
            })
        }
        guard pending.mayAskRemotely else {
            fallback()
            return
        }
        ask(pending, client: client, queue: queue, unanswered: {
            main.async(execute: fallback)
        })
    }

    public static func resume(_ pending: LocalAgentPendingConfirmation, client: @escaping () -> LocalAgentRemoteConfirming = { LocalAgentClient() }, queue: DispatchQueue = DispatchQueue.global(qos: .utility)) {
        guard pending.mayAskRemotely else { return }
        ask(pending, client: client, queue: queue, resume: true, unanswered: {})
        pending.observe { outcome, source in
            guard source == .mac else { return }
            queue.async {
                _ = client().resolveRemoteConfirm(id: pending.id, outcome: outcome)
            }
        }
    }

    static let longLivedThreshold: TimeInterval = 10 * 60

    private static func ask(_ pending: LocalAgentPendingConfirmation, client: @escaping () -> LocalAgentRemoteConfirming, queue: DispatchQueue, resume: Bool = false, now: @escaping () -> Date = Date.init, unanswered: @escaping () -> Void) {
        let confirmation = pending.confirmation
        queue.async {
            var attached = resume
            while pending.outcome == nil {
                let left = pending.expires.timeIntervalSince(now())
                let longLived = left > longLivedThreshold
                let started = now()
                let answer = longLived ? client().remoteConfirm(id: pending.id, kind: pending.kind, title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle, lifetime: left, resume: attached) : client().remoteConfirm(id: pending.id, kind: pending.kind, title: confirmation.title, text: confirmation.text, action: confirmation.actionTitle)
                attached = true
                switch answer {
                case .success("approved"):
                    pending.settle(.approved, from: .bot)
                case .success("declined"):
                    pending.settle(.declined, from: .bot)
                case .success("expired"):
                    if pending.expires <= now().addingTimeInterval(1) || !longLived {
                        pending.settle(.expired, from: .bot)
                    }
                    return
                case .success("waiting") where longLived:
                    if now().timeIntervalSince(started) < 5 {
                        Thread.sleep(forTimeInterval: 5)
                    }
                case .success("mac"):
                    return
                default:
                    unanswered()
                    return
                }
            }
        }
    }
}
