import Foundation
import LoomCore

public enum TelegramWritePermission {
    public static let messagesWrite = TelegramReadPermission(rawValue: "messages.write")
    public static let chatsWrite = TelegramReadPermission(rawValue: "chats.write")
    public static let draftsWrite = TelegramReadPermission(rawValue: "drafts.write")
    public static let messagesMarkRead = TelegramReadPermission(rawValue: "messages.markRead")
    public static let chatsMute = TelegramReadPermission(rawValue: "chats.mute")
    public static let chatsMuteScheduled = TelegramReadPermission(rawValue: "chats.mute.scheduled")
    public static let contactsWrite = TelegramReadPermission(rawValue: "contacts.write")
    public static let all: Set<TelegramReadPermission> = [
        messagesWrite, chatsWrite, draftsWrite, messagesMarkRead, chatsMute, chatsMuteScheduled, contactsWrite,
    ]
}

public enum TelegramWriteAdminRight: String, Equatable {
    case pinMessages
    case changeInfo
    case manageTopics
}

public struct TelegramWritePreviewSlot: Equatable {
    public let label: String
    public let parameter: Int?
    public let value: String?

    init(label: String, parameter: Int) {
        self.label = label
        self.parameter = parameter
        self.value = nil
    }

    init(label: String, value: String) {
        self.label = label
        self.parameter = nil
        self.value = value
    }
}

public extension TelegramWriteOperation {
    func isAuthorized(by grants: Set<TelegramReadPermission>) -> Bool {
        !acceptedPermissions.isDisjoint(with: grants)
    }

    func effectivePermission(from grants: Set<TelegramReadPermission>) -> TelegramReadPermission {
        switch self {
        case .mute, .unmute:
            if grants.contains(TelegramWritePermission.chatsMute) { return TelegramWritePermission.chatsMute }
            if grants.contains(TelegramWritePermission.chatsMuteScheduled) && !grants.contains(TelegramWritePermission.chatsWrite) {
                return TelegramWritePermission.chatsMuteScheduled
            }
            return TelegramWritePermission.chatsWrite
        default:
            let narrower = acceptedPermissions.subtracting([permission]).sorted { $0.rawValue < $1.rawValue }
            return narrower.first { grants.contains($0) } ?? permission
        }
    }

    var requiresAdmin: Bool {
        adminRight != nil
    }
}

public enum TelegramWriteUndoPayload {
    public static func make(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, previous: Value) -> Value {
        .record([
            "operation": .string(operation.rawValue),
            "arguments": .list(arguments.rawValues),
            "previous": previous,
        ])
    }

    public static func restore(_ operation: TelegramWriteOperation, from payload: Value) -> (arguments: TelegramReadArguments, previous: Value)? {
        guard case let .record(fields) = payload,
              fields["operation"] == .string(operation.rawValue),
              case let .list(values)? = fields["arguments"],
              let arguments = TelegramReadArguments(operation.parameters, values) else { return nil }
        return (arguments, fields["previous"] ?? .null)
    }

    public static func result(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, extra: [String: Value]) -> Value {
        var fields: [String: Value] = [:]
        for (index, parameter) in operation.parameters.enumerated() where index < arguments.rawValues.count {
            fields[parameter.name] = arguments.rawValues[index]
        }
        for (key, value) in extra {
            fields[key] = value
        }
        return .record(fields)
    }
}

public struct TelegramWritePreviewField: Equatable {
    public let label: String
    public let value: String

    public init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

public struct TelegramWriteProposal: Equatable {
    public let id: UUID
    public let digest: String
    public let pluginId: String
    public let pluginName: String
    public let operation: TelegramWriteOperation
    public let permission: TelegramReadPermission
    public let title: String
    public let targetPeerId: String?
    public let targetTitle: String
    public let exactPreviewText: String?
    public let fields: [TelegramWritePreviewField]
    public let isDestructive: Bool
    public let isUndoable: Bool
    public let createdAt: TimeInterval

    public init(
        id: UUID = UUID(),
        pluginId: String,
        pluginName: String,
        operation: TelegramWriteOperation,
        permission: TelegramReadPermission,
        title: String,
        targetPeerId: String?,
        targetTitle: String,
        exactPreviewText: String?,
        fields: [TelegramWritePreviewField],
        isDestructive: Bool,
        isUndoable: Bool,
        createdAt: TimeInterval
    ) {
        self.id = id
        self.pluginId = pluginId
        self.pluginName = pluginName
        self.operation = operation
        self.permission = permission
        self.title = title
        self.targetPeerId = targetPeerId
        self.targetTitle = targetTitle
        self.exactPreviewText = exactPreviewText
        self.fields = fields
        self.isDestructive = isDestructive
        self.isUndoable = isUndoable
        self.createdAt = createdAt
        self.digest = Self.computeDigest(
            id: id, pluginId: pluginId, operation: operation.rawValue,
            targetPeerId: targetPeerId ?? "", preview: exactPreviewText ?? "", fields: fields
        )
    }

    public func approve(hostAuthority: TelegramWriteHostAuthority) -> TelegramWriteConfirmationReceipt {
        TelegramWriteConfirmationReceipt(proposalId: id, digest: digest, authorityId: hostAuthority.id)
    }

    private static func computeDigest(
        id: UUID, pluginId: String, operation: String, targetPeerId: String,
        preview: String, fields: [TelegramWritePreviewField]
    ) -> String {
        var hash: UInt64 = 14695981039346656037
        func mix(_ text: String) {
            for byte in text.utf8 {
                hash ^= UInt64(byte)
                hash &*= 1099511628211
            }
            hash ^= 0xff
            hash &*= 1099511628211
        }
        mix(id.uuidString)
        mix(pluginId)
        mix(operation)
        mix(targetPeerId)
        mix(preview)
        for field in fields {
            mix(field.label)
            mix(field.value)
        }
        return String(format: "%016llx", hash)
    }
}

public final class TelegramWriteHostAuthority {
    let id = UUID()
    public init() {}
}

public struct TelegramWriteConfirmationReceipt: Equatable {
    public let proposalId: UUID
    public let digest: String
    let authorityId: UUID

