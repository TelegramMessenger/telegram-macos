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
    
    private let postbox: Postbox
    private let engine: TelegramEngine
    private let unusedLimit: Int
    private var dataContexts: [Key : InlineFileDataContext] = [:]
    private var unused: [Key : Int] = [:]
    private var unusedQueue: [(key: Key, order: Int)] = []
    private var unusedHead: Int = 0
    private var unusedOrder: Int = 0
    
    public init(postbox: Postbox, engine: TelegramEngine, unusedLimit: Int = 2048) {
        self.postbox = postbox
        self.engine = engine
        self.unusedLimit = unusedLimit
    }
    
    var storedCount: Int {
        return self.dataContexts.count
    }
    
    private func markUnused(_ key: Key) {
        self.unusedOrder += 1
        self.unused[key] = self.unusedOrder
        self.unusedQueue.append((key, self.unusedOrder))
        while self.unused.count > self.unusedLimit, self.unusedHead < self.unusedQueue.count {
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
            
            let context = self.dataContexts[key] ?? .init()
            
            if let file = context.data {
                subscriber.putNext(file)
            }

            let index = context.subscribers.add({ data in
                subscriber.putNext(data)
            })
            self.unused.removeValue(forKey: key)
            
            var disposable: Disposable?
            
            if self.dataContexts[key] == nil || self.dataContexts[key]?.loadState == .inited {
               
                context.loadState = .loading
                
                let signal = self.engine.stickers.resolveInlineStickers(fileIds: [fileId])
                |> deliverOnMainQueue
                
                disposable = signal.start(next: { file in
                    
                    let current = file[fileId]
                    
                    context.data = current
                    context.loadState = .loaded
                    for subscriber in context.subscribers.copyItems() {
                        subscriber(context.data)
                    }
                    guard self.dataContexts[key] == nil || self.dataContexts[key] === context else {
                        return
                    }
                    self.dataContexts[key] = context
                    if context.subscribers.isEmpty {
                        self.markUnused(key)
                    }
                })
            }
            self.dataContexts[key] = context

            let remove = {
                context.subscribers.remove(index)
                guard context.subscribers.isEmpty, self.dataContexts[key] === context else {
                    return
                }
                if context.loadState != .loaded {
                    context.loadState = .inited
                    disposable?.dispose()
                }
                self.markUnused(key)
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
