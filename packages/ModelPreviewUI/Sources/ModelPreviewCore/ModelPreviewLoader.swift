import Foundation
import ModelPreviewMessages
import PlatformServices

public protocol ModelPreviewLoader: AnyObject {
    var isAvailable: Bool { get }
    func importModel(path: String, fileExtension: String, deadline: DispatchTime?, consume: @escaping ModelPreviewRemote.Consumer) -> UUID
    func cancel(_ id: UUID)
}

public extension ModelPreviewLoader {
    @discardableResult
    func importModel(path: String, fileExtension: String, completion: @escaping (Result<Data, ModelPreviewRemoteError>) -> Void) -> UUID {
        importModel(path: path, fileExtension: fileExtension, deadline: nil) { result, release in
            defer { release() }
            completion(result)
        }
    }
}

extension ModelPreviewRemote: ModelPreviewLoader {
    public func importModel(path: String, fileExtension: String, deadline: DispatchTime?, consume: @escaping Consumer) -> UUID {
        importModel(path: path, fileExtension: fileExtension, trust: .standard, deadline: deadline, consume: consume)
    }
}

public final class ModelPreviewHelperLoader: ModelPreviewLoader {
    private let client: ModelPreviewClient
    private let lock = NSLock()
    private var running: [UUID: PlatformObservation?] = [:]
    private var lost: Set<String> = []

    public init(client: ModelPreviewClient) { self.client = client }

    public var isAvailable: Bool { Platform.current.modelPreview != nil && Platform.current.isolatedService(ModelPreviewRequest.helper).isInstalled }

    public func importModel(path: String, fileExtension: String, deadline: DispatchTime?, consume: @escaping ModelPreviewRemote.Consumer) -> UUID {
        let id = UUID()
        lock.withLock { running[id] = .some(nil) }
        let observation = client.loadEncoded(URL(fileURLWithPath: path), fileExtension: fileExtension, deadline: deadline) { [self] result, release in
            let isFirstLoss = lock.withLock { () -> Bool in
                running[id] = nil
                return result == .failure(.lost) && lost.insert(path).inserted
            }
            consume(result.mapError { isFirstLoss ? .connection : ModelPreviewRemoteError($0) }, release)
        }
        lock.withLock { if running[id] != nil { running[id] = observation } }
        return id
    }

    public func cancel(_ id: UUID) { (lock.withLock { running[id] } ?? nil)?.cancel() }
}

private extension ModelPreviewRemoteError {
    init(_ failure: ModelPreviewClient.Failure) {
        switch failure {
        case .unreadable: self = .unreadable
        case .busy: self = .busy
        case .cancelled: self = .cancelled
        case .timeout: self = .timeout
        case .lost: self = .quarantined
        case .refused: self = .service(.malformedInput)
        }
    }
}

public enum ModelPreviewLoaders {
    #if os(Linux) || os(Android) || os(Windows)
    public static let system: ModelPreviewLoader = ModelPreviewHelperLoader(client: .shared)
    #else
    public static let system: ModelPreviewLoader = ModelPreviewRemote.shared
    #endif
}
