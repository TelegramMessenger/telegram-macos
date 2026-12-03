import Foundation
import LoomCore

public enum TelegramReadDelivery: String, Equatable {
    case live
    case progressive
    case once
    case sync
}

public enum TelegramReadInvocationKind: String, Equatable {
    case source
    case async
}

public struct TelegramReadPermission: RawRepresentable, Hashable {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }
}

public protocol TelegramReadBackend: AnyObject {
    func start(_ source: TelegramReadSource, arguments: TelegramReadArguments,
               emit: @escaping (Value) -> Void, complete: @escaping () -> Void) -> () -> Void
}

public struct TelegramReadLimits {
    public let concurrent: Int
    public let burst: Int
    public let startsPerSecond: Double
    public let updateBurst: Int
    public let updatesPerSecond: Double
    public let maxPayloadBytes: Int?
    public let maxRetainedBytes: Int?

    public init(concurrent: Int = 12, burst: Int = 24, startsPerSecond: Double = 6,
                updateBurst: Int = 16, updatesPerSecond: Double = 30,
                maxPayloadBytes: Int? = nil, maxRetainedBytes: Int? = nil) {
        precondition(concurrent > 0 && burst > 0 && startsPerSecond.isFinite && startsPerSecond > 0
                     && updateBurst > 0 && updatesPerSecond.isFinite && updatesPerSecond > 0)
        self.concurrent = concurrent
        self.burst = burst
        self.startsPerSecond = startsPerSecond
        self.updateBurst = updateBurst
        self.updatesPerSecond = updatesPerSecond
        self.maxPayloadBytes = maxPayloadBytes
        self.maxRetainedBytes = maxRetainedBytes
    }
}

extension TelegramReadSource {
    public var isLive: Bool { delivery == .live }
    public var once: Bool { delivery == .once || delivery == .sync }
    public var supportsAsync: Bool { delivery != .live }
    public var isEventStream: Bool { TelegramEventKind(source: self) != nil }
    public var preferredInvocationKind: TelegramReadInvocationKind {
        supportsAsync ? .async : .source
    }
}

public enum TelegramReadLibrary {
    public static let declaration: LoomLibrary = {
        let readFunctions = TelegramReadSource.allCases.map { source in
            LoomFunction(source.rawValue, source.parameters.map(\.name),
                         parameterTypes: source.parameters.map(\.displayType),
                         optional: source.parameters.reversed().prefix(while: \.omittable).count,
                         kind: .source, access: .user,
                         returnType: source.returnTypeName,
                         permission: source.permission.rawValue,
                         example: source.exampleSnippet,
                         summary: source.summary)
        }
        let asyncReadFunctions = TelegramReadSource.allCases.filter(\.supportsAsync).map { source in
            LoomFunction(source.rawValue, source.parameters.map(\.name),
                         parameterTypes: source.parameters.map(\.displayType),
                         optional: source.parameters.reversed().prefix(while: \.omittable).count,
                         kind: .async, access: .user,
                         returnType: source.returnTypeName,
                         permission: source.permission.rawValue,
                         example: source.asyncExampleSnippet,
                         summary: source.summary)
        }
        let writeFunctions = TelegramWriteOperation.allCases.map { op in
            LoomFunction(op.rawValue, op.parameters.map(\.name),
                         parameterTypes: op.parameters.map(\.displayType),
                         optional: op.parameters.reversed().prefix(while: \.omittable).count,
                         kind: .async, access: .user, returnType: "TelegramWriteResult",
                         permission: op == .undo ? nil : op.permission.rawValue, summary: op.summary)
        }
        return LoomLibrary(
            name: "telegram",
            summary: "TelegramEngine reads, live event streams, power queries, and app-confirmed writes.",
            functions: readFunctions + asyncReadFunctions + writeFunctions
        )
    }()

    public static var allPermissions: Set<String> {
        Set(TelegramReadSource.allCases.map { $0.permission.rawValue })
            .union(TelegramWritePermission.all.map(\.rawValue))
    }

    public static func requiredPermission(forFunction name: String) -> String? {
        if let read = TelegramReadSource(rawValue: name) {
            return read.permission.rawValue
        }
        if let write = TelegramWriteOperation(rawValue: name), write != .undo {
            return write.permission.rawValue
        }
        return nil
    }

