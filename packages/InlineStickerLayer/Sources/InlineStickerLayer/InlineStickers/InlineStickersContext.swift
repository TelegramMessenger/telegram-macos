import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
#if SHARE
#else
#endif

private final class InlineFileDataContext {
    enum LoadState {
        case inited
        case loading
        case loaded(TelegramMediaFile)
        case missing(retryAt: TimeInterval)
    }
    var generation = 0
    var request: Disposable?
    var loadState: LoadState = .inited
    let subscribers = Bag<(TelegramMediaFile?) -> Void>()
}

public func isDefaultStatusesPackId(_ reference: StickerPackReference?) -> Bool {
    if case let .id(id, _) = reference {
        if id == 773947703670341676 || id == 2964141614563343 {
            return true
        }
    }
    return reference == .iconStatusEmoji
}

private final class InlineStickerBatcher {
    private final class PendingEntry {
        let subscribers = Bag<Subscriber<[Int64: TelegramMediaFile], NoError>>()
        var onEmpty: (() -> Void)?
    }

    private static let maximumBatchSize = 100
    private let resolveBatch: ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>
    private var pendingOrder: [Int64] = []
    private var pendingOrderSet: Set<Int64> = []
    private var pendingEntries: [Int64: PendingEntry] = [:]
    private var flushScheduled = false

    init(resolveBatch: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>) {
        self.resolveBatch = resolveBatch
    }

    func load(fileId: Int64) -> Signal<[Int64: TelegramMediaFile], NoError> {
        return Signal { subscriber in
            let entry: PendingEntry
            if let existing = self.pendingEntries[fileId] {
                entry = existing
            } else {
                entry = PendingEntry()
                self.pendingEntries[fileId] = entry
                if self.pendingOrderSet.insert(fileId).inserted {
                    self.pendingOrder.append(fileId)
                }
            }
            let token = entry.subscribers.add(subscriber)
            if !self.flushScheduled {
                self.flushScheduled = true
                Queue.mainQueue().justDispatch { [weak self] in
                    self?.flush()
                }
            }
            return ActionDisposable { [weak self] in
                let cancel = {
                    entry.subscribers.remove(token)
                    if entry.subscribers.isEmpty {
                        if let self, self.pendingEntries[fileId] === entry {
                            self.pendingEntries.removeValue(forKey: fileId)
                        } else {
                            entry.onEmpty?()
                        }
                    }
                }
                if Thread.isMainThread {
                    cancel()
                } else {
                    Queue.mainQueue().async(cancel)
                }
            }
        }
    }

    private func flush() {
        self.flushScheduled = false
        let order = self.pendingOrder
        let entries = self.pendingEntries
        self.pendingOrder.removeAll(keepingCapacity: true)
        self.pendingOrderSet.removeAll(keepingCapacity: true)
        self.pendingEntries.removeAll(keepingCapacity: true)

        var activeIds: [Int64] = []
        activeIds.reserveCapacity(entries.count)
        for id in order {
            if let entry = entries[id], !entry.subscribers.isEmpty {
                activeIds.append(id)
            }
        }
        guard !activeIds.isEmpty else { return }

        var offset = 0
        while offset < activeIds.count {
            let end = min(offset + Self.maximumBatchSize, activeIds.count)
            let chunk = Array(activeIds[offset ..< end])
            offset = end
            let chunkEntries = chunk.compactMap { id -> PendingEntry? in
                guard let entry = entries[id], !entry.subscribers.isEmpty else { return nil }
                return entry
            }
            guard !chunkEntries.isEmpty else { continue }
            let disposable = MetaDisposable()
            var remaining = chunkEntries.count
            var finished = false
            for entry in chunkEntries {
                entry.onEmpty = { [weak entry] in
                    entry?.onEmpty = nil
                    remaining -= 1
                    if remaining == 0 {
                        finished = true
                        disposable.dispose()
                    }
                }
            }
            let started = (self.resolveBatch(chunk) |> deliverOnMainQueue).start(next: { files in
                for entry in chunkEntries {
                    for subscriber in entry.subscribers.copyItems() {
                        subscriber.putNext(files)
                    }
                }
            }, completed: {
                finished = true
                for entry in chunkEntries {
                    entry.onEmpty = nil
                    for subscriber in entry.subscribers.copyItems() {
                        subscriber.putCompletion()
                    }
                }
                disposable.set(nil)
            })
            if finished {
                started.dispose()
            } else {
                disposable.set(started)
            }
        }
    }
}

public final class InlineStickersContext {
    private static let missRetryInterval: TimeInterval = 30
    
