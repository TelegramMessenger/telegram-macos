import Foundation

struct IsolatedSession {
    enum Effect {
        case launch(UInt64)
        case send(IsolatedMessage, UInt64)
        case terminate(UInt64)
        case complete(UInt64, Result<IsolatedMessage, IsolatedServiceError>)
        case lost(UInt64)
    }

    struct Candidate {
        let generation: UInt64
        let requestID: UInt64
        let operation: IsolatedOperation
        let request: IsolatedMessage
        let reply: IsolatedMessage
    }

    private enum Phase {
        case stopped
        case starting(deadline: TimeInterval)
        case ready
    }

    private struct Pending {
        let id: UInt64
        let operation: IsolatedOperation
        let message: IsolatedMessage
        let deadline: TimeInterval
        let priority: IsolatedRequestPriority
    }

    private struct Running {
        let frameID: UInt64
        let request: Pending
        let executionDeadline: TimeInterval
        var graceDeadline: TimeInterval?

        var isDraining: Bool { graceDeadline != nil }
    }

    private static let userShare = 4
    private let limits: IsolatedLimits
    private let concurrency: Int
    private var phase = Phase.stopped
    private var running: [UInt64: Running] = [:]
    private var userStreak = 0
    private var queue: [Pending] = []
    private var decoder = IsolatedFrameDecoder()
    private var effects: [Effect] = []
    private var lastID: UInt64 = 0
    private var lastFrameID: UInt64 = 0
    private var failures = 0
    private var nextLaunch: TimeInterval = 0
    private var recentLosses: [TimeInterval] = []
    private var idleDeadline = TimeInterval.infinity
    private var leases: Set<UInt64> = []
    private(set) var generation: UInt64 = 0

    init(limits: IsolatedLimits, concurrency: Int = 1) {
        self.limits = limits
        self.concurrency = concurrency
    }

    private var active: [Running] { running.values.filter { !$0.isDraining }.sorted { $0.request.id < $1.request.id } }
    private var draining: [Running] { running.values.filter(\.isDraining) }

    var usage: (requests: Int, bytes: Int) {
        let held = queue + active.map(\.request)
        return (held.count, held.reduce(0) { $0 + $1.message.data.count })
    }

    var nextWake: TimeInterval? {
        var times = queue.map(\.deadline)
        switch phase {
        case .stopped: if !queue.isEmpty { times.append(nextLaunch) }
        case let .starting(deadline): times.append(deadline)
        case .ready: if idleDeadline.isFinite { times.append(idleDeadline) }
        }
        let isShared = !active.isEmpty
        for work in running.values {
            times.append(work.executionDeadline)
            if let grace = work.graceDeadline {
                if !isShared { times.append(grace) }
            } else {
                times.append(work.request.deadline)
            }
        }
        return times.min()
    }

    mutating func takeEffects() -> [Effect] {
        defer { effects = [] }
        return effects
    }

    mutating func refuse(_ error: IsolatedServiceError) -> UInt64 {
        lastID += 1
        complete(lastID, .failure(error))
        return lastID
    }

    mutating func submit(_ operation: IsolatedOperation, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority = .user,
                         now: TimeInterval) -> UInt64 {
        expire(now)
        defer { pump(now) }
        guard timeout > 0 else { return refuse(.deadlineExceeded) }
        let used = usage
        let keepsUserShare = priority == .background && used.requests > 0
        let requests = limits.maximumRequests - (keepsUserShare ? limits.maximumRequests / Self.userShare : 0)
        let bytes = limits.maximumBytes - (keepsUserShare ? limits.maximumBytes / Self.userShare : 0)
        guard used.requests < requests, message.data.count <= bytes - used.bytes else { return refuse(.overloaded) }
        lastID += 1
        queue.append(Pending(id: lastID, operation: operation, message: message, deadline: now + min(timeout, limits.requestLifetime),
                             priority: priority))
        return lastID
    }

    mutating func cancel(_ id: UInt64, onlyWaiting: Bool = false, now: TimeInterval) {
        expire(now)
        if let index = queue.firstIndex(where: { $0.id == id }) {
            queue.remove(at: index)
            complete(id, .failure(.cancelled))
        } else if !onlyWaiting, let work = active.first(where: { $0.request.id == id }) {
            abandon(work, .cancelled, now)
        }
        pump(now)
    }

