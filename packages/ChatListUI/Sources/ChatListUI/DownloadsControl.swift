import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramMedia
import TelegramContext
import TelegramUtils
import TelegramMediaImages

import InputDataUI
import LoomCore
import LoomUI


final class DownloadsControl {
    private let unseenDisposable = MetaDisposable()

    func markSeen(context: any AccountContextProtocol, wait: Double?) {
        if let wait {
            unseenDisposable.set((context.engine.markRecentDownloadsSeen() |> delay(wait, queue: .mainQueue())).start())
        } else {
            unseenDisposable.set(nil)
        }
    }

    deinit {
        unseenDisposable.dispose()
    }

    func update(_ state: DownloadsSummary.State, context: any AccountContextProtocol, screen: LoomEmbeddedScreen, animated: Bool) {
        let snapshot: Value
        switch state {
        case let .downloading(loaded, total, messages):
            snapshot = .record(["mode": "active", "count": .int(messages.count), "loaded": .double(loaded), "total": .double(total)])
        case let .hasUnseen(messages):
            let sizes = messages.map { Value.int(Int(($0.anyMedia as? TelegramMediaFile)?.size ?? 0)) }
            snapshot = .record(["mode": "unseen", "count": .int(messages.count), "sizes": .list(sizes)])
        case .empty:
            snapshot = .record(["mode": "empty", "count": 0])
        }
        let scale = screen.view.window?.backingScaleFactor ?? context.window.backingScaleFactor
        screen.view.runtime.handle("update", [snapshot, .double(Double(scale)), .bool(animated)])
    }

}

public final class DownloadsSummary {
    
    private let fetchManager: FetchManagerImpl
    private let context: any AccountContextProtocol
    
    public enum State: Equatable {
        case empty
        case downloading(bytesLoaded: Double, totalBytes: Double, messages: [Message])
        case hasUnseen([Message])
        
        public var isEmpty: Bool {
            switch self {
            case .empty:
                return true
            case let .downloading(bytesLoaded, totalBytes, msgs):
                return msgs.isEmpty || bytesLoaded == totalBytes
            case let .hasUnseen(msgs):
                return msgs.isEmpty
            }
        }
    }
    
    private let stateValue: Promise<State> = Promise()
    public var state: Signal<State, NoError> {
        return stateValue.get() |> deliverOnMainQueue
    }
    
    private static func messageId(_ entry: FetchManagerEntrySummary) -> MessageId? {
        switch entry.id.locationKey {
        case let .messageId(messageId):
            return messageId
        default:
            return nil
        }
    }

    public init(_ fetchManager: FetchManagerImpl, context: any AccountContextProtocol) {
        self.fetchManager = fetchManager
        self.context = context
        initialize()
    }
    