    public static func isFunctionAuthorized(_ name: String, grants: Set<String>) -> Bool {
        if let read = TelegramReadSource(rawValue: name) {
            return grants.contains(read.permission.rawValue)
        }
        if let write = TelegramWriteOperation(rawValue: name) {
            if write == .undo {
                return TelegramWritePermission.all.contains { grants.contains($0.rawValue) }
            }
            let perms = Set(grants.map(TelegramReadPermission.init(rawValue:)))
            return write.isAuthorized(by: perms)
        }
        return false
    }

    public static var liveSources: [TelegramReadSource] {
        TelegramReadSource.allCases.filter(\.isLive)
    }

    public static var asyncEligibleSources: [TelegramReadSource] {
        TelegramReadSource.allCases.filter(\.supportsAsync)
    }

    public static func make(backend: any TelegramReadBackend, grants: Set<TelegramReadPermission> = [],
                            limits: TelegramReadLimits = TelegramReadLimits()) -> LoomLibraries {
        make(backend: backend, grants: grants, limits: limits, now: { ProcessInfo.processInfo.systemUptime })
    }

    static func make(backend: any TelegramReadBackend, grants: Set<TelegramReadPermission>, limits: TelegramReadLimits,
                     now: @escaping () -> TimeInterval) -> LoomLibraries {
        make(
            backend: backend,
            writeBackend: nil,
            confirmer: nil,
            eventBus: nil,
            sharedHub: nil,
            memoryTracker: nil,
            journal: TelegramWriteJournal(),
            pluginId: "app.document",
            pluginName: "Loom Document",
            isBackground: false,
            visibility: { TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) },
            grants: grants,
            limits: limits,
            eventLimits: TelegramEventLimits.appDefault,
            writeLimits: TelegramWriteLimits(),
            now: now
        )
    }

    public static func make(
        backend: any TelegramReadBackend,
        writeBackend: (any TelegramWriteBackend)? = nil,
        confirmer: (any TelegramWriteConfirmer)? = nil,
        eventBus: TelegramEventBus? = nil,
        sharedHub: TelegramSharedSubscriptionHub? = nil,
        memoryTracker: TelegramPluginMemoryTracker? = nil,
        journal: TelegramWriteJournal = TelegramWriteJournal(),
        pluginId: String = "app.document",
        pluginName: String = "Loom Document",
        isBackground: Bool = false,
        visibility: @escaping () -> TelegramReadVisibility = { TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) },
        isPeerVisible: ((TelegramReadPeerID) -> Bool)? = nil,
        scheduledMutePolicy: ((TelegramReadPeerID, TelegramWriteOperation, Int?) -> Bool)? = nil,
        grants: Set<TelegramReadPermission> = [],
        grantsProvider: (() -> Set<TelegramReadPermission>)? = nil,
        writeGrantsProvider: (() -> Set<TelegramReadPermission>)? = nil,
        admitWrite: (() -> Bool)? = nil,
        limits: TelegramReadLimits = TelegramReadLimits(),
        eventLimits: TelegramEventLimits = TelegramEventLimits(),
        writeLimits: TelegramWriteLimits = TelegramWriteLimits(),
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        clockNow: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }
    ) -> LoomLibraries {
        let budget = TelegramReadBudget(limits: limits, now: now)
        let aiLimiter = TelegramReadAIRateLimiter(maxPerMinute: 6, now: now)
        let effectiveTracker: TelegramPluginMemoryTracker? = memoryTracker ?? {
            if let maxPayload = limits.maxPayloadBytes {
                return TelegramPluginMemoryTracker(
                    maxPayloadBytes: maxPayload,
                    maxRetainedBytes: max(maxPayload, limits.maxRetainedBytes ?? maxPayload * 2)
                )
            }
            return nil
        }()
        let writeBroker = TelegramWriteBroker(
            pluginId: pluginId,
            pluginName: pluginName,
            backend: writeBackend,
            confirmer: confirmer,
            journal: journal,
            limits: writeLimits,
            isBackground: isBackground,
            visibility: visibility,
            isPeerVisible: isPeerVisible,
            scheduledMutePolicy: scheduledMutePolicy,
            now: now,
            clockNow: clockNow
        )
        let library = LoomLibraries([declaration])

        func reportReadError(_ call: LoomCall, source: TelegramReadSource, reason: String) {
            let send = { call.send("readError", [.string(source.rawValue), .string(reason)]) }
            if Thread.isMainThread { send() } else { DispatchQueue.main.async(execute: send) }
        }

        for source in TelegramReadSource.allCases {
            library.implementSource(source.rawValue) { values, call, emit in
                let activeGrants = grantsProvider?() ?? grants
                guard call.trust == .app || (call.trust == .user && activeGrants.contains(source.permission)) else {
                    reportReadError(call, source: source, reason: "permissionDenied")
                    return {}
                }
                guard let arguments = TelegramReadArguments(source.parameters, values) else {
                    reportReadError(call, source: source, reason: "invalidArguments")
                    emit(.null)
                    return {}
                }
                if (source == .messagesTranslate || source == .messagesSummarize) && call.trust != .app && !aiLimiter.acquire() {
                    reportReadError(call, source: source, reason: "rateLimited")
                    emit(.null)
                    return {}
                }
                switch budget.acquire() {
                case .acquired:
                    break
                case .concurrentExceeded:
                    reportReadError(call, source: source, reason: "budgetExceeded")
                    emit(.null)
                    return {}
                case .rateLimited:
                    reportReadError(call, source: source, reason: "rateLimited")
                    emit(.null)
                    return {}
                }
                let slotId = UUID()
                let releaseSlot: () -> Void = {
                    effectiveTracker?.release(slotId: slotId)
                    budget.release()
                }
                let paged = source.isPaged
                let guardedEmit: (Value) -> Void = { raw in
                    let value = paged ? TelegramReadPaging.normalized(raw) : raw
                    if let tracker = effectiveTracker,
                       value != .null,
                       value != TelegramReadVisibility.suspended,
                       value != TelegramReadVisibility.invalidated,
                       value != TelegramReadVisibility.cleared,
                       !tracker.admit(slotId: slotId, value: value, operation: source.rawValue) {
                        reportReadError(call, source: source, reason: "memoryCapExceeded")
                        return
                    }
                    emit(value)
                }

                if let eventKind = TelegramEventKind(source: source), let eventBus {
                    let filter = TelegramEventFilter.from(kind: eventKind, arguments: arguments)
                    guard let cancel = eventBus.subscribe(
                        pluginId: pluginId,
                        kind: eventKind,
                        filter: filter,
                        limits: eventLimits,
                        emit: guardedEmit
                    ) else {
                        releaseSlot()
                        reportReadError(call, source: source, reason: "budgetExceeded")
                        emit(.null)
                        return {}
                    }
                    return {
                        cancel()
                        releaseSlot()
                    }
                }

                let read = TelegramReadSubscription(
                    emit: guardedEmit,
                    applyListOps: { field, ops in
                        call.trust == .app && effectiveTracker == nil && call.applyListOps(field: field, ops)
                    },
                    release: releaseSlot,
                    delivery: source.delivery,
                    limits: limits,
                    now: now
                )
                if source.isLive, let sharedHub {
                    let scope = visibility().scopeKey
                    let cancel = sharedHub.subscribe(
                        source: source,
                        rawArgs: arguments.rawValues,
                        arguments: arguments,
                        visibilityScope: scope,
                        backend: backend,
                        onSnapshot: read.publish,
                        onDelta: read.publishDelta,
                        onComplete: read.finish
                    )
                    read.attach(cancel)
                } else if source.isLive, let incremental = backend as? TelegramIncrementalBackend {
                    read.attach(incremental.startIncremental(
                        source,
                        arguments: arguments,
                        emitSnapshot: read.publish,
                        emitDelta: read.publishDelta,
                        complete: read.finish
                    ))
                } else {
                    read.attach(backend.start(source, arguments: arguments, emit: read.publish, complete: read.finish))
                }
                return read.cancel
            }

            if source.supportsAsync {
                library.implementAsync(source.rawValue) { values, call in
                    let activeGrants = grantsProvider?() ?? grants
                    guard call.trust == .app || (call.trust == .user && activeGrants.contains(source.permission)) else {
                        reportReadError(call, source: source, reason: "permissionDenied")
                        call.fail(TelegramAPIError(.permissionDenied, operation: source.rawValue).value)
                        return
                    }
                    guard let arguments = TelegramReadArguments(source.parameters, values) else {
                        reportReadError(call, source: source, reason: "invalidArguments")
                        call.fail(TelegramAPIError(.invalidArguments, operation: source.rawValue).value)
                        return
                    }
                    if visibility().isPrivate {
                        call.fail(TelegramAPIError(.privateSpaceSuspended, operation: source.rawValue).value)
                        return
                    }
                    if (source == .messagesTranslate || source == .messagesSummarize) && call.trust != .app && !aiLimiter.acquire() {
                        reportReadError(call, source: source, reason: "rateLimited")
                        call.fail(TelegramAPIError(.rateLimited, message: "Translation and summarization are limited to 6 requests per minute.", operation: source.rawValue).value)
                        return
                    }
                    switch budget.acquire() {
                    case .acquired:
                        break
                    case .concurrentExceeded:
                        reportReadError(call, source: source, reason: "budgetExceeded")
                        call.fail(TelegramAPIError(.budgetExceeded, operation: source.rawValue).value)
                        return
                    case .rateLimited:
                        reportReadError(call, source: source, reason: "rateLimited")
                        call.fail(TelegramAPIError(.rateLimited, operation: source.rawValue).value)
                        return
                    }
                    let slotId = UUID()
                    let releaseSlot: () -> Void = {
                        effectiveTracker?.release(slotId: slotId)
                        budget.release()
                    }
                    let request = TelegramReadOnceRequest(
                        progressive: source.delivery == .progressive,
                        release: releaseSlot,
                        completion: { raw in
                            guard !call.isCancelled else { return }
                            let value = source.isPaged ? TelegramReadPaging.normalized(raw) : raw
                            if let tracker = effectiveTracker,
                               value != .null,
                               !tracker.admit(slotId: slotId, value: value, operation: source.rawValue) {
                                reportReadError(call, source: source, reason: "memoryCapExceeded")
                                call.fail(TelegramAPIError(.memoryCapExceeded, operation: source.rawValue).value)
                                return
                            }
                            call.reply(value)
                        }
                    )
                    call.onCancel { request.cancel() }
                    request.attach(backend.start(source, arguments: arguments, emit: request.publish, complete: request.finish))
                }
            }
        }

        for op in TelegramWriteOperation.allCases {
            library.implementAsync(op.rawValue) { values, call in
                guard admitWrite?() ?? true else {
                    call.fail(TelegramAPIError(.rateLimited, operation: op.rawValue).value)
                    return
                }
                let activeWriteGrants = writeGrantsProvider?() ?? grantsProvider?() ?? grants
                writeBroker.invoke(op, values: values, trust: call.trust, grants: activeWriteGrants, call: call,
                                   currentGrants: writeGrantsProvider ?? grantsProvider)
            }
        }

        return library
    }

    @discardableResult
    public static func fetchOnce(
        _ source: TelegramReadSource, values: [Value] = [], backend: any TelegramReadBackend,
        trust: LoomTrust = .app, grants: Set<TelegramReadPermission> = [],
        limits: TelegramReadLimits = TelegramReadLimits(), completion: @escaping (Value) -> Void
    ) -> () -> Void {
        fetchOnce(source, values: values, backend: backend, trust: trust, grants: grants,
                  limits: limits, now: { ProcessInfo.processInfo.systemUptime }, completion: completion)
    }

    @discardableResult
    static func fetchOnce(
        _ source: TelegramReadSource, values: [Value], backend: any TelegramReadBackend,
        trust: LoomTrust, grants: Set<TelegramReadPermission>, limits: TelegramReadLimits,
        now: @escaping () -> TimeInterval, completion: @escaping (Value) -> Void
    ) -> () -> Void {
        guard trust == .app || (trust == .user && grants.contains(source.permission)) else {
            completion(.null)
            return {}
        }
        let budget = TelegramReadBudget(limits: limits, now: now)
        guard let arguments = TelegramReadArguments(source.parameters, values), budget.acquire() == .acquired else {
            completion(.null)
            return {}
        }
        let paged = source.isPaged
        let request = TelegramReadOnceRequest(
            progressive: source.delivery == .progressive, release: budget.release,
            completion: { completion(paged ? TelegramReadPaging.normalized($0) : $0) }
        )
        request.attach(backend.start(source, arguments: arguments, emit: request.publish, complete: request.finish))
        return request.cancel
    }

    @available(macOS 10.15, *)
    public static func fetchOnce(
        _ source: TelegramReadSource, values: [Value] = [], backend: any TelegramReadBackend,
        trust: LoomTrust = .app, grants: Set<TelegramReadPermission> = [],
        limits: TelegramReadLimits = TelegramReadLimits()
    ) async -> Value {
        let holder = TelegramReadCancelHolder()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                let cancel = fetchOnce(source, values: values, backend: backend, trust: trust, grants: grants, limits: limits) { value in
                    continuation.resume(returning: value)
                }
                holder.set(cancel)
            }
        } onCancel: {
            holder.cancel()
        }
    }
}

