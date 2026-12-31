import Foundation
import PlatformServices
import SwiftSignalKit
import TelegramMediaResources

public final class PendingVideoRenderInfo {
    public let source: String?
    public let duration: Double
    public let dimensions: CGSize
    public let hasAudio: Bool
    private let lock = NSCondition()
    private var making: Thread?
    private var make: (() -> Data?)?
    private var made: Data?

    public init(duration: Double, dimensions: CGSize, hasAudio: Bool, source: String? = nil, frame: @escaping () -> Data?) {
        self.source = source
        self.duration = duration
        self.dimensions = dimensions
        self.hasAudio = hasAudio
        make = frame
    }

    public var frame: Data? {
        lock.lock()
        defer { lock.unlock() }
        while let making, making !== Thread.current { lock.wait() }
        guard let make else { return made }
        self.make = nil
        making = Thread.current
        lock.unlock()
        let frame = make()
        lock.lock()
        made = frame
        making = nil
        lock.broadcast()
        return frame
    }
}

public enum PendingVideoRenderEvent {
    public static let minimumStreamingSize: Int64 = 10 * 1024 * 1024
    public static func hasBody(size: Int64, headerSize: Int64) -> Bool { size > max(minimumStreamingSize, headerSize) }
    case progress(path: String, size: Int64, headerSize: Int64)
    case completed(Bool)
}

public final class PendingVideoRenders {
    public static let shared = PendingVideoRenders()

    public init() {}

    private final class Entry {
        let info: PendingVideoRenderInfo
        let result = Promise<Bool>()
        let events = Promise<PendingVideoRenderEvent>()
        let disposable = MetaDisposable()
        var finished = false
        var delivered = false
        var file: PlatformMovieFile?
        var streaming: String?

        init(info: PendingVideoRenderInfo) {
            self.info = info
        }

        func finish(_ success: Bool) {
            guard !finished else { return }
            finished = true
            events.set(.single(.completed(success)))
            result.set(.single(success))
        }
    }

    private let lock = NSRecursiveLock()
    private var entries: [String: Entry] = [:]

    public func add(path: String, info: PendingVideoRenderInfo, rendering: Signal<PendingVideoRenderEvent, NoError>) {
        add(path: path, info: info) { _ in rendering }
    }

    public func add(path: String, info: PendingVideoRenderInfo, render: (_ deliver: @escaping (PlatformMovieFile) -> Bool) -> Signal<PendingVideoRenderEvent, NoError>) {
        let entry = Entry(info: info)
        let destination = URL(fileURLWithPath: path)
        let rendering = render { [weak self, weak entry] file in
            guard let self, let entry else { return false }
            return self.lock.withLock {
                guard self.entries[path] === entry, !entry.finished, entry.file == nil,
                      entry.streaming.map({ Platform.current.regularFiles.sameFile($0, file.identity) }) ?? true,
                      let moved = file.move(to: destination) else { return false }
                entry.file = moved
                entry.delivered = true
                return true
            }
        }
        lock.lock()
        let previous = entries.updateValue(entry, forKey: path)
        if let previous, !previous.finished, previous.delivered { previous.file?.discard() }
        if info.source == nil { entry.file = PlatformMovieFile(destination) }
        updateStreamingVideoHeaderSize(nil, path: path)
        previous?.finish(false)
        guard entries[path] === entry, !entry.finished else {
            lock.unlock()
            previous?.disposable.dispose()
            return
        }
        entry.disposable.set(rendering.start(next: { [weak self, weak entry] event in
            guard let self, let entry else { return }
            self.lock.lock()
            guard self.entries[path] === entry, !entry.finished else {
                self.lock.unlock()
                return
            }
            switch event {
            case let .progress(source, size, headerSize):
                guard headerSize > 0, headerSize <= Int64(Int32.max), size >= headerSize else {
                    entry.finish(false)
                    self.lock.unlock()
                    Queue.concurrentDefaultQueue().async { entry.disposable.dispose() }
                    return
                }
                if entry.streaming == nil, PendingVideoRenderEvent.hasBody(size: size, headerSize: headerSize) {
                    entry.streaming = PlatformMovieFile(URL(fileURLWithPath: source))?.identity
                }
                updateStreamingVideoHeaderSize(headerSize, path: path)
                entry.events.set(.single(event))
            case let .completed(success):
                if success, entry.file == nil { entry.file = PlatformMovieFile(destination) }
                entry.finish(success && (entry.file?.isCurrent ?? !entry.delivered))
            }
            self.lock.unlock()
        }, completed: { [weak self, weak entry] in
            guard let self, let entry else { return }
            self.lock.lock()
            if self.entries[path] === entry { entry.finish(false) }
            self.lock.unlock()
            entry.disposable.dispose()
        }))
        lock.unlock()
        previous?.disposable.dispose()
    }

    public func info(for path: String) -> PendingVideoRenderInfo? {
        lock.withLock { entries[path]?.info }
    }

    public func bytes(of path: String) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        if entries[path]?.finished == false { return -1 }
        return PlatformFiles.size(URL(fileURLWithPath: path)) ?? 0
    }

    public func result(for path: String) -> Signal<Bool, NoError>? {
        lock.withLock { entries[path].map { $0.result.get() |> take(1) } }
    }

    public func upload(for path: String) -> (events: Signal<PendingVideoRenderEvent, NoError>, accepts: (String, Bool) -> Bool)? {
        lock.withLock {
            guard let entry = entries[path] else { return nil }
            return (entry.events.get(), { [weak self] identity, complete in
                guard let self else { return false }
                return self.lock.withLock {
                    guard self.entries[path] === entry else { return false }
                    if complete { return entry.file?.identity == identity }
                    return entry.streaming.map { Platform.current.regularFiles.sameFile($0, identity) } == true
                }
            })
        }
    }

    public func cancel(path: String) {
        lock.lock()
        let removed = entries.removeValue(forKey: path)
        updateStreamingVideoHeaderSize(nil, path: path)
        removed?.file?.discard()
        removed?.finish(false)
        lock.unlock()
        removed?.disposable.dispose()
    }
}