    mutating func lease(now: TimeInterval) -> UInt64 {
        expire(now)
        lastID += 1
        leases.insert(lastID)
        idleDeadline = .infinity
        return lastID
    }

    mutating func release(_ lease: UInt64, now: TimeInterval) {
        expire(now)
        leases.remove(lease)
        pump(now)
    }

    mutating func tick(now: TimeInterval) {
        expire(now)
        pump(now)
    }

    mutating func receive(_ message: IsolatedMessage, generation: UInt64, now: TimeInterval) {
        expire(now)
        if isLive(generation) { decoder.append(message) }
        pump(now)
    }

    mutating func nextCandidate(generation: UInt64, now: TimeInterval) -> Candidate? {
        while isLive(generation) {
            let running = self.running
            var isStarting = false
            if case .starting = phase { isStarting = true }
            do {
                let next = try decoder.next { header in
                    guard header.generation == generation else { throw IsolatedFrameError.unexpectedFrame }
                    if header.kind == .ready, isStarting { return }
                    guard header.kind == .reply || header.kind == .failure, let expected = running[header.requestID]?.request,
                          header.operation == expected.operation.id else { throw IsolatedFrameError.unexpectedFrame }
                    guard header.payloadBytes <= expected.operation.maximumReplyBytes else { throw IsolatedFrameError.excessLength }
                }
                guard let frame = next else { return nil }
                if isStarting {
                    phase = .ready
                } else if let work = running[frame.header.requestID], !work.isDraining {
                    guard let code = IsolatedFailureCode(rawValue: frame.header.detail) else {
                        return Candidate(generation: generation, requestID: work.frameID, operation: work.request.operation,
                                         request: work.request.message, reply: frame.message)
                    }
                    finish(work, .failure(.rejected(code)))
                } else {
                    self.running[frame.header.requestID] = nil
                }
            } catch {
                lose(.protocolViolation(error as? IsolatedFrameError ?? .invalidHeader), generation: generation, now: now)
            }
            pump(now)
        }
        return nil
    }

    mutating func settle(_ candidate: Candidate, isValid: Bool, now: TimeInterval) {
        expire(now)
        if isLive(candidate.generation), let work = running[candidate.requestID] {
            if !isValid {
                lose(.invalidReply, blaming: [candidate.requestID], generation: candidate.generation, now: now)
            } else if work.isDraining {
                running[candidate.requestID] = nil
            } else {
                finish(work, .success(candidate.reply))
            }
        }
        pump(now)
    }

    mutating func disconnect(generation: UInt64, culprits: Set<UInt64> = [], now: TimeInterval) {
        expire(now)
        lose(.crashed, blaming: culprits, generation: generation, now: now)
        pump(now)
    }

    mutating func invalidate() {
        for work in active { complete(work.request.id, .failure(.unavailable)) }
        failQueue()
        stop()
    }

    private func isLive(_ generation: UInt64) -> Bool {
        if case .stopped = phase { return false }
        return generation == self.generation
    }

    private mutating func complete(_ id: UInt64, _ result: Result<IsolatedMessage, IsolatedServiceError>) {
        effects.append(.complete(id, result))
    }

    private mutating func finish(_ work: Running, _ result: Result<IsolatedMessage, IsolatedServiceError>) {
        running[work.frameID] = nil
        failures = 0
        complete(work.request.id, result)
    }

    private mutating func failQueue() {
        for request in queue { complete(request.id, .failure(.unavailable)) }
        queue = []
    }

    private mutating func abandon(_ work: Running, _ error: IsolatedServiceError, _ now: TimeInterval) {
        running[work.frameID]?.graceDeadline = now + limits.cancellationGrace
        complete(work.request.id, .failure(error))
        send(IsolatedFrame.Header(kind: .cancel, generation: generation, requestID: work.frameID, operation: work.request.operation.id))
    }

