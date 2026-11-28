import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import AlertsUI
import ChatHistoryModel
import ChatModeTypes
import ChatUI
import GeneralRows
import InputDataUI
import Localization
import TelegramContext
import TelegramTheme
import TelegramUtils
import AppAnalytics


private class PollsLoadingItem: TableRowItem {
    override var height: CGFloat {
        return remainingTableHeight(for: self)
    }
    override func viewClass() -> AnyClass {
        return PollsLoadingView.self
    }

    override var accessibilityLabel: String? {
        return strings().voiceOverCommonLoading
    }
}

private class PollsLoadingView : TableRowView {
    private let indicator: ProgressIndicator = ProgressIndicator(frame: NSMakeRect(0, 0, 30, 30))
    private let view = VisualEffect(frame: NSMakeRect(0, 0, 40, 40))
    required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        view.addSubview(indicator)
        addSubview(view)
        view.layer?.cornerRadius = view.frame.height / 2
    }
    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    override func set(item: TableRowItem, animated: Bool = false) {
        super.set(item: item, animated: animated)
    }
    override var backdorColor: NSColor {
        return .clear
    }
    override func layout() {
        super.layout()
        view.center()
        indicator.center()
    }
}

private final class PollsArguments {
    let context: any AccountContextProtocol
    let chatInteraction: ChatInteraction
    let findGroupStableId:(AnyHashable)->AnyHashable?
    init(context: any AccountContextProtocol, chatInteraction: ChatInteraction, findGroupStableId:@escaping(AnyHashable)->AnyHashable?) {
        self.context = context
        self.chatInteraction = chatInteraction
        self.findGroupStableId = findGroupStableId
    }
}

func sharedMediaAppearance(_ appearance: Appearance, isEmbeddedInProfile: Bool, profileTheme: GeneralRowItem.Theme?) -> Appearance {
    guard isEmbeddedInProfile else { return appearance }
    let current = appearance.presentation
    let presentation = current.bubbled ? current : current.withUpdatedChatMode(true)
    if let profileTheme {
        let colors = current.colors.withMediaBubbleColors(fill: profileTheme.backgroundColor, text: profileTheme.textColor, accent: profileTheme.accentColor)
        return .init(language: appearance.language, presentation: presentation.withUpdatedColors(colors))
    }
    return current.bubbled ? appearance : .init(language: appearance.language, presentation: presentation)
}

private struct PollsState : Equatable {
    var pollAnswers: [MessageId : ChatPollStateData] = [:]
    var mediaRevealed: Set<MessageId> = Set()
    var appearance: Appearance = appAppearance
    var isProfileColored = false
}

private final class PollsHistoryView {
    let view: MessageHistoryView?
    let entries: [ChatWrappedEntry]
    let state: PollsState
    let isLoading: Bool
    init(view: MessageHistoryView?, entries: [ChatWrappedEntry], state: PollsState, isLoading: Bool) {
        self.view = view
        self.entries = entries
        self.state = state
        self.isLoading = isLoading
    }
}

private let _id_polls_loading = InputDataIdentifier("_id_polls_loading")
private func _id_polls_entry(_ entry: ChatWrappedEntry) -> InputDataIdentifier {
    return ChatHistoryEntryIdentifier(entry.entry.stableId)
}

private func pollsEntries(_ view: PollsHistoryView, arguments: PollsArguments) -> [InputDataEntry] {
    var entries:[InputDataEntry] = []
    var sectionId:Int32 = 0
    let index: Int32 = 0

    func makeItem(_ entry: ChatWrappedEntry, initialSize: NSSize) -> TableRowItem {
        let presentation: TelegramPresentationTheme = entry.entry.additionalData.chatTheme ?? theme
        let item:TableRowItem = ChatRowItem.item(initialSize, from: entry.appearance.entry, interaction: arguments.chatInteraction, theme: presentation)
        _ = item.makeSize(initialSize.width)
        return item
    }

    if view.isLoading {
        entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_polls_loading, equatable: .init(view.state), comparable: nil, item: { initialSize, stableId in
            return PollsLoadingItem(initialSize, stableId: stableId)
        }))
    } else if !view.entries.isEmpty {
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
        for entry in view.entries {
            entries.append(.custom(sectionId: sectionId, index: index, value: .none, identifier: _id_polls_entry(entry), equatable: .init(entry), comparable: nil, item: { initialSize, _ in
                return makeItem(entry, initialSize: initialSize)
            }))
        }
        entries.append(.sectionId(sectionId, type: .normal))
        sectionId += 1
    }
    return entries
}

