import Foundation
import PlatformServices

public struct FrameSourceMediaBatch: Equatable, Sendable {
    public let rowBytes: Int
    public let bytes: Data
    public let count: Int
    public let isLast: Bool
    public let discoveredFrames: Int?

    public init(rowBytes: Int, bytes: Data, count: Int, isLast: Bool, discoveredFrames: Int?) {
        (self.rowBytes, self.bytes, self.count, self.isLast, self.discoveredFrames) = (rowBytes, bytes, count, isLast, discoveredFrames)
    }
}

public struct FrameSourceBackendError: Error, Equatable, Sendable {
    public let reason: FrameSourceFailure
    public let retryable: Bool

    public init(_ reason: FrameSourceFailure, retryable: Bool) {
        (self.reason, self.retryable) = (reason, retryable)
    }
}

public protocol FrameSourceMediaSession: AnyObject {
    var info: FrameSourceInfo { get }
    func render(first: Int, count: Int, step: Int, width: Int32, height: Int32, bytesPerRow: Int32,
                completion: @escaping (Result<FrameSourceMediaBatch, FrameSourceBackendError>) -> Void) -> (() -> Void)?
    func close()
}

public protocol FrameSourceMediaBackend: AnyObject {
    func open(kind: FrameSourceKind, data: Data, path: String?,
              completion: @escaping (Result<FrameSourceMediaSession, FrameSourceBackendError>) -> Void) -> (() -> Void)?
}

public enum FrameSourceMediaHooks {
    private static let lock = NSLock()
    private static var mediaBackend: FrameSourceMediaBackend?
    public static var backend: FrameSourceMediaBackend? { lock.withLock { mediaBackend } }
    public static func install(_ backend: FrameSourceMediaBackend?) {
        lock.withLock { mediaBackend = backend }
    }
}
