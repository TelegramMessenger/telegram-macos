import Cocoa
import CoreMedia
import TGUIKit
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHistoryModel
import ChatUI
import ChatModeTypes
import GalleryUI
import InlineMediaGrid
import MessageUtils
import TelegramContext
import TelegramTheme
import TelegramUtils


private final class PeerMediaGifsArguments {
    let context: any AccountContextProtocol
    let chatInteraction: ChatInteraction
    let gallerySupplyment: InteractionContentViewProtocol
    let openMessage: (Message)->Void
    let menuItems:(Message, NSView)->Signal<[ContextMenuItem], NoError>
    init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, gallerySupplyment: InteractionContentViewProtocol, openMessage: @escaping(Message)->Void, menuItems: @escaping(Message, NSView)->Signal<[ContextMenuItem], NoError>) {
        self.context = context
        self.gallerySupplyment = gallerySupplyment
        self.chatInteraction = chatInteraction
        self.menuItems = menuItems
        self.openMessage = openMessage
    }
}


public final class PeerMediaGifsView : View {
    public let tableView: TableView = TableView()
    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(tableView)
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    
    public override func layout() {
        super.layout()
        tableView.frame = bounds
    }
}

private func mediaEntires(state: PeerMediaGifsState, initialSize: NSSize) -> [InputContextEntry] {
    
    let values = makeChatGridMediaEnties(state.messages, initialSize: NSMakeSize(initialSize.width, 100))
    
    var wrapped:[InputContextEntry] = []
    for (i, value) in values.enumerated() {
        wrapped.append(InputContextEntry.contextMediaResult(Int64(i), nil, value, Int64(value.hashValue)))
    }
    
    return wrapped
}


private struct PeerMediaGifsState : Equatable {
    var isLoading: Bool
    let messages:[Message]
    init(isLoading: Bool, messages: [Message]) {
        self.isLoading = isLoading
        self.messages = messages.reversed()
    }
    func withUpdatedMessages(_ collection: [Message]) -> PeerMediaGifsState {
        return PeerMediaGifsState(isLoading: self.isLoading, messages: collection)
    }
    func withUpdatedLoading(_ isLoading: Bool) -> PeerMediaGifsState {
        var updated = self
        updated.isLoading = isLoading
        return updated
    }
}

private final class PeerMediaGifsSupplyment : InteractionContentViewProtocol {
    private weak var tableView: TableView?
    init(tableView: TableView) {
        self.tableView = tableView
    }
    
    func contentInteractionView(for stableId: AnyHashable, animateIn: Bool) -> NSView? {
        if let stableId = stableId.base as? ChatHistoryEntryId, let tableView = tableView {
            switch stableId {
            case let .message(message):
                var found: NSView? = nil
                tableView.enumerateItems { item -> Bool in
                    if let item = item as? ContextMediaRowItem {
                        if item.contains(message.id) {
                            found = item.view?.interactionContentView(for: message.id, animateIn: animateIn)
                        }
                    }
                    return found == nil
                }
                return found
            default:
                break
            }
        }
        return nil
    }
    func interactionControllerDidFinishAnimation(interactive: Bool, for stableId: AnyHashable) {
        
    }
    func addAccesoryOnCopiedView(for stableId: AnyHashable, view: NSView) {
        addPeerPhotosAccesoryOnCopiedView(for: stableId, view: view, tableView: tableView)
    }
    func videoTimebase(for stableId: AnyHashable) -> CMTimebase? {
        return nil
    }
    func applyTimebase(for stableId: AnyHashable, timebase: CMTimebase?) {
        
    }
}

fileprivate func prepareTransition(left:[AppearanceWrapperEntry<InputContextEntry>], right: [AppearanceWrapperEntry<InputContextEntry>], animated: Bool, initialSize:NSSize, arguments: PeerMediaGifsArguments) -> TableUpdateTransition {
    let (removed, inserted, updated) = proccessEntriesWithoutReverse(left, right: right) { entry -> TableRowItem in
        switch entry.entry {
        case let .contextMediaResult(_, _, row, index):
            return ContextMediaRowItem(initialSize, row, index, arguments.context, ContextMediaArguments(openMessage: arguments.openMessage, messageMenuItems: arguments.menuItems))
        default:
            fatalError("not supported")
        }
    }
    return TableUpdateTransition(deleted: removed, inserted: inserted, updated: updated, animated: animated)
}

open class PeerMediaGifsController<Context: AccountContextProtocol>: TelegramGenericViewController<PeerMediaGifsView, Context> {

    open override var defaultBarTitle: String {
        return localizedString("Telegram.PeerMediaGifsController")
    }