    fileprivate init(proposalId: UUID, digest: String, authorityId: UUID) {
        self.proposalId = proposalId
        self.digest = digest
        self.authorityId = authorityId
    }
}

public protocol TelegramWriteConfirmer: AnyObject {
    var isAvailable: Bool { get }
    func cancelWrite(_ proposalId: UUID)
    func confirmWrite(
        _ proposal: TelegramWriteProposal,
        authority: TelegramWriteHostAuthority,
        completion: @escaping (TelegramWriteConfirmationReceipt?) -> Void
    )
}

public extension TelegramWriteConfirmer {
    var isAvailable: Bool { true }
    func cancelWrite(_ proposalId: UUID) {}
}

public struct TelegramWriteExecutionResult: Equatable {
    public let result: Value
    public let undoPayload: Value?

    public init(result: Value, undoPayload: Value? = nil) {
        self.result = result
        self.undoPayload = undoPayload
    }
}

public protocol TelegramWriteBackend: AnyObject {
    func resolvePeerTitle(_ peerId: TelegramReadPeerID) -> String?
    func canPinMessages(in peerId: TelegramReadPeerID) -> Bool
    func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool
    func forwardPreview(_ ids: [TelegramReadMessageID]) -> [String]?
    func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]?
    func supportsUndo(_ operation: TelegramWriteOperation) -> Bool
    func executeWrite(
        _ operation: TelegramWriteOperation,
        arguments: TelegramReadArguments,
        completion: @escaping (Result<TelegramWriteExecutionResult, TelegramAPIError>) -> Void
    )
    func executeUndo(
        originalOperation: TelegramWriteOperation,
        undoPayload: Value,
        completion: @escaping (Result<Value, TelegramAPIError>) -> Void
    )
}

public extension TelegramWriteBackend {
    func hasAdminRight(_ right: TelegramWriteAdminRight, in peerId: TelegramReadPeerID) -> Bool {
        right == .pinMessages && canPinMessages(in: peerId)
    }
    func forwardPreview(_ ids: [TelegramReadMessageID]) -> [String]? { nil }
    func ownMessageTexts(_ ids: [TelegramReadMessageID]) -> [String]? { nil }
    func supportsUndo(_ operation: TelegramWriteOperation) -> Bool { operation.isUndoable }
}

public struct TelegramWriteLimits: Equatable {
    public let burst: Int
    public let writesPerSecond: Double
    public let minCooldownAfterCancel: TimeInterval
    public let maxPendingConfirmations: Int
    public let undoWindowSeconds: TimeInterval

    public init(
        burst: Int = 3,
        writesPerSecond: Double = 0.2,
        minCooldownAfterCancel: TimeInterval = 2.0,
        maxPendingConfirmations: Int = 1,
        undoWindowSeconds: TimeInterval = 300.0
    ) {
        precondition(burst > 0 && writesPerSecond.isFinite && writesPerSecond > 0
                     && minCooldownAfterCancel >= 0 && maxPendingConfirmations > 0 && undoWindowSeconds > 0)
        self.burst = burst
        self.writesPerSecond = writesPerSecond
        self.minCooldownAfterCancel = minCooldownAfterCancel
        self.maxPendingConfirmations = maxPendingConfirmations
        self.undoWindowSeconds = undoWindowSeconds
    }
}

public enum TelegramWriteDecision: String, Equatable {
    case executed
    case cancelled
    case denied
    case rateLimited
    case failed
    case undone
}

public struct TelegramWriteJournalEntry: Equatable {
    public let id: String
    public let pluginId: String
    public let operation: TelegramWriteOperation
    public let permission: TelegramReadPermission
    public let decision: TelegramWriteDecision
    public let timestamp: TimeInterval
    public let targetPeerId: String?
    public let undoable: Bool
    public let undoToken: String?
    public let errorCode: TelegramAPIErrorCode?
}

public final class TelegramWriteJournal {
    private struct WriteQuota {
        var credits: Double
        var lastRefill: TimeInterval
        var pending = 0
        var lastCancel: TimeInterval = -.infinity
    }

    private struct UndoRecord {
        let token: String
        let pluginId: String
        let operation: TelegramWriteOperation
        let permission: TelegramReadPermission
        let targetPeerId: String?
        let payload: Value
        let expiresAt: TimeInterval
        var used: Bool
    }

    private let lock = NSLock()
    private let maxEntries: Int
    private var entries: [TelegramWriteJournalEntry] = []
    private var undoRecords: [String: UndoRecord] = [:]
    private var writeQuotas: [String: WriteQuota] = [:]
    private var sequence = 0
    public var onEntry: ((TelegramWriteJournalEntry) -> Void)?

    public init(maxEntries: Int = 200) {
        self.maxEntries = max(1, maxEntries)
    }

    public var allEntries: [TelegramWriteJournalEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries
    }

    public func entries(for pluginId: String) -> [TelegramWriteJournalEntry] {
        lock.lock()
        defer { lock.unlock() }
        return entries.filter { $0.pluginId == pluginId }
    }

    public func removePlugin(_ pluginId: String) {
        lock.lock()
        defer { lock.unlock() }
        entries.removeAll { $0.pluginId == pluginId }
        undoRecords = undoRecords.filter { $0.value.pluginId != pluginId }
        writeQuotas[pluginId] = nil
    }

