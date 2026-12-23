import Foundation
import PlatformServices

package final class WidgetIsolatedClient {
    private static let helperEnded = "the widget engine process ended"
    private static let pause: TimeInterval = 0.01

    private struct Session {
        let receive: (_ session: Int, WidgetEngineCallback) -> Void
        let requests = DispatchQueue(label: "org.telegram.WidgetIsolatedClient.requests", qos: .userInitiated)
        var ledger = WidgetCallbackLedger()
        var isOpen = false
    }

    private let id = Int.random(in: 1 ... .max)
    private let service: () -> IsolatedService
    private let callbacks = DispatchQueue(label: "org.telegram.WidgetIsolatedClient.callbacks", qos: .userInitiated)
    private let lock = NSLock()
    private var sessions: [Int: Session] = [:]
    private var dying: Set<Int> = []
    private var lease: IsolatedLease?
    private var isWaiting = false
    private var hasNews = false

    package init(service: @escaping () -> IsolatedService = { Platform.current.isolatedService(.widgetEngine) }) {
        self.service = service
    }

    deinit {
        for session in sessions.keys { Self.close(session, through: service) }
    }

    package func open(_ role: WidgetRole, receive: @escaping (_ session: Int, WidgetEngineCallback) -> Void) -> Int {
        let session = Int.random(in: 1 ... .max)
        lock.withLock {
            sessions[session] = Session(receive: receive)
            if lease == nil { lease = makeLease() }
        }
        send(.open(role, client: id), to: session)
        return session
    }

    package func send(_ input: WidgetEngineInput, to session: Int) {
        guard let queue = lock.withLock({ sessions[session]?.ledger.accept(input) == true ? sessions[session]?.requests : nil }) else { return }
        queue.async { [self] in submit(.widgetSend, IsolatedWriter.payload([session, input]), of: session, on: queue) { _ in } }
    }

    package func validate(_ request: WidgetValidatorRequest, in session: Int, completion: @escaping (WidgetValidatorReply?) -> Void) {
        guard let queue = lock.withLock({ sessions[session]?.requests }) else { return callbacks.async { completion(nil) } }
        queue.async { [self] in
            let payload = IsolatedWriter.payload([session, request])
            submit(.widgetValidate, payload, of: session, on: queue) { reply in
                completion(reply.flatMap { WidgetIsolatedPayload.validatorReply($0, to: payload) })
            }
        }
    }

    package func close(_ session: Int) { end(session) }

    private func submit(_ operation: IsolatedOperationID, _ payload: Data, of session: Int, on queue: DispatchQueue,
                        completion: @escaping (Data?) -> Void) {
        guard isLive(session) else { return callbacks.async { completion(nil) } }
        queue.suspend()
        Self.transmit(operation, payload, through: service) { [self] result in
            switch result {
            case .success: confirm(session)
            case let .failure(error):
                end(session, reason: error == .invalidRequest ? "invalid widget options" : Self.helperEnded, isHelperGone: error.endsHelper)
            }
            queue.resume()
            callbacks.async { completion(self.isLive(session) ? try? result.get() : nil) }
        }
    }

    private static func transmit(_ operation: IsolatedOperationID, _ payload: Data, through service: @escaping () -> IsolatedService,
                                 completion: @escaping (Result<Data, IsolatedServiceError>) -> Void) {
        service().submit(operation, payload: payload, timeout: WidgetEngineLimits.timeout) { result in
            guard result == .failure(.overloaded) else { return completion(result) }
            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + pause) {
                transmit(operation, payload, through: service, completion: completion)
            }
        }
    }

    private static func close(_ session: Int, through service: @escaping () -> IsolatedService) {
        transmit(.widgetSend, IsolatedWriter.payload([session, WidgetEngineInput.close]), through: service) { _ in }
    }

    private func isLive(_ session: Int) -> Bool { lock.withLock { sessions[session] != nil } }

    private func confirm(_ session: Int) {
        lock.withLock { sessions[session]?.isOpen = true }
        waitForCallbacks()
    }

    private func end(_ session: Int, reason: String? = nil, isHelperGone: Bool = false) {
        let ended = lock.withLock { () -> Session? in
            defer { if sessions.isEmpty { lease = nil } }
            if reason == nil { dying.remove(session) } else if sessions[session] != nil { dying.insert(session) }
            return sessions.removeValue(forKey: session)
        }
        guard let ended else { return }
        if !isHelperGone {
            ended.requests.async { [service] in Self.close(session, through: service) }
        }
        guard let reason else { return }
        callbacks.async { [self] in
            if lock.withLock({ dying.remove(session) }) != nil { ended.receive(session, .died(reason)) }
        }
    }

    private func makeLease() -> IsolatedLease { service().lease { [weak self] in self?.loseSessions(isHelperGone: true) } }

    private func loseSessions(isHelperGone: Bool) {
        let lost = lock.withLock { () -> [Int] in
            let lost = sessions.filter(\.value.isOpen).map(\.key)
            if isHelperGone { lease = lost.count < sessions.count ? makeLease() : nil }
            return lost
        }
        callbacks.async { [self] in lost.forEach { end($0, reason: Self.helperEnded, isHelperGone: isHelperGone) } }
    }

    private func waitForCallbacks() {
        let isNeeded = lock.withLock { () -> Bool in
            guard !isWaiting, sessions.values.contains(where: \.isOpen) else { return false }
            isWaiting = true
            return true
        }
        guard isNeeded else { return }
        service().submit(.widgetEvents, payload: IsolatedWriter.payload([id]), timeout: WidgetEngineLimits.timeout) { [weak self] result in
            guard let self else { return }
            if case let .failure(error) = result, error != .overloaded, !error.endsHelper { loseSessions(isHelperGone: false) }
            callbacks.async { self.finishWaiting(try? result.get()) }
        }
    }

    private func finishWaiting(_ reply: Data?) {
        let hadNews = hasNews
        hasNews = false
        for batch in reply.flatMap(WidgetIsolatedPayload.batches) ?? [] where deliver(batch) { hasNews = true }
        let isUseless = reply == nil || !hasNews && !hadNews
        callbacks.asyncAfter(deadline: .now() + (isUseless ? Self.pause : 0)) { [self] in
            lock.withLock { isWaiting = false }
            waitForCallbacks()
        }
    }

    private func deliver(_ batch: WidgetCallbackBatch) -> Bool {
        guard let isAccepted = lock.withLock({ sessions[batch.session]?.ledger.accept(batch) }) else { return false }
        if !isAccepted { end(batch.session, reason: Self.helperEnded) }
        for callback in batch.callbacks {
            guard let session = lock.withLock({ sessions[batch.session] }) else { break }
            if case let .died(reason) = callback { end(batch.session, reason: reason) } else { session.receive(batch.session, callback) }
        }
        return true
    }
}

private extension IsolatedServiceError {
    var endsHelper: Bool {
        switch self {
        case .connectionLost, .crashed, .timeLimitExceeded, .invalidReply, .protocolViolation, .unavailable: return true
        default: return false
        }
    }
}