    private let peerId: PeerId
    private let historyDisposable = MetaDisposable()
    private let disposable = MetaDisposable()
    private let chatInteraction: ChatInteraction
    private let previous: Atomic<[AppearanceWrapperEntry<InputContextEntry>]> = Atomic(value: [])
    public init(_ context: Context, chatInteraction: ChatInteraction, peerId: PeerId) {
        self.peerId = peerId
        self.chatInteraction = chatInteraction
        super.init(context)
    }
    
    deinit {
        historyDisposable.dispose()
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        let context = self.context
        let peerId = self.peerId
        let initialSize = self.atomicSize
        let chatInteraction = self.chatInteraction
        
        let chatMode = chatInteraction.mode
        let chatLocation = chatInteraction.chatLocation
        
        
        self.genericView.tableView.emptyItem = PeerMediaEmptyRowItem(NSZeroSize, tags: .gif)
        
        let perPageCount:()->Int = {
            let size = initialSize.with { $0 }
            return PeerMediaGridSizing(width: min(600, size.width - 60) - 14, maximumColumns: 4).itemCount(height: size.height)
        }
        
        var requestCount = perPageCount() + 20
        
        let location: ValuePromise<ChatHistoryLocation> = ValuePromise(.Initial(count: requestCount, scrollPosition: nil), ignoreRepeated: true)
        
        let initialState = PeerMediaGifsState(isLoading: false, messages: [])
        let state: ValuePromise<PeerMediaGifsState> = ValuePromise()
        let stateValue: Atomic<PeerMediaGifsState> = Atomic(value: initialState)
        let updateState:((PeerMediaGifsState)->PeerMediaGifsState) -> Void = { f in
            state.set(stateValue.modify(f))
        }
        
        let supplyment = PeerMediaGifsSupplyment(tableView: genericView.tableView)
        
        let arguments = PeerMediaGifsArguments(context: context, chatInteraction: chatInteraction, gallerySupplyment: supplyment, openMessage: { message in
            // Rich messages are expanded into synthetic per-media messages and aren't in the live
            // tagged history under one id — page the prepared list via `.messages`.
            let galleryType = sharedMediaGalleryType(for: message, fallback: .history, preparedMessages: stateValue.with { $0.messages })
            showChatGallery(context: context, message: message, supplyment, nil, type: galleryType, reversed: true, chatMode: chatMode, chatLocation: chatLocation, cachedPeerData: chatInteraction.presentation.cachedData)
        }, menuItems: { message, view in
            return .single([])
        })
        
        
        let applyHole:() -> Void = {
            location.set(.Initial(count: requestCount, scrollPosition: nil))
        }
        
        let history = location.get() |> mapToSignal { location in
            return chatHistoryViewForLocation(location, context: context, chatLocation: .peer(peerId), fixedCombinedReadStates: nil, tag: .tag(.gif))
        }
        
        self.historyDisposable.set(history.start(next: { update in
            
            let isLoading: Bool
            let view: MessageHistoryView?
            let updateType: ChatHistoryViewUpdateType
            switch update {
            case let .Loading(_, ut):
                view = nil
                isLoading = true
                updateType = ut
            case let .HistoryView(historyView, type, _, _):
                view = historyView
                isLoading = historyView.isLoading
                updateType = type
            }
            
            switch updateType {
            case let .Generic(type: type):
                switch type {
                case .FillHole:
                    DispatchQueue.main.async(execute: applyHole)
                default:
                    break
                }
            default:
                break
            }
            // Rich messages keep their gifs in an instant page; expand each into one synthetic message
            // per gif so every animation gets its own cell.
            let messages = expandSharedMediaMessages(view?.entries.map { $0.message } ?? [], where: sharedMediaPredicate(for: .gif))

            updateState { _ in
                return PeerMediaGifsState(isLoading: isLoading, messages: messages)
            }
        }))
        
        let previous = self.previous
        
        let transition: Signal<TableUpdateTransition, NoError> = combineLatest(queue: prepareQueue, state.get(), appearanceSignal) |> mapToSignal { state, appearance in
            let entries = mediaEntires(state: state, initialSize: initialSize.with { $0 }).map { AppearanceWrapperEntry(entry: $0, appearance: appearance) }
            return .single(prepareTransition(left: previous.swap(entries), right: entries, animated: true, initialSize: initialSize.with { $0 }, arguments: arguments))
            } |> deliverOnMainQueue
        
        
        
        disposable.set(transition.start(next: { [weak self] transition in
            guard let `self` = self else {
                return
            }
            self.genericView.tableView.merge(with: transition)
            self.readyOnce()
        }))
        
        genericView.tableView.setScrollHandler { position in
            switch position.direction {
            case .bottom:
                requestCount += perPageCount() * 10
                location.set(.Initial(count: requestCount, scrollPosition: nil))
            default:
                break
            }
        }
    }
}