private final class TelegramReadCancelHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    private var cancelAction: (() -> Void)?

    func set(_ cancel: @escaping () -> Void) {
        lock.lock()
        if cancelled {
            lock.unlock()
            cancel()
            return
        }
        cancelAction = cancel
        lock.unlock()
    }

    func cancel() {
        lock.lock()
        cancelled = true
        let action = cancelAction
        cancelAction = nil
        lock.unlock()
        action?()
    }
}

extension TelegramReadSource {
    public var returnTypeName: String? {
        let parts = summary.components(separatedBy: ". ")
        guard parts.count >= 2 else { return nil }
        let candidate = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        return candidate.isEmpty ? nil : candidate
    }

    public var exampleSnippet: String {
        let short = rawValue.split(separator: ".").last.map(String.init) ?? "value"
        let required = parameters.dropLast(parameters.reversed().prefix(while: \.omittable).count)
        let sampleArgs = required.map { param -> String in
            let sample: String
            switch param.kind {
            case .peerId: sample = "\"peer:2:42\""
            case .messageId: sample = "\"message:2:42:0:7\""
            case .mediaId: sample = "\"media:0:3\""
            case .chatFolder, .stickerNamespace, .packNamespace, .stickerScope, .mediaFilter, .searchFilter, .searchScope,
                 .chatFilter, .memberFilter, .callScope, .emojiCategoryKind, .giftFilter, .giftSort,
                 .eventFilter, .callEventScope, .translationTone, .windowDirection, .starsDirection:
                sample = "\"\(param.kind.choices[0])\""
            case .packName: sample = "\"Animals\""
            case .dayDate: sample = "\"2026-01-01\""
            case .cursor: sample = "\"next-page\""
            case .messageCursor: sample = "\"m:2:42:0:7:0\""
            case .chatCursor: sample = "\"c:2:42:-1:0:7:0\""
            case .reactionKey: sample = "\"👍\""
            case .messageLink: sample = "\"https://t.me/example/7\""
            case .bool: sample = "true"
            case .count, .starsCount, .analyticsMaxMessages: sample = "30"
            case .topWordsLimit, .contextWindow, .threadDepth: sample = "5"
            case .integer, .int32, .offset, .tzOffset, .muteDuration: sample = "0"
            case .scheduleTimestamp: sample = "1796000000"
            case .int64: sample = "\"0\""
            case .strings: sample = "[]"
            case .pollOptions: sample = "[\"Yes\", \"No\"]"
            case .int64s: sample = "[]"
            case .peerIds: sample = "[\"peer:2:42\"]"
            case .messageIds, .nonemptyMessageIds: sample = "[\"message:2:42:0:7\"]"
            case .string, .writeText, .draftText, .pollQuestion: sample = "\"Example\""
            }
            return "\(param.name): \(sample)"
        }.joined(separator: ", ")
        return "state \(short) = nil from \(rawValue)(\(sampleArgs))"
    }

