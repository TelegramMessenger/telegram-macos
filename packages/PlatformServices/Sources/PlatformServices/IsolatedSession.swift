import Foundation
import TelegramRust

final class IsolatedSession {
    enum Effect {
        case launch(UInt64)
        case send(IsolatedMessage, UInt64)
        case terminate(UInt64)
        case progress(UInt64, Double)
        case message(IsolatedMessage)
        case complete(UInt64, Result<IsolatedMessage, IsolatedServiceError>)
        case lost(UInt64)

        var isForConnection: Bool {
            switch self {
            case .launch, .send, .terminate: return true
            case .progress, .message, .complete, .lost: return false
            }
        }
    }

    struct Candidate {
        let generation: UInt64
        let frameID: UInt64
        let requestID: UInt64
        let operation: IsolatedOperation
        let request: IsolatedMessage
        let reply: IsolatedMessage
    }

    private enum Step: UInt64 {
        case tick, submit, refuse, post, refuseMessage, cancel, lease, release, giveUp, endIfIdle, arrive, violate, settle, blame, disconnect, invalidate
    }

    private static let failures: [IsolatedServiceError] = [
        .unavailable, .unsupportedOperation, .invalidRequest, .overloaded, .cancelled,
        .deadlineExceeded, .timeLimitExceeded, .connectionLost, .crashed, .invalidReply
    ]
    private let session: UInt64
    private let messages: IsolatedMessageLimits?
    private var state = TelegramIsolatedState()
    private var records: [TelegramIsolatedEffect] = []
    private var requests: [UInt64: (operation: IsolatedOperation, message: IsolatedMessage)] = [:]
    private var posts: [IsolatedMessage] = []
    private var arrived: [IsolatedMessage] = []
    private var violations: [IsolatedFrameError] = []
    private var decoder = IsolatedFrameDecoder()
    private var decoding: UInt64 = 0

    init(limits: IsolatedLimits, concurrency: Int = 1, waiting: Int = 0, messages: IsolatedMessageLimits? = nil) {
        var input = TelegramIsolatedLimits(
            maximum_requests: UInt64(limits.maximumRequests), maximum_bytes: UInt64(limits.maximumBytes),
            maximum_failed_starts: UInt64(limits.maximumFailedStarts), maximum_losses_per_minute: UInt64(limits.maximumLossesPerMinute),
            user_requests_ahead_of_background: UInt64(limits.userRequestsAheadOfBackground), refuses_paused_requests: limits.refusesPausedRequests ? 1 : 0,
            request_lifetime: limits.requestLifetime, startup_time: limits.startupTime, cancellation_grace: limits.cancellationGrace,
            relaunch_delay: limits.relaunchDelay, maximum_relaunch_delay: limits.maximumRelaunchDelay, failed_start_delay: limits.failedStartDelay,
            idle_time: limits.idleTime, concurrency: UInt64(concurrency), waiting: UInt64(waiting), maximum_message_bytes: UInt64(messages?.maximumBytes ?? 0))
        let made = telegram_isolated_session_open(0, &input, MemoryLayout<TelegramIsolatedLimits>.size)
        precondition(made.state == TELEGRAM_RUST_DONE)
        session = made.id
        self.messages = messages
    }

    deinit { _ = loom_bridge_free(session) }

    var generation: UInt64 { state.generation }
    var isReady: Bool { state.flags & 2 != 0 }
    var usage: (requests: Int, bytes: Int) { (Int(state.requests), Int(state.bytes)) }
    var nextWake: TimeInterval? { state.flags & 4 != 0 ? state.wake : nil }

    func takeEffects() -> [Effect] {
        let count = Int(state.effects)
        guard count > 0 else { return [] }
        var none: UInt8 = 0
        while records.count < count { records.append(TelegramIsolatedEffect()) }
        let status = telegram_isolated_session_effects(session, &none, 0, &records, count * MemoryLayout<TelegramIsolatedEffect>.stride)
        precondition(status == TELEGRAM_RUST_DONE)
        state.effects = 0
        defer { violations = [] }
        return (0..<count).compactMap { effect(records[$0]) }
    }

    func refuse(_ error: IsolatedServiceError) -> UInt64 {
        ask(.refuse) { $0.detail = UInt64(Self.failures.firstIndex(of: error) ?? 0) }
    }

    func submit(_ operation: IsolatedOperation, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority = .user,
                now: TimeInterval) -> UInt64 {
        let id = ask(.submit, now) {
            $0.operation = UInt64(operation.id.rawValue)
            $0.bytes = UInt64(message.data.count)
            $0.maximum_reply_bytes = UInt64(operation.maximumReplyBytes)
            $0.timeout = timeout
            $0.time_limit = operation.timeLimit
            $0.lane = UInt64(operation.lane ?? 0)
            $0.flags = (operation.reportsProgress ? 1 : 0) | (priority == .background ? 2 : 0) | (operation.lane == nil ? 0 : 4)
        }
        requests[id] = (operation, message)
        return id
    }

    func post(_ message: IsolatedMessage, under lease: UInt64, now: TimeInterval) {
        let isKept = ask(.post, id: lease, flag: messages?.accepts(message, fromHelper: false) == true, now) { $0.bytes = UInt64(message.data.count) }
        if isKept != 0 { posts.append(message) }
    }