    func record(
        pluginId: String,
        operation: TelegramWriteOperation,
        permission: TelegramReadPermission,
        decision: TelegramWriteDecision,
        timestamp: TimeInterval,
        targetPeerId: String?,
        undoPayload: Value? = nil,
        undoWindow: TimeInterval = 300,
        errorCode: TelegramAPIErrorCode? = nil
    ) -> TelegramWriteJournalEntry {
        lock.lock()
        sequence += 1
        let id = "wj:\(sequence)"
        var undoToken: String?
        if decision == .executed, operation.isUndoable, let undoPayload {
            let token = "undo:\(sequence):\(UUID().uuidString.prefix(8))"
            undoToken = token
            undoRecords[token] = UndoRecord(
                token: token,
                pluginId: pluginId,
                operation: operation,
                permission: permission,
                targetPeerId: targetPeerId,
                payload: undoPayload,
                expiresAt: timestamp + undoWindow,
                used: false
            )
            let expired = undoRecords.values.filter { $0.used || $0.expiresAt <= timestamp }.map(\.token)
            for key in expired { undoRecords.removeValue(forKey: key) }
            if undoRecords.count > maxEntries,
               let oldest = undoRecords.values.min(by: { $0.expiresAt < $1.expiresAt }) {
                undoRecords.removeValue(forKey: oldest.token)
            }
        }
        let entry = TelegramWriteJournalEntry(
            id: id,
            pluginId: pluginId,
            operation: operation,
            permission: permission,
            decision: decision,
            timestamp: timestamp,
            targetPeerId: targetPeerId,
            undoable: undoToken != nil,
            undoToken: undoToken,
            errorCode: errorCode
        )
        entries.append(entry)
        if entries.count > maxEntries {
            entries.removeFirst(entries.count - maxEntries)
        }
        let observer = onEntry
        lock.unlock()
        observer?(entry)
        return entry
    }

    @discardableResult
    public func recordHostWrite(pluginId: String, operation: TelegramWriteOperation, permission: TelegramReadPermission,
                                decision: TelegramWriteDecision, timestamp: TimeInterval, targetPeerId: String?,
                                errorCode: TelegramAPIErrorCode? = nil) -> TelegramWriteJournalEntry {
        record(pluginId: pluginId, operation: operation, permission: permission, decision: decision, timestamp: timestamp,
               targetPeerId: targetPeerId, errorCode: errorCode)
    }

    fileprivate func acquireWriteSlot(pluginId: String, time: TimeInterval, limits: TelegramWriteLimits) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var quota = writeQuotas[pluginId] ?? WriteQuota(credits: Double(limits.burst), lastRefill: time)
        guard quota.pending < limits.maxPendingConfirmations,
              time - quota.lastCancel >= limits.minCooldownAfterCancel else { return false }
        quota.credits = min(Double(limits.burst), quota.credits + max(0, time - quota.lastRefill) * limits.writesPerSecond)
        guard quota.credits >= 1 else { return false }
        quota.lastRefill = time
        quota.credits -= 1
        quota.pending += 1
        writeQuotas[pluginId] = quota
        return true
    }

    fileprivate func releaseWriteSlot(pluginId: String, cancelledAt: TimeInterval?) {
        lock.lock()
        defer { lock.unlock() }
        guard var quota = writeQuotas[pluginId] else { return }
        quota.pending -= 1
        if let cancelledAt { quota.lastCancel = cancelledAt }
        writeQuotas[pluginId] = quota
    }

    func lookupUndo(token: String, pluginId: String, now: TimeInterval) -> (operation: TelegramWriteOperation, permission: TelegramReadPermission, targetPeerId: String?, payload: Value)? {
        lock.lock()
        defer { lock.unlock() }
        guard let rec = undoRecords[token], rec.pluginId == pluginId, !rec.used, rec.expiresAt > now else {
            return nil
        }
        return (rec.operation, rec.permission, rec.targetPeerId, rec.payload)
    }

    func consumeUndo(token: String, pluginId: String, now: TimeInterval) -> (operation: TelegramWriteOperation, permission: TelegramReadPermission, targetPeerId: String?, payload: Value)? {
        lock.lock()
        defer { lock.unlock() }
        guard var rec = undoRecords[token], rec.pluginId == pluginId, !rec.used, rec.expiresAt > now else {
            return nil
        }
        rec.used = true
        undoRecords[token] = rec
        return (rec.operation, rec.permission, rec.targetPeerId, rec.payload)
    }
}

private final class TelegramWriteConfirmationGate {
    private let lock = NSLock()
    private var resolved = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard !resolved else { return false }
        resolved = true
        return true
    }
}

public final class TelegramWriteBroker {
    private let pluginId: String
    private let pluginName: String
    private let backend: TelegramWriteBackend?
    private weak var confirmer: TelegramWriteConfirmer?
    private let authority = TelegramWriteHostAuthority()
    private let journal: TelegramWriteJournal
    private let limits: TelegramWriteLimits
    private let isBackground: Bool
    private let visibility: () -> TelegramReadVisibility
    private let isPeerVisible: ((TelegramReadPeerID) -> Bool)?
    private let scheduledMutePolicy: ((TelegramReadPeerID, TelegramWriteOperation, Int?) -> Bool)?
    private let now: () -> TimeInterval
    private let clockNow: () -> Int

    public init(
        pluginId: String,
        pluginName: String = "Loom Document",
        backend: TelegramWriteBackend?,
        confirmer: TelegramWriteConfirmer?,
        journal: TelegramWriteJournal = TelegramWriteJournal(),
        limits: TelegramWriteLimits = TelegramWriteLimits(),
        isBackground: Bool = false,
        visibility: @escaping () -> TelegramReadVisibility = { TelegramReadVisibility(hiddenPeerIds: [], isPrivate: false) },
        isPeerVisible: ((TelegramReadPeerID) -> Bool)? = nil,
        scheduledMutePolicy: ((TelegramReadPeerID, TelegramWriteOperation, Int?) -> Bool)? = nil,
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        clockNow: @escaping () -> Int = { Int(Date().timeIntervalSince1970) }
    ) {
        self.pluginId = pluginId
        self.pluginName = pluginName
        self.backend = backend
        self.confirmer = confirmer
        self.journal = journal
        self.limits = limits
        self.isBackground = isBackground
        self.visibility = visibility
        self.isPeerVisible = isPeerVisible
        self.scheduledMutePolicy = scheduledMutePolicy
        self.now = now
        self.clockNow = clockNow
    }