    public var asyncExampleSnippet: String {
        let snippet = exampleSnippet
        if let range = snippet.range(of: " from ") {
            let short = rawValue.split(separator: ".").last.map(String.init) ?? "value"
            return "let \(short) = await \(snippet[range.upperBound...])"
        }
        return "let value = await \(rawValue)()"
    }
}

private final class TelegramReadBudget {
    enum AcquireResult: Equatable {
        case acquired
        case concurrentExceeded
        case rateLimited
    }

    private let limits: TelegramReadLimits
    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var credits: Double
    private var last: TimeInterval
    private var active = 0

    init(limits: TelegramReadLimits, now: @escaping () -> TimeInterval) {
        self.limits = limits
        self.now = now
        credits = Double(limits.burst)
        last = now()
    }

    func acquire() -> AcquireResult {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        credits = min(Double(limits.burst), credits + max(0, time - last) * limits.startsPerSecond)
        last = time
        guard active < limits.concurrent else { return .concurrentExceeded }
        guard credits >= 1 else { return .rateLimited }
        active += 1
        credits -= 1
        return .acquired
    }

    func release() {
        lock.lock()
        active -= 1
        lock.unlock()
    }
}

private final class TelegramReadAIRateLimiter {
    private let maxPerMinute: Int
    private let now: () -> TimeInterval
    private let lock = NSLock()
    private var timestamps: [TimeInterval] = []

