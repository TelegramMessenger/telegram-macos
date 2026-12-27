import Foundation

public protocol IsolatedFrameSurface: AnyObject {
    init?(byteCount: Int, rowBytes: Int)
    var allocationSize: Int { get }
    var attachment: AnyObject { get }
    func copy(offset: Int, count: Int, into pixels: inout [UInt8]) -> Bool
}

public protocol IsolatedService: AnyObject {
    var isInstalled: Bool { get }
    var frameSurface: IsolatedFrameSurface.Type? { get }
    @discardableResult
    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle
    func lease(onLoss: @escaping () -> Void) -> IsolatedLease
    func endIfIdle()
    func receive(_ handler: @escaping (IsolatedMessage) -> Bool)
    func holdPriority(_ held: Bool)
}

public extension IsolatedService {
    var isInstalled: Bool { true }
    var frameSurface: IsolatedFrameSurface.Type? { nil }
    func receive(_ handler: @escaping (IsolatedMessage) -> Bool) {}
    func holdPriority(_ held: Bool) {}

    @discardableResult
    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        submit(operation, message: message, timeout: timeout, priority: priority, progress: nil, completion: completion)
    }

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
    private let onPost: (IsolatedMessage) -> Void
    private let onGiveUp: () -> Void
    private let onEnd: () -> Void

    init(onPost: @escaping (IsolatedMessage) -> Void = { _ in }, onGiveUp: @escaping () -> Void = {}, onEnd: @escaping () -> Void) {
        self.onPost = onPost
        self.onGiveUp = onGiveUp
        self.onEnd = onEnd
    }

    deinit { onEnd() }

    public func post(_ message: IsolatedMessage) { onPost(message) }
    public func giveUpHelper() { onGiveUp() }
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
    public let lane: UInt32?
    public let reportsProgress: Bool
    private let validateRequest: (IsolatedMessage) -> Bool
    private let validateReply: (_ reply: IsolatedMessage, _ request: IsolatedMessage) -> Bool

    public init(id: IsolatedOperationID, maximumRequestBytes: Int, maximumReplyBytes: Int, timeLimit: TimeInterval,
                validateRequest: @escaping (Data) -> Bool, validateReply: @escaping (_ reply: Data, _ request: Data) -> Bool) {
        self.init(id: id, maximumRequestBytes: maximumRequestBytes, maximumReplyBytes: maximumReplyBytes, timeLimit: timeLimit,
                  requestAttachments: .none, replyAttachments: .none, validateRequest: { validateRequest($0.data) },
                  validateReply: { validateReply($0.data, $1.data) })
    }

    public init(id: IsolatedOperationID, maximumRequestBytes: Int, maximumReplyBytes: Int, timeLimit: TimeInterval,
                requestAttachments: IsolatedAttachmentCount, replyAttachments: IsolatedAttachmentCount, lane: UInt32? = nil, reportsProgress: Bool = false,
                validateRequest: @escaping (IsolatedMessage) -> Bool,
                validateReply: @escaping (_ reply: IsolatedMessage, _ request: IsolatedMessage) -> Bool) {
        self.id = id
        self.maximumRequestBytes = min(max(0, maximumRequestBytes), IsolatedFrame.maximumPayloadBytes)
        self.maximumReplyBytes = min(max(0, maximumReplyBytes), IsolatedFrame.maximumPayloadBytes)
        self.timeLimit = min(max(0.001, timeLimit), Self.maximumTimeLimit)
        self.requestAttachments = requestAttachments
        self.replyAttachments = replyAttachments
        self.lane = lane
        self.reportsProgress = reportsProgress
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

public struct IsolatedMessageLimits {
    let maximumBytes: Int
    let surfaces: Int

    public init(maximumBytes: Int, surfaces: Int = 0) {
        self.maximumBytes = min(max(0, maximumBytes), IsolatedFrame.maximumPayloadBytes)
        self.surfaces = surfaces
    }

    func accepts(_ message: IsolatedMessage, fromHelper: Bool) -> Bool {
        !message.data.isEmpty && message.data.count <= maximumBytes && message.attachments.files.isEmpty
            && message.attachments.surfaces.count <= (fromHelper ? surfaces : 0)
    }
}

public struct IsolatedHelper {
    public static let concurrentRequestCeiling = 16
    public let name: String
    public let maximumConcurrentRequests: Int
    public let maximumWaitingRequests: Int
    public let limits: IsolatedLimits
    public let blamesCrashes: Bool
    public let completesInOrder: Bool
    public let messages: IsolatedMessageLimits?
    public let files: [String]
    let operations: [IsolatedOperationID: IsolatedOperation]

    public init(name: String, operations: [IsolatedOperation], maximumConcurrentRequests: Int = 1, maximumWaitingRequests: Int = 0, limits: IsolatedLimits = IsolatedLimits(),
                blamesCrashes: Bool = false, completesInOrder: Bool = false, messages: IsolatedMessageLimits? = nil, files: [String] = []) {
        precondition(operations.allSatisfy { $0.id.rawValue != 0 })
        precondition(files.allSatisfy { !$0.isEmpty && $0 != ".." && !$0.contains { "/\\:".contains($0) } })
        self.files = files
        self.name = name
        self.limits = limits
        self.blamesCrashes = blamesCrashes
        self.completesInOrder = completesInOrder
        self.messages = messages
        self.maximumConcurrentRequests = min(max(1, maximumConcurrentRequests), Self.concurrentRequestCeiling)
        self.maximumWaitingRequests = min(max(0, maximumWaitingRequests), Self.concurrentRequestCeiling - self.maximumConcurrentRequests)
        self.operations = Dictionary(uniqueKeysWithValues: operations.map { ($0.id, $0) })
    }

    public func files(in folder: URL) -> [URL] {
        files.flatMap { name -> [URL] in
            let file = folder.appendingPathComponent(name), bundle = file.deletingPathExtension().appendingPathExtension("bundle")
            guard file.pathExtension == "resources", FileManager.default.fileExists(atPath: bundle.path) else { return [file] }
            return FileManager.default.fileExists(atPath: file.path) ? [file, bundle] : [bundle]
        }
    }

    func accepts(reply: IsolatedMessage, to request: IsolatedHelperRequest) -> Bool {
        operations[request.operation]?.accepts(reply: reply, to: request.message) == true
    }

    public var maximumTimeLimit: TimeInterval { operations.values.map(\.timeLimit).max() ?? 0 }

    public static var programs: URL {
        #if os(Linux)
        return URL(fileURLWithPath: "/proc/self/exe").resolvingSymlinksInPath().deletingLastPathComponent()
        #else
        return Bundle.main.bundleURL
        #endif
    }

    public func program(in directory: URL = IsolatedHelper.programs) -> String? {
        #if os(Windows)
        let candidate = directory.appendingPathComponent(name + ".exe")
        #else
        let candidate = directory.appendingPathComponent(name)
        #endif
        guard let values = try? candidate.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]), values.isRegularFile == true, values.isSymbolicLink != true,
              FileManager.default.isExecutableFile(atPath: candidate.path) else { return nil }
        return candidate.path
    }
}

