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
public enum ArchiveSource: ValueEquatable, Hashable {
    case resource(LocalFileArchiveMediaResource)

    fileprivate var file: LocalFileArchiveMediaResource {
        switch self {
        case let .resource(file): return file
        }
    }

    public func isValueEqual(to rhs: ArchiveSource) -> Bool { file.isEqual(to: rhs.file) }
    public func hash(into hasher: inout Hasher) { hasher.combine(file.id) }
    public var uniqueId: Int64 { file.randomId }

    public var contents: [URL] {
        let folder = URL(fileURLWithPath: file.path)
        guard file.isStagingDirectory else { return [folder] }
        return (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
    }

    public func destinationURL(run: UUID) -> URL {
        URL(fileURLWithPath: temporaryMediaFolder + "\(archiveNamePrefix)\(uniqueId)-\(run.uuidString).zip")
    }
}

private final class ArchiveStatusContext {
    let updates = ValuePromise<ArchiveStatus>(.none, ignoreRepeated: true)
    var status: ArchiveStatus = .none { didSet { updates.set(status) } }
    var run: (destination: URL, cancelled: Atomic<Bool>)?
    var handedOver = false

    func cancel() {
        guard let run else { return }
        _ = run.cancelled.swap(true)
        try? FileManager.default.removeItem(at: run.destination)
        self.run = nil
        status = .none
    }

    func start(_ source: ArchiveSource, reportingOn queue: Queue, keeping kept: Set<String>) {
        let destination = source.destinationURL(run: UUID())
        let cancelled = Atomic<Bool>(value: false)
        run = (destination, cancelled)
        status = .waiting
        let report: (ArchiveStatus) -> Void = { [weak self] status in
            queue.async {
                guard let self, self.run?.destination == destination else { return }
                self.status = status
            }
        }
        Queue.concurrentDefaultQueue().async {
            removeStaleArchives(keeping: kept)
            let contents = source.contents
            guard !contents.isEmpty else { return report(.fail(.zipFail)) }
            do {
                let finished = try ZipArchive.write(contents, to: destination, progress: { report(.progress($0)) }, isCancelled: { cancelled.with { $0 } })
                if finished, !cancelled.with({ $0 }) {
                    report(.done(destination))
                } else {
                    try? FileManager.default.removeItem(at: destination)
                }
            } catch {
                report(.fail(error as? ZipError ?? .zipFail))
            }
        }
    }
}

public class ArchiverContext {
    private let queue = Queue(name: "ArchiverContext")
    private var contexts: [ArchiveSource: ArchiveStatusContext] = [:]

    public init() {}

    public func remove(_ source: ArchiveSource) {
        queue.async { self.contexts[source]?.cancel() }
    }

    public func archive(_ source: ArchiveSource, startIfNeeded: Bool = false) -> Signal<ArchiveStatus, NoError> {
        let queue = self.queue
        return Signal { [weak self] subscriber in
            guard let self else { return EmptyDisposable }
            let context = self.contexts[source] ?? ArchiveStatusContext()
            self.contexts[source] = context
            if startIfNeeded, case let .done(url) = context.status, !FileManager.default.fileExists(atPath: url.path) {
                context.cancel()
            }
            if startIfNeeded, context.run == nil {
                if source.file.isStagingDirectory && (context.handedOver || !source.file.matchesStagingDirectory(bind: true)) {
                    subscriber.putNext(.fail(.zipFail))
                    return EmptyDisposable
                }
                let kept = Set(self.contexts.values.compactMap { $0.run?.destination.lastPathComponent })
                context.start(source, reportingOn: queue, keeping: kept)
            }
            return context.updates.get().start(next: subscriber.putNext)
        } |> runOn(queue)
    }

    public func fetch(_ source: ArchiveSource) -> Signal<ArchiveStatus, NoError> {
        archive(source, startIfNeeded: true) |> beforeNext { [weak self] status in
            guard case let .done(url) = status, source.file.isStagingDirectory,
                  let context = self?.contexts[source], context.run?.destination == url, !context.handedOver else { return }
            context.handedOver = true
            guard source.file.matchesStagingDirectory() else { return }
            try? FileManager.default.removeItem(atPath: source.file.path)
        }
    }
}

public let archiver: ArchiverContext = ArchiverContext()
