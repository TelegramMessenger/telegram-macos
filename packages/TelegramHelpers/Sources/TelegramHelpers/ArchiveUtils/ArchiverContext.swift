import Foundation
import Strings
import ZipArchive
import SwiftSignalKit
import TelegramMediaResources

private let archiveNamePrefix = "tarchive-"

private func removeStaleArchives(keeping kept: Set<String>) {
    let folder = temporaryMediaFolder
    let limit = Date().addingTimeInterval(-24 * 60 * 60)
    let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    for name in names where name.hasPrefix(archiveNamePrefix) && name.hasSuffix(".zip") && !kept.contains(name) {
        let attributes = try? FileManager.default.attributesOfItem(atPath: folder + name)
        guard attributes?[.type] as? FileAttributeType == .typeRegular, let modified = attributes?[.modificationDate] as? Date, modified < limit else { continue }
        try? FileManager.default.removeItem(atPath: folder + name)
    }
}

public enum ArchiveStatus : Equatable {
    case none
    case waiting
    case done(URL)
    case fail(ZipError)
    case progress(Double)
}
public enum ArchiveSource : ValueEquatable, Hashable {
    public func isValueEqual(to rhs: ArchiveSource) -> Bool {
        switch self {
        case let .resource(lhsResource):
            if case let .resource(rhsResource) = rhs {
                return lhsResource.isEqual(to: rhsResource)
            } else {
                return false
            }
        }
    }
    
    public var contents:[URL] {
        switch self {
        case let .resource(resource):
            if resource.path.contains("tg_temp_archive_") {
                let files = try? FileManager.default.contentsOfDirectory(at: URL(fileURLWithPath: resource.path), includingPropertiesForKeys: nil, options: FileManager.DirectoryEnumerationOptions.skipsHiddenFiles)
                return files ?? [URL(fileURLWithPath: resource.path)]
            }
            return [URL(fileURLWithPath: resource.path)]
        }
    }
    
    
    public func hash(into hasher: inout Hasher) {
        switch self {
        case let .resource(resource):
            hasher.combine(resource.id)
        }
    }
    
    public func destinationURL(run: UUID) -> URL {
        return URL(fileURLWithPath: temporaryMediaFolder + "\(archiveNamePrefix)\(self.uniqueId)-\(run.uuidString).zip")
    }
    
    
    public var uniqueId: Int64 {
        switch self {
        case .resource(let resource):
            return resource.randomId
        }
    }
    
    case resource(LocalFileArchiveMediaResource)
}

private final class Archiver {
    private let status: ValuePromise<ArchiveStatus> = ValuePromise(.waiting, ignoreRepeated: true)
    var statusSignal:Signal<ArchiveStatus, NoError> {
        return status.get()
    }
    let destination: URL
    private let source: ArchiveSource
    private let queue: Queue
    private let cancelled = Atomic<Bool>(value: false)
    init(source : ArchiveSource, queue: Queue) {
        self.queue = queue
        self.source = source
        self.destination = source.destinationURL(run: UUID())
    }
    
    func cancel() {
        _ = cancelled.swap(true)
        try? FileManager.default.removeItem(at: destination)
    }
    
    func start(keeping destinations: [URL]) {
        let kept = Set(destinations.map { $0.lastPathComponent })
        let destination = self.destination
        let source = self.source
        let cancelled = self.cancelled
        queue.async { [weak status] in
            guard let status = status else {return}
            removeStaleArchives(keeping: kept)
            let contents = source.contents
            if !contents.isEmpty {
                do {
                    let isFinished = try ZipArchive.write(contents, to: destination, progress: { progress in
                        status.set(.progress(progress))
                    }, isCancelled: { cancelled.with { $0 } })
                    if isFinished, !cancelled.with({ $0 }) {
                        status.set(.done(destination))
                    } else {
                        try? FileManager.default.removeItem(at: destination)
                    }
                } catch {
                    if let error = error as? ZipError {
                        status.set(.fail(error))
                    }
                }
            } else {
                status.set(.fail(.zipFail))
            }
        }
        
    }
}
private final class ArchiveStatusContext {
    var status: ArchiveStatus = .none
    let subscribers = Bag<(ArchiveStatus) -> Void>()
}
public class ArchiverContext {
    private let queue = Queue(name: "ArchiverContext")
    private var contexts: [ArchiveSource: Archiver] = [:]
    private let archiveQueue: Queue = Queue.concurrentDefaultQueue()
    private var statusContexts: [ArchiveSource: ArchiveStatusContext] = [:]
    private var statusesDisposable:[ArchiveSource : Disposable] = [:]
    public init() {
    }
    
    deinit {
        self.queue.sync {
            self.contexts.removeAll()
            for status in statusesDisposable {
                status.value.dispose()
            }
        }
    }
    
    public func remove(_ source: ArchiveSource) {
        queue.async {
            self.contexts.removeValue(forKey: source)?.cancel()
            self.statusesDisposable[source]?.dispose()
        }
    }
    
    public func archive(_ source: ArchiveSource, startIfNeeded: Bool = false) -> Signal<ArchiveStatus, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let `self` = self else { return EmptyDisposable }
            if self.statusContexts[source] == nil {
                self.statusContexts[source] = ArchiveStatusContext()
            }
            
            let statusContext = self.statusContexts[source]!
            
            let index = statusContext.subscribers.add({ status in
                subscriber.putNext(status)
            })
            
            if startIfNeeded, case let .done(url) = statusContext.status, !FileManager.default.fileExists(atPath: url.path) {
                self.contexts.removeValue(forKey: source)
                self.statusesDisposable[source]?.dispose()
            }
            
            if self.contexts[source] == nil, startIfNeeded {
                let archiver = Archiver(source: source, queue: self.archiveQueue)
                self.contexts[source] = archiver
                self.statusesDisposable[source] = (archiver.statusSignal |> deliverOn(queue)).start(next: { status in
                    statusContext.status = status
                    for subscriber in statusContext.subscribers.copyItems() {
                        subscriber(statusContext.status)
                    }
                }, completed: {
                    subscriber.putCompletion()
                })
                archiver.start(keeping: self.contexts.values.map { $0.destination })
            } else {
                for subscriber in statusContext.subscribers.copyItems() {
                    subscriber(statusContext.status)
                }
            }
            
            return ActionDisposable {
                self.queue.async {
                    if let current = self.statusContexts[source] {
                        current.subscribers.remove(index)
                    }
                }
            }
        } |> runOn(queue)
    }

}

public let archiver: ArchiverContext = ArchiverContext()