    private let resolve: (Int64) -> Signal<[Int64: TelegramMediaFile], NoError>
    private let now: () -> TimeInterval
    private let unusedLimit: Int
    private var dataContexts: [Int64 : InlineFileDataContext] = [:]
    private var spareContexts: [InlineFileDataContext] = []
    private var unused: [Int64 : Int] = [:]
    private var unusedQueue: [(key: Int64, order: Int)] = []
    private var unusedHead: Int = 0
    private var unusedOrder: Int = 0
    
    public init(postbox _: Postbox, engine: TelegramEngine, unusedLimit: Int = 2048) {
        self.unusedLimit = unusedLimit
        self.now = { ProcessInfo.processInfo.systemUptime }
        let batcher = InlineStickerBatcher { fileIds in
            engine.stickers.resolveInlineStickers(fileIds: fileIds)
        }
        self.resolve = { fileId in
            batcher.load(fileId: fileId)
        }
    }

    init(unusedLimit: Int, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, resolve: @escaping (Int64) -> Signal<[Int64: TelegramMediaFile], NoError>) {
        self.now = now
        self.resolve = resolve
        self.unusedLimit = unusedLimit
    }

    static func batched(unusedLimit: Int, now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }, resolveBatch: @escaping ([Int64]) -> Signal<[Int64: TelegramMediaFile], NoError>) -> InlineStickersContext {
        let batcher = InlineStickerBatcher(resolveBatch: resolveBatch)
        return InlineStickersContext(unusedLimit: unusedLimit, now: now, resolve: { fileId in
            batcher.load(fileId: fileId)
        })
    }
    
    private func markUnused(_ key: Int64) {
        self.unusedOrder += 1
        self.unused[key] = self.unusedOrder
        self.unusedQueue.append((key, self.unusedOrder))
        while self.unused.count + self.spareContexts.count > self.unusedLimit, self.unusedHead < self.unusedQueue.count {
            if !self.spareContexts.isEmpty {
                self.spareContexts.removeLast()
                continue
            }
            let oldest = self.unusedQueue[self.unusedHead]
            self.unusedHead += 1
            guard self.unused[oldest.key] == oldest.order else {
                continue
            }
            self.unused.removeValue(forKey: oldest.key)
            if self.dataContexts[oldest.key]?.subscribers.isEmpty == true {
                self.dataContexts.removeValue(forKey: oldest.key)
            }
        }
        if self.unusedQueue.count - self.unusedHead > self.unused.count * 2 + 1024 {
            self.unusedQueue = self.unused.map { (key: $0.key, order: $0.value) }.sorted(by: { $0.order < $1.order })
            self.unusedHead = 0
        } else if self.unusedHead > 1024, self.unusedHead * 2 > self.unusedQueue.count {
            self.unusedQueue.removeFirst(self.unusedHead)
            self.unusedHead = 0
        }
    }
    
    public func load(fileId: Int64, checkStatus _: Bool = false) -> Signal<TelegramMediaFile?, NoError> {
        return Signal { subscriber in
            let context = self.dataContexts[fileId] ?? self.spareContexts.popLast() ?? .init()
            
            let index = context.subscribers.add({ data in
                subscriber.putNext(data)
            })
            self.unused.removeValue(forKey: fileId)
            
            switch context.loadState {
            case let .loaded(file):
                subscriber.putNext(file)
            case let .missing(retryAt) where self.now() < retryAt:
                subscriber.putNext(nil)
            case .loading:
                break
            case .inited, .missing:
                self.dataContexts[fileId] = context
                context.loadState = .loading
                context.generation &+= 1
                context.request?.dispose()
                let signal = self.resolve(fileId)
                |> deliverOnMainQueue
                let generation = context.generation
                context.request = signal.start(next: { [weak context, now = self.now] files in
                    guard let context, context.generation == generation else { return }
                    let file = files[fileId]
                    if let file {
                        context.loadState = .loaded(file)
                    } else {
                        context.loadState = .missing(retryAt: now() + Self.missRetryInterval)
                    }
                    for subscriber in context.subscribers.copyItems() {
                        subscriber(file)
                    }
                })
            }

            let remove = {
                context.subscribers.remove(index)
                guard context.subscribers.isEmpty, self.dataContexts[fileId] === context else {
                    return
                }
                let request = context.request
                context.request = nil
                switch context.loadState {
                case .loaded, .missing:
                    self.markUnused(fileId)
                case .inited, .loading:
                    self.dataContexts.removeValue(forKey: fileId)
                    context.generation &+= 1
                    context.loadState = .inited
                    if self.unused.count + self.spareContexts.count < self.unusedLimit {
                        self.spareContexts.append(context)
                    }
                }
                request?.dispose()
            }
            return ActionDisposable {
                if Thread.isMainThread {
                    remove()
                } else {
                    Queue.mainQueue().async(remove)
                }
            }
        } |> runOn(Queue.mainQueue())
    }
    
}