    init(maxPerMinute: Int, now: @escaping () -> TimeInterval) {
        self.maxPerMinute = max(1, maxPerMinute)
        self.now = now
    }

    func acquire() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let time = now()
        timestamps.removeAll { time - $0 >= 60.0 }
        guard timestamps.count < maxPerMinute else { return false }
        timestamps.append(time)
        return true
    }
}

private final class TelegramReadOnceRequest {
    private let progressive: Bool
    private let lock = NSRecursiveLock()
    private var completion: ((Value) -> Void)?
    private var release: (() -> Void)?
    private var dispose: (() -> Void)?
    private var latest: Value?

    init(progressive: Bool, release: @escaping () -> Void, completion: @escaping (Value) -> Void) {
        self.progressive = progressive
        self.release = release
        self.completion = completion
    }

    func attach(_ dispose: @escaping () -> Void) {
        lock.lock()
        guard release != nil else {
            lock.unlock()
            dispose()
            return
        }
        self.dispose = dispose
        lock.unlock()
    }

    func publish(_ value: Value) {
        lock.lock()
        guard completion != nil else {
            lock.unlock()
            return
        }
        if value == TelegramReadVisibility.suspended || value == TelegramReadVisibility.invalidated ||
            value == TelegramReadVisibility.cleared {
            latest = nil
            lock.unlock()
            return
        }
        latest = value
        if progressive {
            lock.unlock()
            return
        }
        lock.unlock()
        resolve(with: value)
    }