private final class PollsTableDelegate : TableViewDelegate {
    private let arguments: PollsArguments
    init(_ arguments: PollsArguments) {
        self.arguments = arguments
    }
    func selectionDidChange(row: Int, item: TableRowItem, byClick: Bool, isNew: Bool) {}
    func selectionWillChange(row: Int, item: TableRowItem, byClick: Bool) -> Bool { return false }
    func isSelectable(row: Int, item: TableRowItem) -> Bool { return false }
    func findGroupStableId(for stableId: AnyHashable) -> AnyHashable? {
        return arguments.findGroupStableId(stableId)
    }
}

private var pollsNextId: Int32 = 0
private func getPollsNextId() -> Int32 {
    return OSAtomicIncrement32(&pollsNextId)
}

public func PeerMediaPollsController<Context: AccountContextProtocol>(context: Context, peerId: PeerId, isEmbeddedInProfile: Bool = false, profileTheme: Signal<GeneralRowItem.Theme?, NoError> = .single(nil), analyticsContext: AnalyticsContext? = nil) -> InputDataController {
    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: peerId, inherited: analyticsContext ?? Analytics.shared.unresolvedContext())
    let presentation = origin.beginPresentation()
    defer { presentation.end() }

    let actionsDisposable = DisposableSet()
    let pollOptionDisposable = DisposableDict<MessageId>()
    actionsDisposable.add(pollOptionDisposable)

    let initialState = PollsState()

    var getController:(()->InputDataController?)? = nil
    var afterNextTransaction:(()->Void)? = nil

    let statePromise = ValuePromise(initialState, ignoreRepeated: true)
    let stateValue = Atomic(value: initialState)
    let updateState: ((PollsState) -> PollsState) -> Void = { f in
        statePromise.set(stateValue.modify(f))
    }

    let location: ChatLocation = .peer(peerId)
    let chatInteraction = ChatInteraction(chatLocation: location, context: context)
    chatInteraction.inheritedAnalyticsContext = origin

    var selectText: ChatSelectText? = nil

    let openInfo: (PeerId, Bool, MessageId?, ChatInitialAction?, AnalyticsContext) -> Void = { peerId, toChat, postId, action, analyticsContext in
        let navigation = context.bindings.rootNavigation()
        if toChat {
            ChatUIHooks.shared.navigateToChatObserved(navigation, context, .peer(peerId), .init(messageId: postId), action, false, analyticsContext: analyticsContext)
        } else {
            ChatUIHooks.shared.pushPeerInfoObserved(navigation, context, peerId, nil, nil, nil, nil, analyticsContext: analyticsContext)
        }
    }
    chatInteraction.openInfo = { peerId, toChat, postId, action in
        openInfo(peerId, toChat, postId, action, Analytics.shared.unresolvedContext())
    }
    chatInteraction.openInfoWithAnalytics = openInfo
    chatInteraction.focusMessageId = { fromId, focusTarget, state in
        let navigation = context.bindings.rootNavigation()
        let targetOrigin = origin.restricting(peerId: focusTarget.messageId.peerId)
        let presentation = targetOrigin.beginPresentation()
        defer { presentation.end() }
        let controller = ChatAdditionController(context: context, chatLocation: .peer(focusTarget.messageId.peerId), focusTarget: focusTarget)
        controller.inheritAnalyticsContext(targetOrigin)
        navigation.push(controller)
    }
    chatInteraction.vote = { messageId, opaqueIdentifiers, submit in
        updateState { state in
            var state = state
            state.pollAnswers[messageId] = ChatPollStateData(identifiers: opaqueIdentifiers, isLoading: submit && !opaqueIdentifiers.isEmpty)
            return state
        }
        if submit {
            let signal: Signal<TelegramMediaPoll?, RequestMessageSelectPollOptionError>
            if opaqueIdentifiers.isEmpty {
                signal = showModalProgress(signal: (context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: []) |> deliverOnMainQueue), for: context.window)
            } else {
                signal = (context.engine.messages.requestMessageSelectPollOption(messageId: messageId, opaqueIdentifiers: opaqueIdentifiers) |> deliverOnMainQueue)
            }
            pollOptionDisposable.set(signal.start(next: { poll in
                if let poll = poll {
                    updateState { state in
                        var state = state
                        state.pollAnswers.removeValue(forKey: messageId)
                        return state
                    }
                    var once: Bool = true
                    afterNextTransaction = {
                        if let controller = getController?(), once {
                            let tableView = controller.genericView.tableView
                            tableView.enumerateItems(with: { item -> Bool in
                                if let item = item as? ChatRowItem, let message = item.message, message.id == messageId {
                                    let entry = item.entry.withUpdatedMessageMedia(poll)
                                    let size = controller.atomicSize.with { $0 }
                                    let updatedItem = ChatRowItem.item(size, from: entry, interaction: chatInteraction, theme: stateValue.with { $0.appearance.presentation })
                                    _ = updatedItem.makeSize(size.width, oldWidth: 0)
                                    tableView.merge(with: .init(deleted: [], inserted: [], updated: [(item.index, updatedItem)], animated: true))
                                    let view = item.view as? ChatPollItemView
                                    if let view = view, view.window != nil, view.visibleRect != .zero {
                                        view.doAfterAnswer()
                                        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .drawCompleted)
                                    }
                                    return false
                                }
                                return true
                            })
                            once = false
                        }
                    }
                    if opaqueIdentifiers.isEmpty {
                        afterNextTransaction?()
                    }
                }
            }, error: { error in
                alert(for: context.window, info: strings().unknownError)
                updateState { state in
                    var state = state
                    state.pollAnswers.removeValue(forKey: messageId)
                    return state
                }
            }), forKey: messageId)
        }
    }
    chatInteraction.closePoll = { messageId in
        pollOptionDisposable.set(context.engine.messages.requestClosePoll(messageId: messageId).start(), forKey: messageId)
    }
    chatInteraction.revealMedia = { message in
        updateState { current in
            var current = current
            current.mediaRevealed.insert(message.id)
            return current
        }
    }

    let historyLocation: Promise<ChatHistoryLocationInput> = Promise()
    let _locationValue: Atomic<ChatHistoryLocationInput?> = Atomic(value: nil)
    var locationValue: ChatHistoryLocationInput? {
        return _locationValue.with { $0 }
    }
    func setLocation(_ lc: ChatHistoryLocationInput) {
        _ = _locationValue.swap(lc)
        historyLocation.set(.single(lc))
    }
    func setInitialLocation() {
        setLocation(.init(content: .Navigation(index: .upperBound, anchorIndex: .upperBound, count: 100, side: .upper), chatLocation: location, tag: .tag(.polls), id: getPollsNextId()))
    }

    let chatLocationContextHolder = Atomic<ChatLocationContextHolder?>(value: nil)

    let history = historyLocation.get() |> mapToSignal { historyLocation in
        return chatHistoryViewForLocation(historyLocation.content, context: context, chatLocation: location, fixedCombinedReadStates: { nil }, tag: .tag(.polls), mode: .history, additionalData: [], chatLocationContextHolder: chatLocationContextHolder)
    }

    let appearance: Signal<Appearance, NoError> = appearanceSignal |> map { $0 }

    let historyView: Signal<PollsHistoryView, NoError> = combineLatest(history, statePromise.get()) |> map { update, state -> PollsHistoryView in
        let isLoading: Bool
        let view: MessageHistoryView?
        let initialData: ChatHistoryCombinedInitialData
        switch update {
        case let .Loading(data, _):
            view = nil
            initialData = data
            isLoading = true
        case let .HistoryView(_view, _, _, _initialData):
            initialData = _initialData
            view = _view
            isLoading = false
        }
        if let view = view {
            let messages: [ChatHistoryEntry] = messageEntries(view.entries, renderType: state.appearance.presentation.bubbled ? .bubble : .list, pollAnswersLoading: state.pollAnswers, groupingPhotos: false, chatTheme: state.appearance.presentation, mediaRevealed: state.mediaRevealed, automaticDownload: initialData.autodownloadSettings, accountPeerId: context.peerId, contentConfig: context.contentConfig).reversed()
            let entries = messages.map {
                ChatWrappedEntry(appearance: AppearanceWrapperEntry(entry: $0, appearance: state.appearance), tag: nil)
            }
            return PollsHistoryView(view: view, entries: entries, state: state, isLoading: isLoading)
        } else {
            return PollsHistoryView(view: nil, entries: [], state: state, isLoading: isLoading)
        }
    }

    actionsDisposable.add(combineLatest(appearance, profileTheme).start(next: { appearance, profileTheme in
        let appearance = sharedMediaAppearance(appearance, isEmbeddedInProfile: isEmbeddedInProfile, profileTheme: profileTheme)
        updateState { current in
            var current = current
            current.appearance = appearance
            current.isProfileColored = isEmbeddedInProfile
            return current
        }
    }))

    let peerSignal = getPeerView(peerId: peerId, postbox: context.account.postbox) |> deliverOnMainQueue
    actionsDisposable.add(peerSignal.startStrict(next: { [weak chatInteraction] peer in
        chatInteraction?.update {
            $0.updatedMainPeer(peer)
        }
    }))

    var view: PollsHistoryView? = nil
    let historySignal: Promise<PollsHistoryView> = Promise()
    actionsDisposable.add((historyView |> deliverOnMainQueue).start(next: { value in
        view = value
        historySignal.set(.single(value))
    }))

    let arguments = PollsArguments(context: context, chatInteraction: chatInteraction, findGroupStableId: { stableId in
        if let entries = view?.entries, let stableId = stableId.base as? ChatHistoryEntryId {
            switch stableId {
            case let .message(message):
                for entry in entries {
                    s: switch entry.entry {
                    case let .groupedPhotos(entries, _):
                        for groupedEntry in entries {
                            if message.id == groupedEntry.message?.id {
                                return entry.stableId
                            }
                        }
                    default:
                        break s
                    }
                }
            default:
                break
            }
        }
        return nil
    })

    let signal = historySignal.get() |> deliverOnPrepareQueue |> map { view in
        return InputDataSignalValue(entries: pollsEntries(view, arguments: arguments))
    }

    let controller = InputDataController(dataSignal: signal, title: " ")
    controller.analyticsContext = origin
    controller.analyticsScreen = .peerInfoMediaPolls

    let delegate = PollsTableDelegate(arguments)

    controller.didLoad = { controller, _ in
        selectText = ChatSelectText(controller.tableView)
        selectText?.initializeHandlers(for: context.window, chatInteraction: chatInteraction)
        controller.tableView.delegate = delegate
        controller.tableView.emptyItem = ChatEmptyPeerItem(controller.frame.size, chatInteraction: chatInteraction, theme: stateValue.with { $0.appearance.presentation })

        controller.tableView.setScrollHandler { scroll in
            if let view = view?.view, let controller = getController?() {
                var messageIndex: MessageIndex?
                let visible = controller.tableView.visibleRows()
                switch scroll.direction {
                case .top:
                    if view.laterId != nil {
                        for i in visible.min ..< visible.max {
                            if let item = controller.tableView.item(at: i) as? ChatRowItem, !item.ignoreAtInitialization {
                                messageIndex = item.entry.index
                                break
                            }
                        }
                    } else if view.laterId == nil, !view.holeLater, let locationValue = locationValue, !locationValue.content.isAtUpperBound, view.anchorIndex != .upperBound {
                        messageIndex = .upperBound(peerId: peerId)
                    }
                case .bottom:
                    if view.earlierId != nil {
                        for i in stride(from: visible.max - 1, to: -1, by: -1) {
                            if let item = controller.tableView.item(at: i) as? ChatRowItem, !item.ignoreAtInitialization {
                                messageIndex = item.entry.index
                                break
                            }
                        }
                    }
                case .none:
                    break
                }
                if let messageIndex = messageIndex {
                    let lc: ChatHistoryLocation = .Navigation(index: MessageHistoryAnchorIndex.message(messageIndex), anchorIndex: MessageHistoryAnchorIndex.message(messageIndex), count: 100, side: .lower)
                    guard lc != locationValue?.content else {
                        return
                    }
                    setLocation(.init(content: lc, chatLocation: location, tag: .tag(.polls), id: getPollsNextId()))
                }
            }
        }
    }

    controller.afterTransaction = { controller in
        let state = stateValue.with { $0 }
        let presentation = state.appearance.presentation
        controller.genericView.backgroundMode = !state.isProfileColored && presentation.bubbled ? presentation.backgroundMode : .plain
        if let emptyItem = controller.tableView.emptyItem as? ChatEmptyPeerItem, emptyItem.presentation != presentation {
            controller.tableView.emptyItem = ChatEmptyPeerItem(controller.frame.size, chatInteraction: chatInteraction, theme: presentation)
        }
        if let afterNextTransaction = afterNextTransaction {
            delay(0.1, closure: afterNextTransaction)
        }
        afterNextTransaction = nil
    }

    getController = { [weak controller] in
        return controller
    }
    controller.getBackgroundColor = {
        .clear
    }

    setInitialLocation()

    controller.onDeinit = {
        actionsDisposable.dispose()
        chatInteraction.clean()
        _ = selectText
    }

    return controller
}
