import Foundation
#if canImport(IsolatedBulk)
import IsolatedBulk
#endif
import ModelPreviewPolicy
import PlatformServices

public enum ModelPreviewRemoteError: Error, Equatable {
    case unavailable, unreadable, connection, timeout, invalidPayload, busy, quarantined, cancelled
    case service(IsolatedFailureCode)
}

public final class ModelPreviewRemote {
    public typealias Consumer = (_ result: Result<Data, ModelPreviewRemoteError>, _ release: @escaping () -> Void) -> Void

    public static let shared = ModelPreviewRemote()
    public static let clientTimeout: TimeInterval = 30

    public let isAvailable: Bool
    private let service: () -> IsolatedService
    private let queue = DispatchQueue(label: "org.telegram.modelpreview.remote")
    let admission = ModelPreviewAdmission()
    private var failurePolicy: ModelPreviewFailurePolicy
    private var running: [UUID: IsolatedRequestHandle] = [:]

    public convenience init() {
        self.init(isEmbedded: Self.isEmbedded(), service: { Platform.current.isolatedService(.modelPreview) })
    }

    init(isEmbedded: Bool = true, failurePolicy: ModelPreviewFailurePolicy = ModelPreviewFailurePolicy(), service: @escaping () -> IsolatedService) {
        isAvailable = isEmbedded && Self.isSupported
        self.failurePolicy = failurePolicy
        self.service = service
    }

    private static var isSupported: Bool {
        if #available(macOS 15, *) { return true } else { return false }
    }

    static func isEmbedded(in bundle: Bundle = .main) -> Bool {
        Bundle(url: bundle.bundleURL.appendingPathComponent("Contents/XPCServices/\(IsolatedHelper.modelPreview.name).xpc", isDirectory: true))?.bundleIdentifier != nil
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, completion: @escaping (Result<Data, ModelPreviewRemoteError>) -> Void) -> UUID {
        importModel(path: path, fileExtension: fileExtension, consume: { result, release in
            defer { release() }
            completion(result)
        })
    }

    @discardableResult
    public func importModel(path: String, fileExtension: String, trust: ModelPreviewTrust = .standard, deadline: DispatchTime? = nil,
                            consume: @escaping Consumer) -> UUID {
        let id = UUID(), format = fileExtension.lowercased()
        func refuse(_ error: ModelPreviewRemoteError) -> UUID {
            consume(.failure(error), {})
            return id
        }
        guard isAvailable else { return refuse(.unavailable) }
        guard trust.formats.contains(format) else { return refuse(.unreadable) }
        guard let ticket = admission.take() else { return refuse(.busy) }
        guard let file = Platform.current.regularFiles.openReadOnly(path, maximumBytes: trust.limits.maxFileSize, followLinks: true) else { return refuse(.unreadable) }
        let request = IsolatedMessage(Data(format.utf8), attachments: IsolatedAttachments(files: [file]))
        guard trust.format(of: request) != nil else { return refuse(.unreadable) }
        queue.async { [self] in
            let now = DispatchTime.now(), timeout = deadline.map { $0 > now ? Double($0.uptimeNanoseconds - now.uptimeNanoseconds) / 1e9 : 0 } ?? .infinity
            guard !failurePolicy.contains(file.fileDescriptor, format: format) else { return consume(.failure(.quarantined), ticket.finish) }
            guard failurePolicy.allowsConnection() else { return consume(.failure(.busy), ticket.finish) }
            running[id] = service().submit(trust.operation, message: request, timeout: timeout, priority: .user) { [self] result in
                queue.async { [self] in
                    running[id] = nil
                    if case let .failure(error) = result, error.blamesInput {
                        failurePolicy.record(file.fileDescriptor, format: format)
                        failurePolicy.recordFailure()
                    }
                    consume(result.mapError(ModelPreviewRemoteError.init).flatMap(ticket.payload), ticket.finish)
                }
            }
        }
        return id
    }

    public func cancel(_ id: UUID) { queue.async { [self] in running[id]?.cancelIfWaiting() } }
}

private extension ModelPreviewAdmission.Ticket {
    func payload(_ reply: IsolatedMessage) -> Result<Data, ModelPreviewRemoteError> {
        guard let count = reply.bulkCount, reserve(count) else { return .failure(.busy) }
        return reply.copyBulk().map(Result.success) ?? .failure(.invalidPayload)
    }
}

private extension IsolatedServiceError {
    var blamesInput: Bool {
        switch self {
        case .connectionLost, .crashed, .timeLimitExceeded, .protocolViolation, .invalidReply: return true
        case .unavailable, .unsupportedOperation, .invalidRequest, .overloaded, .cancelled, .deadlineExceeded, .rejected: return false
        }
    }
}

private extension ModelPreviewRemoteError {
    init(_ error: IsolatedServiceError) {
        switch error {
        case .unavailable, .connectionLost, .crashed: self = .connection
        case .unsupportedOperation, .invalidRequest: self = .unreadable
        case .overloaded: self = .busy
        case .cancelled: self = .cancelled
        case .deadlineExceeded, .timeLimitExceeded: self = .timeout
        case .protocolViolation, .invalidReply: self = .invalidPayload
        case let .rejected(code): self = .service(code)
        }
    }
}