    public func invoke(
        _ operation: TelegramWriteOperation,
        values: [Value],
        trust: LoomTrust,
        grants: Set<TelegramReadPermission>,
        call: LoomCall,
        currentGrants: (() -> Set<TelegramReadPermission>)? = nil
    ) {
        let timestamp = now()
        guard trust == .app || trust == .user else {
            let err = TelegramAPIError(.permissionDenied, operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: operation.permission, decision: .denied, timestamp: timestamp, targetPeerId: nil, errorCode: err.code)
            call.fail(err.value)
            return
        }

        guard let arguments = TelegramReadArguments(operation.parameters, values) else {
            let err = TelegramAPIError(.invalidArguments, operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: operation.permission, decision: .failed, timestamp: timestamp, targetPeerId: nil, errorCode: err.code)
            call.fail(err.value)
            return
        }

        if operation == .undo {
            invokeUndo(arguments: arguments, trust: trust, grants: grants, timestamp: timestamp,
                       call: call, currentGrants: currentGrants)
            return
        }

        let permission = operation.effectivePermission(from: grants)
        guard trust == .app || operation.isAuthorized(by: grants) else {
            let err = TelegramAPIError(.permissionDenied, message: "Missing \(operation.permission.rawValue) grant.", operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: primaryPeer(operation, arguments)?.string, errorCode: err.code)
            call.fail(err.value)
            return
        }

        let currentVisibility = visibility()
        if currentVisibility.isPrivate {
            let err = TelegramAPIError(.privateSpaceSuspended, operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: primaryPeer(operation, arguments)?.string, errorCode: err.code)
            call.fail(err.value)
            return
        }

        if let secretErr = checkSecretAndHidden(operation, arguments: arguments, visibility: currentVisibility) {
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: nil, errorCode: secretErr.code)
            call.fail(secretErr.value)
            return
        }