    func finish() {
        lock.lock()
        let value = latest ?? .null
        lock.unlock()
        resolve(with: value)
    }

    func cancel() {
        resolve(with: .null)
    }

    private func resolve(with value: Value) {
        lock.lock()
        let completion = self.completion
        let dispose = self.dispose
        let release = self.release
        self.completion = nil
        self.dispose = nil
        self.release = nil
        self.latest = nil
        lock.unlock()
        release?()
        dispose?()
        completion?(value)
    }
}

private final class TelegramReadSubscription {
    private let delivery: TelegramReadDelivery
    private let once: Bool
    private let limits: TelegramReadLimits
    private let now: () -> TimeInterval
    private let lock = NSRecursiveLock()
    private var emit: ((Value) -> Void)?
    private var applyListOps: ((String?, [LoomListOp]) -> Bool)?
    private var release: (() -> Void)?
    private var dispose: (() -> Void)?
    private var updateCredits: Double
    private var lastUpdateTime: TimeInterval
    private var pendingValue: Value?
    private var pendingWork: DispatchWorkItem?
    private var updateGeneration: UInt64 = 0
    private var hasEmittedSnapshot = false
    private static let throttleQueue = DispatchQueue(label: "org.telegram.loom.telegram-read.throttle", qos: .userInitiated)

