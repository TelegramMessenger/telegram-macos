import Foundation

public protocol IsolatedService: AnyObject {
    @discardableResult
    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle
    func lease(onLoss: @escaping () -> Void) -> IsolatedLease
}

public extension IsolatedService {
    @discardableResult
    func submit(_ operation: IsolatedOperationID, payload: Data, timeout: TimeInterval, priority: IsolatedRequestPriority,
                completion: @escaping (Result<Data, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        submit(operation, message: IsolatedMessage(payload), timeout: timeout, priority: priority) { completion($0.map(\.data)) }
    }

    @discardableResult
    func submit(_ operation: IsolatedOperationID, payload: Data, timeout: TimeInterval,
                completion: @escaping (Result<Data, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        submit(operation, payload: payload, timeout: timeout, priority: .current, completion: completion)
    }

    func submitAndWait(_ operation: IsolatedOperationID, payload: Data, timeout: TimeInterval, priority: IsolatedRequestPriority = .current) throws -> Data {
        let done = DispatchSemaphore(value: 0)
        var outcome = Result<Data, IsolatedServiceError>.failure(.unavailable)
        submit(operation, payload: payload, timeout: timeout, priority: priority) { result in
            outcome = result
            done.signal()
        }
        done.wait()
        return try outcome.get()
    }
}

public enum IsolatedRequestPriority {
    case user, background

    public static var current: IsolatedRequestPriority {
        #if canImport(Darwin)
        let quality = qos_class_self()
        return quality == QOS_CLASS_UTILITY || quality == QOS_CLASS_BACKGROUND ? .background : .user
        #else
        let quality = Thread.current.qualityOfService
        return quality == .utility || quality == .background ? .background : .user
        #endif
    }
}

public final class IsolatedRequestHandle {
    public let id: UInt64
    private let onCancel: (_ onlyWaiting: Bool) -> Void

    init(id: UInt64, onCancel: @escaping (_ onlyWaiting: Bool) -> Void) {
        self.id = id
        self.onCancel = onCancel
    }

    public func cancel() { onCancel(false) }
    public func cancelIfWaiting() { onCancel(true) }
}

public final class IsolatedLease {
    private let onEnd: () -> Void

    init(onEnd: @escaping () -> Void) { self.onEnd = onEnd }

    deinit { onEnd() }
}

public enum IsolatedServiceError: Error, Equatable {
    case unavailable
    case unsupportedOperation
    case invalidRequest
    case overloaded
    case cancelled
    case deadlineExceeded
    case timeLimitExceeded
    case connectionLost
    case crashed
    case protocolViolation(IsolatedFrameError)
    case invalidReply
    case rejected(IsolatedFailureCode)
}

public enum IsolatedFailureCode: UInt32, Error, CaseIterable {
    case malformedInput = 1
    case unsupportedInput = 2
    case resourceLimit = 3
    case cancelled = 4
    case internalError = 5
}

public struct IsolatedOperationID: RawRepresentable, Hashable {
    public static let echo = IsolatedOperationID(rawValue: 1)
    public let rawValue: UInt32
    public init(rawValue: UInt32) { self.rawValue = rawValue }
}

public struct IsolatedOperation {
    public static let maximumTimeLimit: TimeInterval = 600
    public static let echo = IsolatedOperation(id: .echo, maximumRequestBytes: 4096, maximumReplyBytes: 4096, timeLimit: 2,
                                               validateRequest: { !$0.isEmpty }, validateReply: { $0 == $1 })

    public let id: IsolatedOperationID
    public let maximumRequestBytes: Int
    public let maximumReplyBytes: Int
    public let timeLimit: TimeInterval
    public let requestAttachments: IsolatedAttachmentCount
    public let replyAttachments: IsolatedAttachmentCount
    private let validateRequest: (IsolatedMessage) -> Bool
    private let validateReply: (_ reply: IsolatedMessage, _ request: IsolatedMessage) -> Bool

    public init(id: IsolatedOperationID, maximumRequestBytes: Int, maximumReplyBytes: Int, timeLimit: TimeInterval,
                validateRequest: @escaping (Data) -> Bool, validateReply: @escaping (_ reply: Data, _ request: Data) -> Bool) {
        self.init(id: id, maximumRequestBytes: maximumRequestBytes, maximumReplyBytes: maximumReplyBytes, timeLimit: timeLimit,
                  requestAttachments: .none, replyAttachments: .none, validateRequest: { validateRequest($0.data) },
                  validateReply: { validateReply($0.data, $1.data) })
    }

    public init(id: IsolatedOperationID, maximumRequestBytes: Int, maximumReplyBytes: Int, timeLimit: TimeInterval,
                requestAttachments: IsolatedAttachmentCount, replyAttachments: IsolatedAttachmentCount,
                validateRequest: @escaping (IsolatedMessage) -> Bool,
                validateReply: @escaping (_ reply: IsolatedMessage, _ request: IsolatedMessage) -> Bool) {
        self.id = id
        self.maximumRequestBytes = min(max(0, maximumRequestBytes), IsolatedFrame.maximumPayloadBytes)
        self.maximumReplyBytes = min(max(0, maximumReplyBytes), IsolatedFrame.maximumPayloadBytes)
        self.timeLimit = min(max(0.001, timeLimit), Self.maximumTimeLimit)
        self.requestAttachments = requestAttachments
        self.replyAttachments = replyAttachments
        self.validateRequest = validateRequest
        self.validateReply = validateReply
    }

    var needsAttachments: Bool { !requestAttachments.isNone || !replyAttachments.isNone }

    func accepts(request: IsolatedMessage) -> Bool {
        request.data.count <= maximumRequestBytes && requestAttachments.matches(request.attachments) && validateRequest(request)
    }

    func accepts(reply: IsolatedMessage, to request: IsolatedMessage) -> Bool {
        reply.data.count <= maximumReplyBytes && (reply.attachments.isEmpty || replyAttachments.matches(reply.attachments)) && validateReply(reply, request)
    }
}

public struct IsolatedHelper {
    public static let concurrentRequestCeiling = 16
    public let name: String
    public let maximumConcurrentRequests: Int
    public let limits: IsolatedLimits
    public let blamesCrashes: Bool
    public let completesInOrder: Bool
    let operations: [IsolatedOperationID: IsolatedOperation]

    public init(name: String, operations: [IsolatedOperation], maximumConcurrentRequests: Int = 1, limits: IsolatedLimits = IsolatedLimits(),
                blamesCrashes: Bool = false, completesInOrder: Bool = false) {
        precondition(operations.allSatisfy { $0.id.rawValue != 0 })
        self.name = name
        self.limits = limits
        self.blamesCrashes = blamesCrashes
        self.completesInOrder = completesInOrder
        self.maximumConcurrentRequests = min(max(1, maximumConcurrentRequests), Self.concurrentRequestCeiling)
        self.operations = Dictionary(uniqueKeysWithValues: operations.map { ($0.id, $0) })
    }

    public var maximumTimeLimit: TimeInterval { operations.values.map(\.timeLimit).max() ?? 0 }
}

public struct IsolatedLimits {
    public var maximumRequests = 128
    public var maximumBytes = 64 << 20
    public var requestLifetime: TimeInterval = 30
    public var startupTime: TimeInterval = 3
    public var cancellationGrace: TimeInterval = 0.25
    public var relaunchDelay: TimeInterval = 0.25
    public var maximumRelaunchDelay: TimeInterval = 2
    public var maximumLossesPerMinute = Int.max
    public var idleTime: TimeInterval = 90
    public var userRequestsAheadOfBackground = 8

    public init() {}
}

final class UnavailableIsolatedService: IsolatedService {
    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        DispatchQueue.global(qos: .userInitiated).async { completion(.failure(.unavailable)) }
        return IsolatedRequestHandle(id: 0, onCancel: { _ in })
    }

    func lease(onLoss: @escaping () -> Void) -> IsolatedLease { IsolatedLease(onEnd: {}) }
}