        if let semanticErr = validateWriteSemantics(operation, arguments: arguments) {
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .failed, timestamp: timestamp, targetPeerId: primaryPeer(operation, arguments)?.string, errorCode: semanticErr.code)
            call.fail(semanticErr.value)
            return
        }

        let targetPeer = primaryPeer(operation, arguments)
        let requiresSchedule = trust != .app
            && (operation == .mute || operation == .unmute)
            && !grants.contains(TelegramWritePermission.chatsWrite)
            && !grants.contains(TelegramWritePermission.chatsMute)
        if requiresSchedule,
           targetPeer.map({ scheduledMutePolicy?($0, operation, arguments.integer(1)) == true }) != true {
            let err = TelegramAPIError(.confirmationRequired, message: "The request is outside the saved quiet-hours policy.", operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: targetPeer?.string, errorCode: err.code)
            call.fail(err.value)
            return
        }

        guard !isBackground, let confirmer, confirmer.isAvailable, let backend else {
            let err = TelegramAPIError(.confirmationUnavailable, message: "Writes require an interactive app confirmation sheet.", operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: targetPeer?.string, errorCode: err.code)
            call.fail(err.value)
            return
        }

        guard journal.acquireWriteSlot(pluginId: pluginId, time: timestamp, limits: limits) else {
            let err = TelegramAPIError(.rateLimited, operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .rateLimited, timestamp: timestamp, targetPeerId: targetPeer?.string, errorCode: err.code)
            call.fail(err.value)
            return
        }
        if let right = operation.adminRight, let targetPeer, !backend.hasAdminRight(right, in: targetPeer) {
            journal.releaseWriteSlot(pluginId: pluginId, cancelledAt: nil)
            let err = TelegramAPIError(.adminRequired, operation: operation.rawValue)
            _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: targetPeer.string, errorCode: err.code)
            call.fail(err.value)
            return
        }

        var verifiedText: [String]?
        if let ids = verifiedMessageIds(operation, arguments) {
            guard let text = verifiedTexts(operation, ids: ids, backend: backend),
                  text.count == ids.count, TelegramValueSizer.estimateBytes(.list(text.map(Value.string)), limit: 32 * 1024) != nil else {
                journal.releaseWriteSlot(pluginId: pluginId, cancelledAt: nil)
                let message = operation == .forward
                    ? "The exact forwarded content could not be verified."
                    : "Only your own messages can be changed, and their exact content must be verified."
                let err = TelegramAPIError(.confirmationUnavailable, message: message, operation: operation.rawValue)
                _ = journal.record(pluginId: pluginId, operation: operation, permission: permission, decision: .denied, timestamp: timestamp, targetPeerId: targetPeer?.string, errorCode: err.code)
                call.fail(err.value)
                return
            }
            verifiedText = text
        }
        guard !call.isCancelled else {
            journal.releaseWriteSlot(pluginId: pluginId, cancelledAt: timestamp)
            return
        }

        let proposal = buildProposal(operation: operation, permission: permission, arguments: arguments, backend: backend, timestamp: timestamp,
                                     verifiedText: verifiedText, usesQuietHours: requiresSchedule)
        let expectedId = proposal.id
        let expectedDigest = proposal.digest
        let expectedAuthority = authority.id
        let confirmation = makeConfirmationGate(call, proposal: proposal, confirmer: confirmer)
        guard !call.isCancelled else { return }

        confirmer.confirmWrite(proposal, authority: authority) { [weak self] receipt in
            guard let self, confirmation.claim() else { return }
            self.journal.releaseWriteSlot(pluginId: self.pluginId, cancelledAt: receipt == nil ? self.now() : nil)
            guard !call.isCancelled else { return }

            guard let receipt,
                  receipt.proposalId == expectedId,
                  receipt.digest == expectedDigest,
                  receipt.authorityId == expectedAuthority else {
                let entry = self.journal.record(
                    pluginId: self.pluginId, operation: operation, permission: permission,
                    decision: .cancelled, timestamp: self.now(), targetPeerId: targetPeer?.string,
                    errorCode: .confirmationCancelled
                )
                call.reply(.record([
                    "ok": .bool(false),
                    "operation": .string(operation.rawValue),
                    "status": .string("cancelled"),
                    "confirmed": .bool(false),
                    "errorCode": .string(TelegramAPIErrorCode.confirmationCancelled.rawValue),
                    "journalId": .string(entry.id),
                    "undoable": .bool(false),
                    "undoToken": .null,
                    "result": .null,
                ]))
                return
            }

            let latestVisibility = self.visibility()
            let authorizationError: TelegramAPIError?
            if self.now() - timestamp >= 45 {
                authorizationError = TelegramAPIError(.confirmationExpired, operation: operation.rawValue)
            } else if trust != .app && !operation.isAuthorized(by: currentGrants?() ?? grants) {
                authorizationError = TelegramAPIError(.permissionDenied, operation: operation.rawValue)
            } else if requiresSchedule,
                      targetPeer.map({ self.scheduledMutePolicy?($0, operation, arguments.integer(1)) == true }) != true {
                authorizationError = TelegramAPIError(.confirmationExpired, operation: operation.rawValue)
            } else if latestVisibility.isPrivate {
                authorizationError = TelegramAPIError(.privateSpaceSuspended, operation: operation.rawValue)
            } else if let ids = self.verifiedMessageIds(operation, arguments), self.verifiedTexts(operation, ids: ids, backend: backend) != verifiedText {
                authorizationError = TelegramAPIError(.confirmationExpired, operation: operation.rawValue)
            } else {
                authorizationError = self.checkSecretAndHidden(operation, arguments: arguments, visibility: latestVisibility)
                    ?? self.validateWriteSemantics(operation, arguments: arguments)
            }
            if let err = authorizationError {
                _ = self.journal.record(pluginId: self.pluginId, operation: operation, permission: permission, decision: .denied, timestamp: self.now(), targetPeerId: targetPeer?.string, errorCode: err.code)
                call.fail(err.value)
                return
            }

            backend.executeWrite(operation, arguments: arguments) { result in
                guard !call.isCancelled else { return }
                switch result {
                case let .success(execution):
                    let entry = self.journal.record(
                        pluginId: self.pluginId, operation: operation, permission: permission,
                        decision: .executed, timestamp: self.now(), targetPeerId: targetPeer?.string,
                        undoPayload: execution.undoPayload, undoWindow: self.limits.undoWindowSeconds
                    )
                    call.reply(.record([
                        "ok": .bool(true),
                        "operation": .string(operation.rawValue),
                        "status": .string("executed"),
                        "confirmed": .bool(true),
                        "errorCode": .null,
                        "journalId": .string(entry.id),
                        "undoable": .bool(entry.undoable),
                        "undoToken": entry.undoToken.map(Value.string) ?? .null,
                        "result": execution.result,
                    ]))
                case let .failure(error):
                    _ = self.journal.record(
                        pluginId: self.pluginId, operation: operation, permission: permission,
                        decision: .failed, timestamp: self.now(), targetPeerId: targetPeer?.string,
                        errorCode: error.code
                    )
                    call.fail(error.value)
                }
            }
        }
    }

    private func invokeUndo(
        arguments: TelegramReadArguments,
        trust: LoomTrust,
        grants: Set<TelegramReadPermission>,
        timestamp: TimeInterval,
        call: LoomCall,
        currentGrants: (() -> Set<TelegramReadPermission>)?
    ) {
        guard let token = arguments.string(0),
              let original = journal.lookupUndo(token: token, pluginId: pluginId, now: timestamp) else {
            let err = TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue)
            _ = journal.record(pluginId: pluginId, operation: .undo, permission: TelegramWritePermission.messagesWrite, decision: .failed, timestamp: timestamp, targetPeerId: nil, errorCode: err.code)
            call.fail(err.value)
            return
        }
        guard trust == .app || original.operation.isAuthorized(by: grants) else {
            let err = TelegramAPIError(.permissionDenied, operation: TelegramWriteOperation.undo.rawValue)
            _ = journal.record(pluginId: pluginId, operation: .undo, permission: original.permission, decision: .denied, timestamp: timestamp, targetPeerId: original.targetPeerId, errorCode: err.code)
            call.fail(err.value)
            return
        }
        if let error = undoVisibilityError(peerId: original.targetPeerId) {
            call.fail(error.value)
            return
        }
        guard !isBackground, let confirmer, confirmer.isAvailable, let backend else {
            let err = TelegramAPIError(.confirmationUnavailable, operation: TelegramWriteOperation.undo.rawValue)
            call.fail(err.value)
            return
        }
        guard journal.acquireWriteSlot(pluginId: pluginId, time: timestamp, limits: limits) else {
            let err = TelegramAPIError(.rateLimited, operation: TelegramWriteOperation.undo.rawValue)
            call.fail(err.value)
            return
        }
        let targetTitle = original.targetPeerId.flatMap(TelegramReadPeerID.init).flatMap { backend.resolvePeerTitle($0) } ?? (original.targetPeerId ?? "Chat")
        let proposal = TelegramWriteProposal(
            pluginId: pluginId,
            pluginName: pluginName,
            operation: .undo,
            permission: original.permission,
            title: "Undo \(original.operation.title)",
            targetPeerId: original.targetPeerId,
            targetTitle: targetTitle,
            exactPreviewText: nil,
            fields: [
                TelegramWritePreviewField(label: "Original action", value: original.operation.title),
                TelegramWritePreviewField(label: "Target", value: original.targetPeerId ?? targetTitle),
            ] + undoPreviewFields(original.payload),
            isDestructive: true,
            isUndoable: false,
            createdAt: timestamp
        )
        let expectedId = proposal.id
        let expectedDigest = proposal.digest
        let expectedAuthority = authority.id
        let confirmation = makeConfirmationGate(call, proposal: proposal, confirmer: confirmer)
        guard !call.isCancelled else { return }

        confirmer.confirmWrite(proposal, authority: authority) { [weak self] receipt in
            guard let self, confirmation.claim() else { return }
            self.journal.releaseWriteSlot(pluginId: self.pluginId, cancelledAt: receipt == nil ? self.now() : nil)
            guard !call.isCancelled else { return }
            guard let receipt,
                  receipt.proposalId == expectedId,
                  receipt.digest == expectedDigest,
                  receipt.authorityId == expectedAuthority else {
                let entry = self.journal.record(
                    pluginId: self.pluginId, operation: .undo, permission: original.permission,
                    decision: .cancelled, timestamp: self.now(), targetPeerId: original.targetPeerId,
                    errorCode: .confirmationCancelled
                )
                call.reply(.record([
                    "ok": .bool(false),
                    "operation": .string(TelegramWriteOperation.undo.rawValue),
                    "status": .string("cancelled"),
                    "confirmed": .bool(false),
                    "errorCode": .string(TelegramAPIErrorCode.confirmationCancelled.rawValue),
                    "journalId": .string(entry.id),
                    "undoable": .bool(false),
                    "undoToken": .null,
                    "result": .null,
                ]))
                return
            }
            guard self.now() - timestamp < 45 else {
                call.fail(TelegramAPIError(.confirmationExpired, operation: TelegramWriteOperation.undo.rawValue).value)
                return
            }
            guard trust == .app || original.operation.isAuthorized(by: currentGrants?() ?? grants) else {
                call.fail(TelegramAPIError(.permissionDenied, operation: TelegramWriteOperation.undo.rawValue).value)
                return
            }
            if let error = self.undoVisibilityError(peerId: original.targetPeerId) {
                call.fail(error.value)
                return
            }
            guard let consumed = self.journal.consumeUndo(token: token, pluginId: self.pluginId, now: self.now()) else {
                call.fail(TelegramAPIError(.undoUnavailable, operation: TelegramWriteOperation.undo.rawValue).value)
                return
            }
            backend.executeUndo(originalOperation: consumed.operation, undoPayload: consumed.payload) { result in
                guard !call.isCancelled else { return }
                switch result {
                case let .success(value):
                    let entry = self.journal.record(
                        pluginId: self.pluginId, operation: .undo, permission: consumed.permission,
                        decision: .undone, timestamp: self.now(), targetPeerId: consumed.targetPeerId
                    )
                    call.reply(.record([
                        "ok": .bool(true),
                        "operation": .string(TelegramWriteOperation.undo.rawValue),
                        "status": .string("undone"),
                        "confirmed": .bool(true),
                        "errorCode": .null,
                        "journalId": .string(entry.id),
                        "undoable": .bool(false),
                        "undoToken": .null,
                        "result": value,
                    ]))
                case let .failure(error):
                    _ = self.journal.record(
                        pluginId: self.pluginId, operation: .undo, permission: consumed.permission,
                        decision: .failed, timestamp: self.now(), targetPeerId: consumed.targetPeerId,
                        errorCode: error.code
                    )
                    call.fail(error.value)
                }
            }
        }
    }

    private func makeConfirmationGate(_ call: LoomCall, proposal: TelegramWriteProposal,
                                      confirmer: any TelegramWriteConfirmer) -> TelegramWriteConfirmationGate {
        let gate = TelegramWriteConfirmationGate()
        call.onCancel { [journal, pluginId, now, id = proposal.id, weak confirmer] in
            guard gate.claim() else { return }
            journal.releaseWriteSlot(pluginId: pluginId, cancelledAt: now())
            confirmer?.cancelWrite(id)
        }
        return gate
    }

    private func undoVisibilityError(peerId: String?) -> TelegramAPIError? {
        let currentVisibility = visibility()
        let action = TelegramWriteOperation.undo.rawValue
        if currentVisibility.isPrivate { return TelegramAPIError(.privateSpaceSuspended, operation: action) }
        if let peerId, let peer = TelegramReadPeerID(peerId) {
            if peer.namespace == 3 { return TelegramAPIError(.secretChatForbidden, operation: action) }
            if currentVisibility.hidesPeer(peerId) || isPeerVisible?(peer) == false {
                return TelegramAPIError(.hiddenPeer, operation: action)
            }
        }
        return nil
    }

    private func undoPreviewFields(_ payload: Value) -> [TelegramWritePreviewField] {
        guard case let .record(fields) = payload else { return [] }
        if let raw = fields["operation"]?.asString, let operation = TelegramWriteOperation(rawValue: raw),
           let restored = TelegramWriteUndoPayload.restore(operation, from: payload) {
            var result: [TelegramWritePreviewField] = []
            for (index, parameter) in operation.parameters.enumerated() where index < restored.arguments.rawValues.count {
                result.append(.init(label: parameter.name, value: restored.arguments.rawValues[index].text))
            }
            if restored.previous != .null {
                result.append(.init(label: "Restore", value: restored.previous.text))
            }
            return result
        }
        if case let .list(ids)? = fields["messageIds"] {
            return [.init(label: "Messages to delete", value: ids.compactMap(\.asString).joined(separator: "\n"))]
        }
        return fields.map { key, value in .init(label: key, value: value.text) }
    }

    private func primaryPeer(_ operation: TelegramWriteOperation, _ arguments: TelegramReadArguments) -> TelegramReadPeerID? {
        guard let index = operation.targetParameter, operation.parameters.indices.contains(index) else { return nil }
        switch operation.parameters[index].kind {
        case .peerId:
            return arguments.peerId(index)
        case .messageId:
            return arguments.messageId(index)?.peer
        default:
            return nil
        }
    }

    private func verifiedMessageIds(_ operation: TelegramWriteOperation, _ arguments: TelegramReadArguments) -> [TelegramReadMessageID]? {
        if operation == .forward { return arguments.messageIds(1) }
        guard let index = operation.ownMessagesParameter else { return nil }
        if let ids = arguments.messageIds(index) { return ids }
        return arguments.messageId(index).map { [$0] }
    }

    private func verifiedTexts(_ operation: TelegramWriteOperation, ids: [TelegramReadMessageID], backend: TelegramWriteBackend) -> [String]? {
        operation == .forward ? backend.forwardPreview(ids) : backend.ownMessageTexts(ids)
    }

    private func checkSecretAndHidden(
        _ operation: TelegramWriteOperation,
        arguments: TelegramReadArguments,
        visibility: TelegramReadVisibility
    ) -> TelegramAPIError? {
        var peerIds: [TelegramReadPeerID] = []
        for (index, param) in operation.parameters.enumerated() {
            switch param.kind {
            case .peerId:
                if let p = arguments.peerId(index) { peerIds.append(p) }
            case .messageId:
                if let m = arguments.messageId(index) {
                    if m.namespace == 2 { return TelegramAPIError(.secretChatForbidden, operation: operation.rawValue) }
                    peerIds.append(m.peer)
                }
            case .nonemptyMessageIds, .messageIds:
                if let list = arguments.messageIds(index) {
                    for m in list {
                        if m.namespace == 2 { return TelegramAPIError(.secretChatForbidden, operation: operation.rawValue) }
                        peerIds.append(m.peer)
                    }
                }
            default:
                break
            }
        }
        for peer in peerIds {
            if peer.namespace == 3 {
                return TelegramAPIError(.secretChatForbidden, operation: operation.rawValue)
            }
            if visibility.hidesPeer(peer.string) || isPeerVisible?(peer) == false {
                return TelegramAPIError(.hiddenPeer, operation: operation.rawValue)
            }
        }
        return nil
    }

    private func validateWriteSemantics(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments) -> TelegramAPIError? {
        let targetMessageIndex: Int?
        switch operation {
        case .reply, .markRead, .pin, .unpin: targetMessageIndex = 1
        case .sendText, .saveDraft: targetMessageIndex = 2
        case .scheduleMessage: targetMessageIndex = 3
        default: targetMessageIndex = nil
        }
        if let index = targetMessageIndex, let peer = arguments.peerId(0),
           let message = arguments.messageId(index), message.peer != peer {
            return TelegramAPIError(.invalidArguments, message: "The message must belong to the target chat.", operation: operation.rawValue)
        }
        switch operation {
        case .scheduleMessage:
            let nowEpoch = clockNow()
            guard let scheduleAt = arguments.integer(2),
                  scheduleAt > nowEpoch + 10,
                  scheduleAt <= nowEpoch + 365 * 86_400 else {
                return TelegramAPIError(.invalidArguments, message: "scheduleAt must be between 10 seconds and 365 days in the future.", operation: operation.rawValue)
            }
        case .createPoll:
            guard let options = arguments.strings(2), (2...10).contains(options.count) else {
                return TelegramAPIError(.invalidArguments, message: "Poll requires 2 to 10 options.", operation: operation.rawValue)
            }
            if let quizIdx = arguments.integer(5) {
                guard (0..<options.count).contains(quizIdx) else {
                    return TelegramAPIError(.invalidArguments, message: "quizCorrectOption out of bounds.", operation: operation.rawValue)
                }
            }
        case .forward:
            if let fromPeer = arguments.peerId(0), let ids = arguments.messageIds(1), ids.contains(where: { $0.peer != fromPeer }) {
                return TelegramAPIError(.invalidArguments, message: "All forwarded messageIds must belong to fromPeerId.", operation: operation.rawValue)
            }
        default:
            if operation.isGenerated, let peer = arguments.peerId(0), !messages(of: operation, arguments).allSatisfy({ $0.peer == peer }) {
                return TelegramAPIError(.invalidArguments, message: "The messages must belong to the target chat.", operation: operation.rawValue)
            }
        }
        return nil
    }

    private func messages(of operation: TelegramWriteOperation, _ arguments: TelegramReadArguments) -> [TelegramReadMessageID] {
        var result: [TelegramReadMessageID] = []
        for (index, parameter) in operation.parameters.enumerated() {
            switch parameter.kind {
            case .messageId:
                if let id = arguments.messageId(index) { result.append(id) }
            case .messageIds, .nonemptyMessageIds:
                result += arguments.messageIds(index) ?? []
            default:
                break
            }
        }
        return result
    }

    private func displayValue(_ operation: TelegramWriteOperation, at index: Int, arguments: TelegramReadArguments,
                              backend: TelegramWriteBackend) -> String {
        guard operation.parameters.indices.contains(index) else { return "" }
        switch operation.parameters[index].kind {
        case .peerId:
            guard let peer = arguments.peerId(index) else { return "None" }
            return "\(backend.resolvePeerTitle(peer) ?? peer.string) (\(peer.string))"
        case .messageId:
            return arguments.messageId(index)?.string ?? "None"
        case .messageIds, .nonemptyMessageIds:
            let ids = arguments.messageIds(index) ?? []
            return ids.count == 1 ? ids[0].string : "\(ids.count) messages"
        case .bool:
            return arguments.bool(index) == true ? "Yes" : "No"
        case .integer, .int32, .muteDuration, .scheduleTimestamp:
            return arguments.integer(index).map(String.init) ?? "None"
        default:
            return arguments.string(index) ?? "None"
        }
    }

    private func genericPreview(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments, targetTitle: String,
                                backend: TelegramWriteBackend) -> String? {
        if let index = operation.exactTextParameter {
            return arguments.string(index)
        }
        guard var sentence = operation.previewSentence else { return nil }
        sentence = sentence.replacingOccurrences(of: "{chat}", with: targetTitle)
        for (index, parameter) in operation.parameters.enumerated() {
            let value = displayValue(operation, at: index, arguments: arguments, backend: backend)
            sentence = sentence.replacingOccurrences(of: "{" + parameter.name + "}", with: value)
        }
        return sentence
    }

    private func genericFields(_ operation: TelegramWriteOperation, arguments: TelegramReadArguments,
                               backend: TelegramWriteBackend) -> [TelegramWritePreviewField] {
        operation.previewFields.map { slot in
            let value = slot.parameter.map { displayValue(operation, at: $0, arguments: arguments, backend: backend) }
            return TelegramWritePreviewField(label: slot.label, value: value ?? slot.value ?? "")
        }
    }

    private func buildProposal(
        operation: TelegramWriteOperation,
        permission: TelegramReadPermission,
        arguments: TelegramReadArguments,
        backend: TelegramWriteBackend,
        timestamp: TimeInterval,
        verifiedText: [String]?,
        usesQuietHours: Bool
    ) -> TelegramWriteProposal {
        let targetPeer = primaryPeer(operation, arguments)
        let targetTitle = targetPeer.flatMap { backend.resolvePeerTitle($0) } ?? (targetPeer?.string ?? "Telegram")
        var fields: [TelegramWritePreviewField] = [
            TelegramWritePreviewField(label: "Plugin", value: "\(pluginName) (\(pluginId))"),
            TelegramWritePreviewField(label: "Permission", value: permission.rawValue),
            TelegramWritePreviewField(label: "Chat", value: "\(targetTitle)\(targetPeer.map { " (\($0.string))" } ?? "")"),
        ]
        if usesQuietHours {
            fields.append(.init(label: "Policy", value: "Saved quiet hours"))
        }
        var preview: String?

        func showMessage(_ label: String, at index: Int) {
            if let id = arguments.messageId(index) { fields.append(.init(label: label, value: id.string)) }
        }
        func showThread(at index: Int) {
            if let id = arguments.int64(index) { fields.append(.init(label: "Thread ID", value: String(id))) }
        }
        func showDelivery(at index: Int) {
            fields.append(.init(label: "Delivery", value: arguments.bool(index) == true ? "Silent" : "Normal"))
        }

        switch operation {
        case .sendText:
            preview = arguments.string(1)
            showMessage("Reply to", at: 2)
            showThread(at: 3)
            showDelivery(at: 4)
        case .reply:
            preview = arguments.string(2)
            showMessage("Reply to", at: 1)
            showThread(at: 3)
            showDelivery(at: 4)
        case .forward:
            let fromPeer = arguments.peerId(0)
            let fromTitle = fromPeer.flatMap { backend.resolvePeerTitle($0) } ?? (fromPeer?.string ?? "")
            let ids = arguments.messageIds(1) ?? []
            fields.append(.init(label: "From", value: "\(fromTitle) (\(fromPeer?.string ?? ""))"))
            fields.append(.init(label: "Author", value: arguments.bool(3) == true ? "Hidden" : "Shown"))
            showDelivery(at: 4)
            fields += zip(ids, verifiedText ?? []).map { .init(label: $0.0.string, value: $0.1) }
        case .react:
            let msgId = arguments.messageId(0)?.string ?? ""
            let reaction = arguments.string(1) ?? ""
            let remove = arguments.bool(2) == true
            fields.append(.init(label: "Message", value: msgId))
            fields.append(.init(label: "Reaction", value: remove ? "Remove \(reaction)" : "Add \(reaction)"))
            preview = remove ? "Remove reaction \(reaction) on \(msgId)" : "React \(reaction) to \(msgId)"
        case .markRead:
            if let maxMsg = arguments.messageId(1) {
                fields.append(.init(label: "Up to", value: maxMsg.string))
            }
            preview = arguments.messageId(1) == nil
                ? "Mark all messages in \(targetTitle) read when approved"
                : "Mark messages read in \(targetTitle)"
        case .saveDraft:
            let text = arguments.string(1) ?? ""
            preview = text.isEmpty ? "(Clear draft)" : text
            fields.append(.init(label: "Draft", value: text.isEmpty ? "Clear" : "Update"))
            showMessage("Reply to", at: 2)
            showThread(at: 3)
        case .pin:
            let msgId = arguments.messageId(1)?.string ?? ""
            fields.append(.init(label: "Message", value: msgId))
            showDelivery(at: 2)
            fields.append(.init(label: "Scope", value: arguments.bool(3) == false ? "This side where supported" : "Both sides"))
            preview = "Pin message \(msgId) in \(targetTitle)"
        case .unpin:
            let msgId = arguments.messageId(1)?.string ?? ""
            fields.append(.init(label: "Message", value: msgId))
            preview = "Unpin message \(msgId) in \(targetTitle)"
        case .addToFolder:
            let folderId = arguments.int32(0) ?? 0
            fields.append(.init(label: "Folder ID", value: "\(folderId)"))
            preview = "Add \(targetTitle) to folder #\(folderId)"
        case .mute:
            let duration = arguments.integer(1)
            let label = duration.map { $0 == 0 ? "Clear the mute" : "\($0) seconds" } ?? "Forever"
            fields.append(.init(label: "Duration", value: label))
            preview = duration == 0 ? "Unmute notifications for \(targetTitle)" : "Mute \(targetTitle) (\(label))"
        case .unmute:
            preview = "Unmute notifications for \(targetTitle)"
        case .scheduleMessage:
            let text = arguments.string(1) ?? ""
            let ts = arguments.integer(2) ?? 0
            fields.append(.init(label: "Scheduled at", value: ISO8601DateFormatter().string(from: Date(timeIntervalSince1970: TimeInterval(ts)))))
            showMessage("Reply to", at: 3)
            showThread(at: 4)
            showDelivery(at: 5)
            preview = text
        case .createPoll:
            let question = arguments.string(1) ?? ""
            let options = arguments.strings(2) ?? []
            let anonymous = arguments.bool(3) ?? true
            let multiple = arguments.bool(4) ?? false
            let quiz = arguments.integer(5)
            fields.append(.init(label: "Mode", value: "\(anonymous ? "Anonymous" : "Public")\(multiple ? " · Multi" : "")\(quiz != nil ? " · Quiz" : "")"))
            if let quiz { fields.append(.init(label: "Correct option", value: String(quiz + 1))) }
            showThread(at: 6)
            let numbered = options.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            preview = "\(question)\n\(numbered)"
        case .undo:
            break
        default:
            preview = genericPreview(operation, arguments: arguments, targetTitle: targetTitle, backend: backend)
            fields += genericFields(operation, arguments: arguments, backend: backend)
            if let ids = verifiedMessageIds(operation, arguments), let texts = verifiedText {
                let single = ids.count == 1
                fields += zip(ids, texts).map { .init(label: single ? "Current text" : $0.0.string, value: $0.1) }
            }
        }

        return TelegramWriteProposal(
            pluginId: pluginId,
            pluginName: pluginName,
            operation: operation,
            permission: permission,
            title: operation.title,
            targetPeerId: targetPeer?.string,
            targetTitle: targetTitle,
            exactPreviewText: preview,
            fields: fields,
            isDestructive: operation.isDestructive,
            isUndoable: backend.supportsUndo(operation),
            createdAt: timestamp
        )
    }
}
