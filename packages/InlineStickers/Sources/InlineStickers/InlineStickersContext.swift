import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox
#if SHARE
#else
#endif

private final class InlineFileDataContext {
    public enum LoadState {
        case inited
        case loading
        case loaded
    }
    public var data: TelegramMediaFile?
    public var generation = 0
    public var request: Disposable?
    public var loadState: LoadState = .inited
    public let subscribers = Bag<(TelegramMediaFile?) -> Void>()
}

public func isDefaultStatusesPackId(_ reference: StickerPackReference?) -> Bool {
    if case let .id(id, _) = reference {
        if id == 773947703670341676 || id == 2964141614563343 {
            return true
        }
    }
    return reference == .iconStatusEmoji
}

extension StickerPackReference {
    public var id: Int64? {
        switch self {
        case let .id(id, _):
            return id
        default:
            return nil
        }
    }
}

public final class InlineStickersContext {
    
    private struct Key : Hashable {
        public enum Source : Int32 {
            case normal
            case status
        }
        public let fileId: Int64
        public let source: Source
        
    }
    
    private let engine: TelegramEngine
    private let unusedLimit: Int
    private var dataContexts: [Key : InlineFileDataContext] = [:]
    private var spareContexts: [InlineFileDataContext] = []
    private var unused: [Key : Int] = [:]
    private var unusedQueue: [(key: Key, order: Int)] = []
    private var unusedHead: Int = 0
    private var unusedOrder: Int = 0
    
    public init(postbox: Postbox, engine: TelegramEngine, unusedLimit: Int = 2048) {
        self.engine = engine
        self.unusedLimit = unusedLimit
    }
    
    private func markUnused(_ key: Key) {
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
    
    public func load(fileId: Int64, checkStatus: Bool = false) -> Signal<TelegramMediaFile?, NoError> {
        return Signal { subscriber in
            
            let key: Key = .init(fileId: fileId, source: checkStatus ? .status : .normal)
            
            let context = self.dataContexts[key] ?? self.spareContexts.popLast() ?? .init()
            
            if let file = context.data {
                subscriber.putNext(file)
            }

            let index = context.subscribers.add({ data in
                subscriber.putNext(data)
            })
            self.unused.removeValue(forKey: key)
            
            if context.loadState == .inited {
                self.dataContexts[key] = context
                context.loadState = .loading
                let signal = self.engine.stickers.resolveInlineStickers(fileIds: [fileId])
                |> deliverOnMainQueue
                let generation = context.generation
                context.request = signal.start(next: { [weak context] files in
                    guard let context, context.generation == generation else { return }
                    context.data = files[fileId]
                    context.loadState = .loaded
                    for subscriber in context.subscribers.copyItems() {
                        subscriber(context.data)
                    }
                })
            }

            let remove = {
                context.subscribers.remove(index)
                guard context.subscribers.isEmpty, self.dataContexts[key] === context else {
                    return
                }
                let request = context.request
                context.request = nil
                if context.loadState == .loaded {
                    self.markUnused(key)
                } else {
                    self.dataContexts.removeValue(forKey: key)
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