public struct IsolatedLimits {
    public var maximumRequests = 128
    public var maximumBytes = 64 << 20
    public var requestLifetime: TimeInterval = 30
    public var startupTime: TimeInterval = 30
    public var cancellationGrace: TimeInterval = 0.25
    public var relaunchDelay: TimeInterval = 0.25
    public var maximumRelaunchDelay: TimeInterval = 2
    public var maximumFailedStarts = 5
    public var failedStartDelay: TimeInterval = 60
    public var maximumLossesPerMinute = Int.max
    public var idleTime: TimeInterval = 90
    public var userRequestsAheadOfBackground = 8
    public var refusesPausedRequests = false

    public init() {}
}

final class UnavailableIsolatedService: IsolatedService {
    let isInstalled = false

    func submit(_ operation: IsolatedOperationID, message: IsolatedMessage, timeout: TimeInterval, priority: IsolatedRequestPriority,
                progress: ((Double) -> Void)?, completion: @escaping (Result<IsolatedMessage, IsolatedServiceError>) -> Void) -> IsolatedRequestHandle {
        DispatchQueue.global(qos: .userInitiated).async { completion(.failure(.unavailable)) }
        return IsolatedRequestHandle(id: 0, onCancel: { _ in })
    }

    func lease(onLoss: @escaping () -> Void) -> IsolatedLease { IsolatedLease(onEnd: {}) }
    func endIfIdle() {}
}