    func refuseMessage(now: TimeInterval) { ask(.refuseMessage, now) }
    func cancel(_ id: UInt64, onlyWaiting: Bool = false, now: TimeInterval) { ask(.cancel, id: id, flag: onlyWaiting, now) }
    func lease(now: TimeInterval) -> UInt64 { ask(.lease, now) }
    func release(_ lease: UInt64, now: TimeInterval) { ask(.release, id: lease, now) }
    func giveUp(under lease: UInt64, now: TimeInterval) { ask(.giveUp, id: lease, now) }
    func endIfIdle(now: TimeInterval) { ask(.endIfIdle, now) }
    func tick(now: TimeInterval) { ask(.tick, now) }
    func invalidate() { ask(.invalidate) }

    func receive(_ message: IsolatedMessage, generation: UInt64, now: TimeInterval) {
        tick(now: now)
        guard isLive(generation) else { return }
        if decoding != generation { (decoder, decoding) = (IsolatedFrameDecoder(), generation) }
        decoder.append(message)
    }

    func nextCandidate(generation: UInt64, now: TimeInterval) -> Candidate? {
        while isLive(generation), decoding == generation {
            do {
                guard let frame = try decoder.next(admit: admit) else { return nil }
                let header = frame.header
                if header.kind == .message {
                    guard messages?.accepts(frame.message, fromHelper: true) == true else { throw IsolatedFrameError.unexpectedFrame }
                    arrived.append(frame.message)
                }
                let id = ask(.arrive, id: header.requestID, now) {
                    $0.kind = UInt64(header.kind.rawValue)
                    $0.detail = UInt64(header.detail)
                }
                if let request = requests[id] {
                    return Candidate(generation: generation, frameID: header.requestID, requestID: id, operation: request.operation,
                                     request: request.message, reply: frame.message)
                }
            } catch {
                violations.append(error as? IsolatedFrameError ?? .invalidHeader)
                ask(.violate, now) { $0.detail = UInt64(violations.count - 1) }
            }
        }
        return nil
    }

    func settle(_ candidate: Candidate, isValid: Bool, now: TimeInterval) {
        let mayHavePendingSend = state.effects != 0
        let isAnswered = ask(.settle, id: candidate.frameID, flag: isValid, now) { $0.generation = candidate.generation }
        guard isAnswered != 0 else { return }
        if !mayHavePendingSend { requests[candidate.requestID] = nil }
        arrived.append(candidate.reply)
    }

    func disconnect(generation: UInt64, culprits: Set<UInt64> = [], now: TimeInterval) {
        for culprit in culprits { ask(.blame, id: culprit) }
        ask(.disconnect, now) { $0.generation = generation }
    }

    private func isLive(_ generation: UInt64) -> Bool { state.flags & 1 != 0 && generation == state.generation }

    @discardableResult
    private func ask(_ step: Step, id: UInt64 = 0, flag: Bool = false, _ now: TimeInterval = 0, _ change: (inout TelegramIsolatedCall) -> Void = { _ in }) -> UInt64 {
        var call = TelegramIsolatedCall()
        (call.step, call.id, call.flags, call.now) = (step.rawValue, id, flag ? 1 : 0, now)
        change(&call)
        let status = telegram_isolated_session_step(session, &call, MemoryLayout<TelegramIsolatedCall>.size, &state, MemoryLayout<TelegramIsolatedState>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        return state.result
    }

    private func admit(_ header: IsolatedFrame.Header) throws {
        var call = TelegramIsolatedCall()
        (call.id, call.generation, call.kind) = (header.requestID, header.generation, UInt64(header.kind.rawValue))
        (call.operation, call.detail, call.bytes) = (UInt64(header.operation.rawValue), UInt64(header.detail), UInt64(header.payloadBytes))
        var refusal: UInt64 = 0
        let status = telegram_isolated_session_admit(session, &call, MemoryLayout<TelegramIsolatedCall>.size, &refusal, MemoryLayout<UInt64>.size)
        precondition(status == TELEGRAM_RUST_DONE)
        if refusal != 0 { throw refusal == 1 ? IsolatedFrameError.excessLength : .unexpectedFrame }
    }

    private func effect(_ record: TelegramIsolatedEffect) -> Effect? {
        switch record.kind {
        case 0: return .launch(record.generation)
        case 1: return IsolatedFrame.Kind(rawValue: UInt8(record.code)).map { .send(frame($0, record), record.generation) }
        case 2:
            if decoding == record.generation { (decoder, decoding) = (IsolatedFrameDecoder(), 0) }
            return .terminate(record.generation)
        case 3: return .progress(record.id, Double(record.detail) / Double(IsolatedFrame.progressScale))
        case 4: return .message(arrived.removeFirst())
        case 5, 6:
            requests[record.id] = nil
            return .complete(record.id, record.kind == 5 ? .success(arrived.removeFirst()) : .failure(failure(Int(record.code), record.detail)))
        case 7: return .lost(record.id)
        default:
            posts.removeFirst(Int(record.id))
            return nil
        }
    }

    private func frame(_ kind: IsolatedFrame.Kind, _ record: TelegramIsolatedEffect) -> IsolatedMessage {
        let message = kind == .message ? posts.removeFirst() : requests[record.id]?.message ?? IsolatedMessage(Data())
        let header = IsolatedFrame.Header(kind: kind, generation: record.generation, requestID: record.request,
                                          operation: IsolatedOperationID(rawValue: UInt32(record.operation)), detail: UInt32(record.detail))
        return IsolatedMessage(IsolatedFrame(header, payload: message.data).encoded, attachments: message.attachments)
    }

    private func failure(_ code: Int, _ detail: UInt64) -> IsolatedServiceError {
        if code < Self.failures.count { return Self.failures[code] }
        if code == Self.failures.count { return .protocolViolation(violations[Int(detail)]) }
        return .rejected(IsolatedFailureCode(rawValue: UInt32(detail)) ?? .internalError)
    }
}
