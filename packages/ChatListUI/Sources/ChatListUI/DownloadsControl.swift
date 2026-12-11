import Foundation
import TGUIKit
import SwiftSignalKit
import Postbox
import TelegramCore
import FetchManager
import Cocoa
import Localization
import TelegramContext
import TelegramUtils
import TelegramMediaImages
import MediaFetchPolicy
import MediaFileSaving
import InputDataUI
import LoomCore
import LoomUI


public final class DownloadsControlArguments {
    public let open:()->Void
    public let navigate:(MessageId)->Void
    public init(open: @escaping()->Void, navigate: @escaping(MessageId)->Void) {
        self.open = open
        self.navigate = navigate
    }
}

final class DownloadsControl {
    private let screen: LoomEmbeddedScreen
    private let unseenDisposable = MetaDisposable()
    private var open: (() -> Void)?

    var view: LoomView { screen.view }

    init?(frame: NSRect, context: any AccountContextProtocol) {
        guard let environment = (context as? LoomUIContextProviding)?.loomUI,
              let screen = LoomEmbeddedScreen(.bundled(id: "chatlist.downloads-capsule", bundle: .module), environment: environment, account: context, frame: frame) else { return nil }
        self.screen = screen
        screen.onEvent = { [weak self] event, _ in
            if event == "open" { self?.open?() }
        }
    }

    deinit {
        unseenDisposable.dispose()
    }

    func update(_ state: DownloadsSummary.State, context: any AccountContextProtocol, arguments: DownloadsControlArguments, animated: Bool) {
        open = arguments.open
        let status: String
        let downloading: Bool
        switch state {
        case let .downloading(bytesLoaded, totalBytes, _):
            status = String.prettySized(with: Int(bytesLoaded), forceDecimal: true) + " / " + String.prettySized(with: Int(totalBytes))
            downloading = true
            unseenDisposable.set(nil)
        case let .hasUnseen(messages):
            let size = messages.reduce(Int64(0)) { $0 + (($1.anyMedia as? TelegramMediaFile)?.size ?? 0) }
            status = String.prettySized(with: size)
            downloading = false
            unseenDisposable.set((markAllRecentDownloadItemsAsSeen(postbox: context.account.postbox) |> delay(5.0, queue: .mainQueue())).start())
        case .empty:
            status = ""
            downloading = false
            unseenDisposable.set(nil)
        }
        let title = L.downloadsManager.controlTitle(state.messages.count)
        let scale = (view.window ?? context.window).backingScaleFactor
        screen.handle("update", [
            .string(title), .string(status), .double(state.totalProgress),
            .bool(downloading), .double(Double(scale)), .bool(animated),
        ])
    }
}

public final class DownloadsSummary {
    
    private let fetchManager: FetchManagerImpl
    private let context: any AccountContextProtocol
    
    public enum State: Equatable {
        case empty
        case downloading(bytesLoaded: Double, totalBytes: Double, messages: [Message])
        case hasUnseen([Message])
        
        public var totalProgress: Double {
            switch self {
            case let .downloading(bytesLoaded, totalBytes, _):
                if totalBytes.isZero {
                    return 0.0
                } else {
                    return bytesLoaded / totalBytes
                }
            case .hasUnseen:
                return 0
            default:
                return 0
            }
        }
        
        
        public var messages: [Message] {
            switch self {
            case .empty:
                return []
            case let .downloading(_, _, msgs):
                return msgs
            case let .hasUnseen(msgs):
                return msgs
            }
        }
        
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
                                context.statusDisposable = (engine.account.postbox.mediaBox.resourceStatus(context.entry.resourceReference.resource)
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

        let postbox = context.account.postbox
        let downloadingMessages: Signal<(ids: Set<MessageId>, messages: [MessageId: Message]), NoError> = entries.get()
        |> map { entries -> Set<MessageId> in
            return Set(entries.compactMap { DownloadsSummary.messageId($0.entry) })
        }
        |> distinctUntilChanged
        |> mapToSignal { ids -> Signal<(ids: Set<MessageId>, messages: [MessageId: Message]), NoError> in
            if ids.isEmpty {
                return .single((ids, [:]))
            }
            let key: PostboxViewKey = .messages(ids)
            return postbox.combinedView(keys: [key])
            |> map { views -> (ids: Set<MessageId>, messages: [MessageId: Message]) in
                return (ids, (views.views[key] as? MessagesView)?.messages ?? [:])
            }
        }

        let recentDownload = recentDownloadItems(postbox: context.account.postbox)
        let combined = combineLatest(queue: .mainQueue(), entries.get(), recentDownload, downloadingMessages)
        let stateSignal: Signal<State, NoError> = (combined |> map { entries, recentDownloadItems, downloading -> State? in
            if !entries.isEmpty {
                var totalBytes = 0.0
                var totalProgressInBytes = 0.0
                for (entry, progress) in entries {
                    var size = Int64(1024 * 1024 * 1024)
                    if let sizeValue = entry.resourceReference.resource.size {
                        size = sizeValue
                    }
                    totalBytes += Double(size)
                    totalProgressInBytes += Double(size) * progress
                }
                
                let ids: [MessageId] = entries.compactMap { DownloadsSummary.messageId($0.entry) }
                guard Set(ids) == downloading.ids else {
                    return nil
                }
                return .downloading(bytesLoaded: totalProgressInBytes, totalBytes: totalBytes, messages: ids.compactMap { downloading.messages[$0] })
            } else {
                let unseen = recentDownloadItems.filter { !$0.isSeen }.map { $0.message }
                if !unseen.isEmpty {
                    return .hasUnseen(unseen)
                }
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