    public func initialize() {
        
        let engine = self.context.engine
        
        let entriesWithFetchStatuses = Signal<[(entry: FetchManagerEntrySummary, progress: Double)], NoError> { subscriber in
            let queue = Queue()
            final class StateHolder {
                final class EntryContext {
                    var entry: FetchManagerEntrySummary
                    var isRemoved: Bool = false
                    var statusDisposable: Disposable?
                    var status: MediaResourceStatus?
                    
                    init(entry: FetchManagerEntrySummary) {
                        self.entry = entry
                    }
                    
                    deinit {
                        self.statusDisposable?.dispose()
                    }
                }
                
                let queue: Queue
                
                var entryContexts: [FetchManagerLocationEntryId: EntryContext] = [:]
                
                let state = Promise<[(entry: FetchManagerEntrySummary, progress: Double)]>()
                
                init(queue: Queue) {
                    self.queue = queue
                }
                
                func update(engine: TelegramEngine, entries: [FetchManagerEntrySummary]) {
                    if entries.isEmpty {
                        self.entryContexts.removeAll()
                    } else {
                        for entry in entries {
                            let context: EntryContext
                            if let current = self.entryContexts[entry.id] {
                                context = current
                            } else {
                                context = EntryContext(entry: entry)
                                self.entryContexts[entry.id] = context
                            }
                            
                            context.entry = entry
                            
                            if context.isRemoved {
                                context.isRemoved = false
                                context.status = nil
                                context.statusDisposable?.dispose()
                                context.statusDisposable = nil
                            }
                        }
                        
                        for (_, context) in self.entryContexts {
                            if !entries.contains(where: { $0.id == context.entry.id }) {
                                context.isRemoved = true
                            }
                            
                            if context.statusDisposable == nil {
                                context.statusDisposable = (engine.downloadResourceStatus(context.entry.resourceReference.resource)
                                |> deliverOn(self.queue)).start(next: { [weak self, weak context] status in
                                    guard let strongSelf = self, let context = context else {
                                        return
                                    }
                                    if context.status != status {
                                        context.status = status
                                        strongSelf.notifyUpdatedIfReady()
                                    }
                                })
                            }
                        }
                    }
                    
                    self.notifyUpdatedIfReady()
                }
                
                func notifyUpdatedIfReady() {
                    var result: [(entry: FetchManagerEntrySummary, progress: Double)] = []
                    loop: for (_, context) in self.entryContexts {
                        guard let status = context.status else {
                            return
                        }
                        let progress: Double
                        switch status {
                        case .Local:
                            progress = 1.0
                        case .Remote:
                            if context.isRemoved {
                                continue loop
                            }
                            progress = 0.0
                        case let .Paused(value):
                            progress = Double(value)
                        case let .Fetching(_, value):
                            progress = Double(value)
                        }
                        result.append((context.entry, progress))
                    }
                    self.state.set(.single(result))
                }
            }
            let holder = QueueLocalObject<StateHolder>(queue: queue, generate: {
                return StateHolder(queue: queue)
            })
            let entriesDisposable = self.fetchManager.entriesSummary.start(next: { entries in
                holder.with { holder in
                    holder.update(engine: engine, entries: entries)
                }
            })
            let holderStateDisposable = MetaDisposable()
            holder.with { holder in
                holderStateDisposable.set(holder.state.get().start(next: { state in
                    subscriber.putNext(state)
                }))
            }
            
            return ActionDisposable {
                entriesDisposable.dispose()
                holderStateDisposable.dispose()
            }
        }
        
        let entries = Promise<[(entry: FetchManagerEntrySummary, progress: Double)]>()
        entries.set(entriesWithFetchStatuses)

        let source = LoomScreenSource.bundled(id: "chatlist.downloads-policy", bundle: .module)
        guard let document = try? source.bundledDocument() else { return }
        let policy = LoomRuntime(document: document, trust: .app)
        let downloadingMessages = entries.get()
        |> map { Set($0.compactMap { DownloadsSummary.messageId($0.entry) }) }
        |> distinctUntilChanged
        |> mapToSignal { ids in engine.downloadMessages(ids) |> map { (ids: ids, messages: $0) } }

        let combined = combineLatest(queue: .mainQueue(), entries.get(), engine.recentDownloadSnapshot(), downloadingMessages)
        let stateSignal: Signal<State, NoError> = (combined |> map { entries, recent, downloading -> State? in
            let resources: [Value] = entries.map { item in
                ["size": item.entry.resourceReference.resource.size.map { .int(Int($0)) } ?? .null, "progress": .double(item.progress)]
            }
            policy.handle("summary", [.list(resources), .list(recent.map { .bool($0.isSeen) })])
            guard case let .record(summary) = policy.value(of: "result") else { return nil }
            switch summary["mode"]?.asString {
            case "active":
                let ids = entries.compactMap { DownloadsSummary.messageId($0.entry) }
                guard Set(ids) == downloading.ids, let loaded = summary["loaded"]?.asDouble, let total = summary["total"]?.asDouble else { return nil }
                return .downloading(bytesLoaded: loaded, totalBytes: total, messages: ids.compactMap { downloading.messages[$0] })
            case "unseen":
                let messages = (summary["indices"]?.asList ?? []).compactMap { value -> Message? in
                    guard let index = value.asInt, recent.indices.contains(index) else { return nil }
                    return recent[index].message
                }
                return .hasUnseen(messages)
            default:
                return .empty
            }
        }
        |> filter { $0 != nil }
        |> map { $0! }
        |> distinctUntilChanged
        |> mapToThrottled { state -> Signal<State, NoError> in
            return .single(state) |> then(Signal<State, NoError>.complete() |> delay(1.0 / 30.0, queue: .mainQueue()))
        }
        |> deliverOnMainQueue)

        
        self.stateValue.set(stateSignal)
        
    }
}