    private mutating func lose(_ error: IsolatedServiceError, blaming culprits: Set<UInt64>? = nil, generation: UInt64, now: TimeInterval) {
        guard isLive(generation) else { return }
        for work in active {
            complete(work.request.id, .failure(culprits?.contains(work.frameID) ?? true ? error : .connectionLost))
        }
        if case .starting = phase { failQueue() }
        delayLaunch(now)
        stop()
    }

    private mutating func delayLaunch(_ now: TimeInterval) {
        failures = min(failures + 1, 16)
        let delay = failures == 1 ? 0 : limits.relaunchDelay * Double(1 << (failures - 2))
        nextLaunch = now + min(delay, limits.maximumRelaunchDelay)
        guard limits.maximumLossesPerMinute < .max else { return }
        recentLosses = recentLosses.filter { $0 > now - 60 } + [now]
        if recentLosses.count >= limits.maximumLossesPerMinute { nextLaunch = max(nextLaunch, recentLosses[0] + 60) }
    }

    private mutating func stop() {
        for lease in leases.sorted() { effects.append(.lost(lease)) }
        leases = []
        if case .stopped = phase { return }
        phase = .stopped
        running = [:]
        idleDeadline = .infinity
        decoder = IsolatedFrameDecoder()
        effects.append(.terminate(generation))
    }

    private mutating func expire(_ now: TimeInterval) {
        for request in queue where request.deadline <= now { complete(request.id, .failure(.deadlineExceeded)) }
        queue.removeAll { $0.deadline <= now }
        if case let .starting(deadline) = phase, deadline <= now { lose(.unavailable, generation: generation, now: now) }
        if idleDeadline <= now { stop() }
        for work in active where work.request.deadline <= now && work.executionDeadline > now { abandon(work, .deadlineExceeded, now) }
        let overdue = Set(running.values.filter { $0.executionDeadline <= now }.map(\.frameID))
        if !overdue.isEmpty, !active.isEmpty {
            lose(.timeLimitExceeded, blaming: overdue, generation: generation, now: now)
        }
        if active.isEmpty, draining.contains(where: { min($0.executionDeadline, $0.graceDeadline ?? .infinity) <= now }) { stop() }
    }

    private mutating func pump(_ now: TimeInterval) {
        guard !queue.isEmpty else {
            if case .ready = phase, running.isEmpty, leases.isEmpty, idleDeadline == .infinity { idleDeadline = now + limits.idleTime }
            return
        }
        idleDeadline = .infinity
        switch phase {
        case .starting: return
        case .stopped:
            guard nextLaunch <= now else { return }
            generation += 1
            phase = .starting(deadline: now + limits.startupTime)
            effects.append(.launch(generation))
            send(IsolatedFrame.Header(kind: .start, generation: generation))
        case .ready:
            while let request = takeNext(now) {
                lastFrameID += 1
                running[lastFrameID] = Running(frameID: lastFrameID, request: request, executionDeadline: now + request.operation.timeLimit)
                let allowed = min(request.operation.timeLimit, request.deadline - now)
                send(IsolatedFrame.Header(kind: .request, generation: generation, requestID: lastFrameID, operation: request.operation.id,
                                          detail: IsolatedFrame.milliseconds(allowed)), message: request.message)
            }
        }
    }

    private mutating func takeNext(_ now: TimeInterval) -> Pending? {
        guard running.count < concurrency, !draining.contains(where: { $0.graceDeadline ?? .infinity <= now }) else { return nil }
        let backgroundSlots = max(1, concurrency - 1) - running.values.filter { $0.request.priority == .background }.count
        let user = queue.firstIndex { $0.priority == .user }
        let background = backgroundSlots > 0 ? queue.firstIndex { $0.priority == .background } : nil
        let isBackgroundTurn = user == nil || (background != nil && userStreak >= limits.userRequestsAheadOfBackground)
        guard let index = isBackgroundTurn ? background : user else { return nil }
        userStreak = isBackgroundTurn || background == nil ? 0 : userStreak + 1
        return queue.remove(at: index)
    }

    private mutating func send(_ header: IsolatedFrame.Header, message: IsolatedMessage = IsolatedMessage(Data())) {
        effects.append(.send(IsolatedMessage(IsolatedFrame(header, payload: message.data).encoded, attachments: message.attachments), generation))
    }
}
