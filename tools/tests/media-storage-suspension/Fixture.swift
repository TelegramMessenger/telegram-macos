import Foundation
import SwiftSignalKit

public struct MediaResourceId: Hashable {
    public let stringRepresentation: String
    public init(_ id: String) { stringRepresentation = id }
}

public protocol MediaResource: AnyObject {
    var id: MediaResourceId { get }
    var size: Int64? { get }
    func isEqual(to other: MediaResource) -> Bool
}

public protocol CachedMediaResourceRepresentation {
    var uniqueId: String { get }
    var keepDuration: CachedMediaRepresentationKeepDuration { get }
    func isEqual(to other: CachedMediaResourceRepresentation) -> Bool
}

public enum CachedMediaRepresentationKeepDuration {
    case general
    case shortLived
}

public struct ResourceStorePaths {
    let partial: String
    let complete: String
}

public struct MediaResourceData {
    public let path: String
    public let offset: Int64
    public let size: Int64
    public let complete: Bool
}

public enum CachedMediaResourceRepresentationResult {
    case reset
    case data(Data)
    case done
    case temporaryPath(String)
    case tempFile(TempBoxFile)
}

public final class TempBoxFile {
    public let path: String
    public init(path: String) { self.path = path }
}

final class TempBox {
    static let shared = TempBox()
    func dispose(_ file: TempBoxFile) { try? FileManager.default.removeItem(atPath: file.path) }
}

func postboxLog(_ what: @autoclosure () -> String) {}

func fileSize(_ path: String) -> Int64? {
    return (try? FileManager.default.attributesOfItem(atPath: path)[.size] as? NSNumber)?.int64Value
}

final class ManagedFile {
    enum Mode { case readwrite, append }
    let handle: FileHandle
    init?(queue: Queue, path: String, mode: Mode) {
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        guard let handle = FileHandle(forWritingAtPath: path) else { return nil }
        self.handle = handle
        if mode == .append { handle.seekToEndOfFile() }
    }
    deinit { handle.closeFile() }
    func truncate(count: Int) { handle.truncateFile(atOffset: UInt64(count)) }
    func write(_ bytes: UnsafePointer<UInt8>, count: Int) { handle.write(Data(bytes: bytes, count: count)) }
    func write(_ data: Data) -> Int { handle.write(data); return data.count }
    func getSize() -> Int64? { return Int64(handle.seekToEndOfFile()) }
}

final class FixtureStorageBox {
    func update(id: Data, size: Int64) {}
    func get(ids: [Data]) -> Signal<[Data], NoError> { return .single([]) }
}

private final class FixtureCleanup {
    func touch(paths: [String]) {}
}

public enum ResourceDataRequestOption {
    case complete(waitUntilFetchStatus: Bool)
    case incremental(waitUntilFetchStatus: Bool)
}

public enum MediaResourceStatus: Equatable {
    case Remote(progress: Float)
    case Local
}

private final class ResourceStatusContext {
    var status: MediaResourceStatus?
    let subscribers = Bag<(MediaResourceStatus) -> Void>()
    let disposable: Disposable

    init(disposable: Disposable) {
        self.disposable = disposable
    }
}

private final class FixtureFileContext {
    func cancelFullRangeFetches() {}
    func internalStore(data: Data, range: Range<Int64>) {}
    func data(range: Range<Int64>, incremental: Bool, waitUntilAfterInitialFetch: Bool, next: @escaping (MediaResourceData) -> Void) -> Disposable { EmptyDisposable }
    func status(next: @escaping (MediaResourceStatus) -> Void, completed: @escaping () -> Void, size: Int64?) -> Disposable { EmptyDisposable }
}

__CONTEXTS__

public final class MediaBox {
    public let basePath: String
    public let dataQueue = Queue(name: "SuspensionTest.Data")
    private let concurrentQueue = Queue(name: "SuspensionTest.Concurrent")
    private let statusQueue = Queue(name: "SuspensionTest.Status")
    private var statusContexts: [MediaResourceId: ResourceStatusContext] = [:]
    private let didRemoveResourcesPipe = ValuePipe<Void>()
    private let purgeJournal: MediaBoxPurgeJournal
    private let timeBasedCleanup = FixtureCleanup()
    let storageBox = FixtureStorageBox()
    let cacheStorageBox = FixtureStorageBox()
    private let resourceStorageAccess = MediaBoxResourceAccess()
    public let encryption = MediaBoxEncryption()
    private var cachedRepresentationContexts: [CachedMediaResourceRepresentationKey: CachedMediaResourceRepresentationContext] = [:]
    private var fileContexts: [MediaResourceId: FixtureFileContext] = [:]
    public let wrappedFetchCachedResourceRepresentation = Promise<(MediaResource, CachedMediaResourceRepresentation) -> Signal<CachedMediaResourceRepresentationResult, NoError>>()

    public init(basePath: String, isMainProcess: Bool) {
        self.basePath = basePath
        self.purgeJournal = MediaBoxPurgeJournal(directory: basePath + "/.purge-journal")
        for suffix in ["", "/cache", "/short-cache"] {
            try! FileManager.default.createDirectory(atPath: basePath + suffix, withIntermediateDirectories: true)
        }
        if isMainProcess {
            self.finishPendingPurges()
        }
    }

    private func fileContext(for id: MediaResourceId) -> (FixtureFileContext, () -> Void)? { nil }

    private func storePathsForId(_ id: MediaResourceId) -> ResourceStorePaths {
        return ResourceStorePaths(partial: basePath + "/" + id.stringRepresentation + "_partial", complete: basePath + "/" + id.stringRepresentation)
    }

    private func cachedRepresentationPathsForId(_ id: String, representationId: String, keepDuration: CachedMediaRepresentationKeepDuration) -> ResourceStorePaths {
        let directory = basePath + (keepDuration == .general ? "/cache/" : "/short-cache/")
        return ResourceStorePaths(partial: directory + id + "_partial:" + representationId, complete: directory + id + ":" + representationId)
    }

__METHODS__
}