    init(emit: @escaping (Value) -> Void, applyListOps: @escaping (String?, [LoomListOp]) -> Bool,
         release: @escaping () -> Void, delivery: TelegramReadDelivery, limits: TelegramReadLimits,
         now: @escaping () -> TimeInterval) {
        self.emit = emit
        self.applyListOps = applyListOps
        self.release = release
        self.delivery = delivery
        self.once = delivery == .once || delivery == .sync
        self.limits = limits
        self.now = now
        self.updateCredits = Double(limits.updateBurst)
        self.lastUpdateTime = now()
    }

    func attach(_ dispose: @escaping () -> Void) {
        lock.lock()
        guard release != nil else {
            lock.unlock()
            dispose()
            return
        }
        self.dispose = dispose
        lock.unlock()
    }

    func publishDelta(_ delta: TelegramListDelta) {
        lock.lock()
        guard let apply = applyListOps, emit != nil else {
            lock.unlock()
            return
        }
        guard hasEmittedSnapshot, pendingWork == nil, !delta.ops.isEmpty else {
            lock.unlock()
            if let fallback = delta.fallbackSnapshot {
                publish(fallback())
            }
            return
        }
        let time = now()
        updateCredits = min(
            Double(limits.updateBurst),
            updateCredits + max(0, time - lastUpdateTime) * limits.updatesPerSecond
        )
        lastUpdateTime = time
        if updateCredits >= 1 {
            updateCredits -= 1
            lock.unlock()
            if !apply(delta.field, delta.ops), let fallback = delta.fallbackSnapshot {
                publish(fallback())
            }
            return
        }
        lock.unlock()
        if let fallback = delta.fallbackSnapshot {
            publish(fallback())
        }
    }

    func publish(_ value: Value) {
        lock.lock()
        guard let emit else {
            lock.unlock()
            return
        }
        let suspended = value == TelegramReadVisibility.suspended
        let invalidated = value == TelegramReadVisibility.invalidated
        let cleared = value == TelegramReadVisibility.cleared
        if suspended || invalidated || cleared {
            discardPending()
            hasEmittedSnapshot = false
        }
        if invalidated {
            lock.unlock()
            return
        }
        if once && !suspended && !cleared {
            self.emit = nil
            hasEmittedSnapshot = true
            emit(value)
            lock.unlock()
            close(emitEmpty: false)
            return
        }
        if delivery == .live && !suspended && !cleared {
            let time = now()
            updateCredits = min(
                Double(limits.updateBurst),
                updateCredits + max(0, time - lastUpdateTime) * limits.updatesPerSecond
            )
            lastUpdateTime = time
            if updateCredits >= 1 && pendingWork == nil {
                updateCredits -= 1
                hasEmittedSnapshot = true
                emit(value)
                lock.unlock()
                return
            }
            pendingValue = value
            if pendingWork == nil {
                let delay = max(0.001, (1.0 - min(updateCredits, 0.999)) / limits.updatesPerSecond)
                updateGeneration &+= 1
                let generation = updateGeneration
                let work = DispatchWorkItem { [weak self] in self?.flushPending(generation: generation) }
                pendingWork = work
                Self.throttleQueue.asyncAfter(deadline: .now() + delay, execute: work)
            }
            lock.unlock()
            return
        }
        if !suspended && !cleared { hasEmittedSnapshot = true }
        emit(cleared ? .null : value)
        lock.unlock()
    }

    func finish() {
        flushPending()
        close(emitEmpty: true)
    }

    func cancel() {
        close(emitEmpty: false)
    }

    private func flushPending(generation: UInt64? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard generation == nil || generation == updateGeneration,
              let emit, let value = pendingValue else { return }
        discardPending()
        let time = now()
        updateCredits = max(
            0,
            min(Double(limits.updateBurst), updateCredits + max(0, time - lastUpdateTime) * limits.updatesPerSecond) - 1
        )
        lastUpdateTime = time
        hasEmittedSnapshot = true
        emit(value)
    }

    private func discardPending() {
        pendingWork?.cancel()
        pendingWork = nil
        pendingValue = nil
    }

    private func close(emitEmpty: Bool) {
        lock.lock()
        discardPending()
        let dispose = self.dispose
        let release = self.release
        let empty = emitEmpty && once ? emit : nil
        self.dispose = nil
        self.release = nil
        emit = nil
        applyListOps = nil
        lock.unlock()
        empty?(.null)
        release?()
        dispose?()
    }
}
