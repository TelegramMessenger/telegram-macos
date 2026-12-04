import Cocoa
import LoomTelegram
import ShortPeerRow
import AppAnalytics
import TelegramCore
import TGUIKit
import SwiftSignalKit
import Postbox
import ChatHistoryModel
import Localization
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ColorPalette

struct ChatSearchControllerButton: Equatable {
    var hidden: Bool = false
    var enabled: Bool = true
    var image: CGImage?
    var label: String = ""

    var width: CGFloat {
        image?.backingSize.width ?? 0
    }
}

final class ChatSearchController {
    static let gap: CGFloat = 8

    let searchView: ChatSearchView = ChatSearchView(frame: NSMakeRect(0, 0, 200, 30))
    private(set) var prev = ChatSearchControllerButton()
    private(set) var next = ChatSearchControllerButton()
    private(set) var from = ChatSearchControllerButton()
    private(set) var calendar = ChatSearchControllerButton()
    private(set) var cancel = ChatSearchControllerButton()

    private var countState: (current: Int, total: Int) = (0, 0)
    private var countWidth: CGFloat = 0
    private var countText: (text: String, size: NSSize) = ("", .zero)

    private(set) var rowLoom: ChatSearchRowLoomView?
    private(set) var tagsLoom: ChatSearchTagsLoomView?
    private var selectedTags: [EmojiTag] = []
    private var width: CGFloat = 0

    private let interactions: ChatSearchInteractions
    private let chatInteraction: ChatInteraction
    private let parentInteractions: ChatInteraction
    private let query: ValuePromise<SearchStateQuery> = ValuePromise()
    private let disposable = MetaDisposable()
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    private let inputContextHelper: InputContextHelper
    private let inputInteraction = CSearchInteraction()
    private let loadingDisposable = MetaDisposable()
    private let tokenDisposable = MetaDisposable()
    private let searchInputDisposable = MetaDisposable()
    private let chatLocationDisposable = MetaDisposable()
    private var isRemoved = false
    private weak var document: ChatHeaderDocumentView?

    var documentRowKey: String {
        rowLoom?.documentKey ?? ""
    }

    var documentTagsKey: String {
        tagsLoom?.documentKey ?? ""
    }

    init?(_ chatInteraction: ChatInteraction, state: ChatHeaderState, width: CGFloat, document: ChatHeaderDocumentView) {
        guard case let .search(interactions, initialPeer, initialString, _, _, _) = state.main else { return nil }
        let origin = chatInteraction.captureAnalyticsContext()
        let presentation = origin.beginPresentation()
        defer { presentation.end() }

        self.interactions = interactions
        self.parentInteractions = chatInteraction
        self.document = document
        self.width = width
        self.chatInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: chatInteraction.interactionContext, mode: chatInteraction.mode)
        self.chatInteraction.inheritedAnalyticsContext = origin
        self.chatInteraction.update({ $0.updatedPeer({ _ in chatInteraction.presentation.peer }) })
        self.inputContextHelper = InputContextHelper(chatInteraction: self.chatInteraction, highlightInsteadOfSelect: true)

        if let initialString {
            searchView.setString(initialString)
            query.set(SearchStateQuery(initialString, nil))
        }

        inputContextHelper.fullWidthInset = 12
        inputContextHelper.controller.onSearchMessageSelected = { [weak self] message in
            self?.inputInteraction.update({ state in
                guard let index = state.messages.0.firstIndex(where: { $0.id == message.id }) else {
                    return state
                }
                return state.updatedSelectedIndex(index)
            })
        }
        self.chatInteraction.movePeerToInput = { [weak self] peer in
            self?.inputInteraction.update({ $0.updatedPeerId(peer.id) })
            self?.searchView.completeToken(peer.compactDisplayTitle)
        }
        self.chatInteraction.focusMessageId = { [weak self] fromId, messageId, state in
            self?.parentInteractions.focusMessageId(fromId, messageId, state)
            self?.inputInteraction.update({ $0.updatedSelectedIndex($0.messages.0.firstIndex(where: { $0.id == messageId.messageId }) ?? -1) })
            _ = self?.searchView.window?.makeFirstResponder(nil)
        }

        initialize(state)

        parentInteractions.loadingMessage.set(.single(false))
        var previousInput = inputInteraction.state
        searchInputDisposable.set((inputInteraction.updates |> deliverOnMainQueue).start(next: { [weak self] value, animated in
            let oldValue = previousInput
            previousInput = value
            guard value != oldValue else { return }
            self?.applySearchInput(value, previous: oldValue, animated: animated)
        }))
        loadingDisposable.set((parentInteractions.loadingMessage.get() |> deliverOnMainQueue).start(next: { [weak self] loading in
            self?.searchView.isLoading = loading
        }))
        if let initialPeer {
            self.chatInteraction.movePeerToInput(initialPeer)
        }
        Queue.mainQueue().justDispatch { [weak self] in
            self?.applySearchResponder(false)
        }
        var previousLocation = chatInteraction.presentation.chatLocation
        let locations = chatInteraction.chatLocationUpdates |> map { $0.value } |> distinctUntilChanged |> deliverOnMainQueue
        chatLocationDisposable.set(locations.start(next: { [weak self] location in
            guard location != previousLocation else { return }
            previousLocation = location
            self?.resetSearchForLocationChange()
        }))
    }

    deinit {
        searchInputDisposable.dispose()
        chatLocationDisposable.dispose()
        inputInteraction.update(animated: false, { state in
            state.updatedInputQueryResult({ _ in nil })
        })
        if !isRemoved {
            parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
        }
        disposable.dispose()
        loadingDisposable.dispose()
        tokenDisposable.dispose()
        contextQueryState?.1.dispose()
    }

    private var calendarAbility: Bool {
        chatInteraction.mode != .scheduled && chatInteraction.mode != .pinned
    }

    private func fromAbility(_ chatLocation: ChatLocation) -> Bool {
        guard let peer = chatInteraction.presentation.peer, !peer.isMonoForum else { return false }
        return (peer.isSupergroup || peer.isGroup) && (chatInteraction.mode == .history || chatInteraction.mode.isThreadMode || chatInteraction.mode.isTopicMode)
    }

    private var popupHost: (container: NSView, anchor: NSView)? {
        guard let document, let container = document.superview, let anchor = document.anchor(for: "glass.panels", slot: "search") else { return nil }
        return (container, anchor)
    }

    private func showResults(_ result: ChatPresentationInputQueryResult?, selectIndex: Int?, animated: Bool) {
        guard let host = popupHost else { return }
        let inset = host.anchor.convert(host.anchor.bounds, to: host.container).minX
        inputContextHelper.context(with: result, for: host.container, relativeView: host.anchor, position: .below, selectIndex: selectIndex, animated: animated, inset: inset)
    }

    private func initialize(_ state: ChatHeaderState) {
        tokenDisposable.set(searchView.tokenPromise.get().start(next: { [weak self] state in
            guard let self else { return }
            let peerId = self.inputInteraction.state.peerId
            self.inputInteraction.update({ $0.updatedTokenState(state) })
            if peerId != self.inputInteraction.state.peerId {
                self.searchView.searchInteractions?.textModified(.init(state: self.searchView.state, request: self.searchView.query, responder: true))
            }
        }))

        searchView.searchInteractions = SearchInteractions({ [weak self] state, _ in
            if state.state == .None {
                self?.parentInteractions.loadingMessage.set(.single(false))
                self?.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                self?.inputInteraction.update({ $0.updatedMessages(([], nil)).updatedSelectedIndex(-1).updatedSearchState(state) })
            }
        }, { [weak self] state in
            guard let self else { return }
            self.inputInteraction.update({ $0.updatedMessages(([], nil)).updatedSelectedIndex(-1).updatedSearchState(state) })
            self.updateSearchState()
            switch self.searchView.tokenState {
            case .none:
                if state.request == L.chat.searchFrom, let peer = self.chatInteraction.presentation.peer, peer.isGroup || peer.isSupergroup {
                    self.query.set(SearchStateQuery("", nil))
                    self.parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
                    self.searchView.initToken()
                } else {
                    self.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                    self.parentInteractions.loadingMessage.set(.single(true))
                    self.query.set(SearchStateQuery(state.request, nil))
                    self.parentInteractions.setLocationTag(nil)
                }
            case .from(_, let complete):
                if complete {
                    self.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                    self.parentInteractions.loadingMessage.set(.single(true))
                    self.query.set(SearchStateQuery(state.request, nil))
                } else {
                    self.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                    self.parentInteractions.loadingMessage.set(.single(false))
                    self.query.set(SearchStateQuery(nil, nil))
                }
            case .emojiTag:
                self.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                self.parentInteractions.loadingMessage.set(.single(true))
                self.query.set(SearchStateQuery(state.request, nil))
            }
        }, responderModified: { [weak self] state in
            self?.inputInteraction.update({ $0.updatedSearchState(state) })
        })

        let apply = query.get() |> mapToSignal { [weak self] state -> Signal<([Message], SearchMessagesState?, String, Int), NoError> in
            guard let self, let query = state.query else { return .single(([], nil, "", 0)) }
            let stateSignal: Signal<SearchMessagesState?, NoError>
            if state.state == nil {
                stateSignal = .single(state.state) |> delay(0.3, queue: Queue.mainQueue())
            } else {
                stateSignal = .single(state.state)
            }
            return stateSignal |> mapToSignal { [weak self] state in
                guard let self else { return .single(([], nil, "", 0)) }
                var tags: [EmojiTag] = []
                let emptyRequest: Bool
                if case let .emojiTag(tag) = self.inputInteraction.state.tokenState {
                    tags.append(tag)
                    emptyRequest = true
                } else if case .from = self.inputInteraction.state.tokenState {
                    emptyRequest = true
                } else {
                    emptyRequest = !query.isEmpty
                }
                if emptyRequest {
                    return self.interactions.searchRequest(query, self.inputInteraction.state.peerId, state, tags) |> map { ($0.0, $0.1, query, Int($0.2)) }
                }
                return .single(([], nil, "", 0))
            }
        } |> deliverOnMainQueue

        disposable.set(apply.start(next: { [weak self] messages in
            guard let self else { return }
            self.parentInteractions.updateSearchRequest(SearchMessagesResultState(messages.2, messages.0))
            let previous = self.inputInteraction.state
            let isLoadedMore = previous.selectedIndex >= 0 && previous.messages.0.count <= messages.0.count && zip(previous.messages.0, messages.0).allSatisfy { $0.id == $1.id }
            self.inputInteraction.update({ state in
                state.updatedMessages((messages.0, messages.1), totalCount: messages.3).updatedSelectedIndex(isLoadedMore ? state.selectedIndex : (messages.0.isEmpty ? -1 : 0))
            })
            if !isLoadedMore, let first = messages.0.first {
                self.interactions.jump(first)
            }
            self.parentInteractions.loadingMessage.set(.single(false))
        }))

        prev.label = L.voiceOver.commonPrevious
        next.label = L.voiceOver.commonNext
        cancel.label = L.voiceOver.commonCancel
        calendar.label = L.voiceOver.commonCalendar
        from.label = L.voiceOver.chatSearchByMember

        if let view = ChatHeaderLoomPanels.makeSearchRow(chatInteraction, document: document) {
            view.fieldSlot.addSubview(searchView)
            view.handlers = [
                .previousSearchResult: { [weak self] in self?.prevAction() },
                .nextSearchResult: { [weak self] in self?.nextAction() },
                .searchFrom: { [weak self] in self?.searchView.initToken() },
                .searchCalendar: { [weak self] in self?.showCalendar() },
                .cancelSearch: { [weak self] in self?.cancelSearch() },
            ]
            rowLoom = view
        }

        updateTheme(theme)
        update(with: state, animated: false)
    }

    func update(with state: ChatHeaderState, animated: Bool) {
        guard case let .search(_, _, _, tags, tag, chatLocation) = state.main else { return }
        calendar.hidden = !calendarAbility
        from.hidden = !fromAbility(chatLocation)
        if let tags {
            let selectedTags = tag.flatMap { [$0] } ?? []
            self.selectedTags = selectedTags
            if tagsLoom == nil, let document {
                tagsLoom = ChatSearchTagsLoom.make(chatInteraction, frame: NSMakeRect(12, 35, max(0, width - 24), 40), document: document)
            }
            if let tag {
                searchView.completeEmojiToken(tag)
            } else {
                searchView.cancelEmojiToken(animated: animated)
            }
            if selectedTags.isEmpty {
                parentInteractions.setLocationTag(nil)
            }
            let context = parentInteractions.interactionContext
            let origin = parentInteractions.captureAnalyticsContext()
            let callback: (EmojiTag?) -> Void = { [weak self] selected in
                guard let self else { return }
                if let selected {
                    if selected.tag.reaction == self.selectedTags.first?.tag.reaction {
                        self.parentInteractions.setLocationTag(nil)
                    } else {
                        self.parentInteractions.setLocationTag(.customTag(ReactionsMessageAttribute.messageTag(reaction: selected.tag.reaction), nil))
                    }
                } else {
                    let origin = Analytics.shared.captureContext(engine: context.engine, peerId: context.peerId, inherited: origin)
                    let presentation = origin.beginPresentation()
                    defer { presentation.end() }
                    AppActions.perform(.featureShowSavedTagsPremiumBoarding, context, (origin, nil))
                }
            }
            tagsLoom?.update(tags: tags, selected: selectedTags, context: chatInteraction.interactionContext, analyticsContext: origin, callback: callback)
        } else if tagsLoom != nil {
            tagsLoom = nil
            selectedTags = []
            searchView.cancelEmojiToken(animated: animated)
        }
        pushRow()
    }

    func updateTheme(_ theme: TelegramPresentationTheme) {
        calendar.image = theme.icons.chat_search_calendar
        cancel.image = theme.icons.chat_search_cancel
        from.image = theme.icons.chat_search_from
        if countState.total > 0 {
            let layout = countLayout(L.chat.searchCount(countState.current, countState.total))
            countText = (layout.attributedString.string, layout.layoutSize)
        }
        let transparent = theme.colors.grayBackground.withAlphaComponent(0.5)
        searchView.searchTheme = SearchTheme(transparent, theme.search.searchImage, theme.search.clearImage, theme.search.placeholder, theme.search.textColor, theme.search.placeholderColor)
        tagsLoom?.updateLocalizationAndTheme(theme: theme)
        rowLoom?.updateLocalizationAndTheme(theme: theme)
        updateSearchState()
    }

    func updateSearchState() {
        let state = inputInteraction.state
        prev.enabled = !state.messages.0.isEmpty && state.selectedIndex < state.messages.0.count - 1
        next.enabled = !state.messages.0.isEmpty && state.selectedIndex > 0
        next.image = next.enabled ? theme.icons.chat_search_next : theme.icons.chat_search_next_disabled
        prev.image = prev.enabled ? theme.icons.chat_search_prev : theme.icons.chat_search_prev_disabled
        pushRow()
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition, countAnimation: ChatSearchCountAnimation = .none) {
        width = size.width
        rowLoom?.frame = NSMakeRect(0, 0, size.width, 40)
        searchView.frame = NSMakeRect(0, 0, searchWidth, 30)
        searchView.updateLayout(size: searchView.frame.size, transition: transition)
        tagsLoom?.frame = NSMakeRect(12, 35, max(0, size.width - 24), 40)
        tagsLoom?.updateLayout(size: NSMakeSize(max(0, size.width - 24), 40), transition: transition)
        pushRow(countAnimation: countAnimation)
        inputContextHelper.updateLayout(animated: transition.isAnimated)
    }

    func remove(animated: Bool) {
        guard !isRemoved else { return }
        isRemoved = true
        searchView.searchInteractions = nil
        tokenDisposable.set(nil)
        disposable.set(nil)
        contextQueryState?.1.dispose()
        contextQueryState = nil
        showResults(nil, selectIndex: nil, animated: animated)
        parentInteractions.loadingMessage.set(.single(false))
        inputInteraction.update { $0.updatedTokenState(.none).updatedSelectedIndex(-1).updatedMessages(([], nil)).updatedSearchState(SearchState(state: .None, request: "")) }
        parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
    }

    func applySearchResponder(_ animated: Bool = false) {
        guard !isRemoved else { return }
        searchView.layout()
        if searchView.state == .Focus, let window = searchView.window, window.firstResponder != searchView.input {
            _ = window.makeFirstResponder(searchView.input)
        }
        searchView.change(state: .Focus, animated)
    }

    private func showCalendar() {
        let interaction = parentInteractions
        if let controller = ChatNavigationHooks.shared.makeCalendarModal(interaction.interactionContext, interaction.peerId, interaction.chatLocation.threadId, Date(), interactions.calendarAction) {
            showModal(with: controller, for: interaction.interactionContext.window)
        }
    }

    private func closeCalendarPopover() {
        if !calendar.hidden, let window = searchView.window as? Window {
            closeAllPopovers(for: window)
        }
    }

    private func cancelSearch() {
        inputInteraction.update { $0.updatedTokenState(.none).updatedSelectedIndex(-1).updatedMessages(([], nil)).updatedSearchState(SearchState(state: .None, request: "")) }
        parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
        interactions.cancel()
    }

    func prevAction() {
        inputInteraction.update({ $0.updatedSelectedIndex(min($0.selectedIndex + 1, $0.messages.0.count - 1)) })
        perform()
    }

    func nextAction() {
        inputInteraction.update({ $0.updatedSelectedIndex(max($0.selectedIndex - 1, 0)) })
        perform()
    }

    private func perform() {
        _ = searchView.window?.makeFirstResponder(nil)
        if let currentMessage = inputInteraction.currentMessage {
            interactions.jump(currentMessage)
        }
    }

    private var searchAccessoryWidth: CGFloat {
        let gap = Self.gap
        var rightSide: CGFloat = gap + cancel.width
        if !calendar.hidden {
            rightSide += gap + calendar.width
        }
        if !from.hidden {
            rightSide += gap + from.width
        }
        rightSide += gap + next.width
        rightSide += gap + prev.width
        return rightSide
    }

    private var visibleCountWidth: CGFloat {
        let available = width - 16 - searchAccessoryWidth
        return countWidth > 0 && available - countWidth - 8 >= 160 ? countWidth : 0
    }

    private var searchWidth: CGFloat {
        let countSpace = visibleCountWidth > 0 ? visibleCountWidth + 8 : 0
        return max(0, width - 16 - searchAccessoryWidth - countSpace)
    }

    private func countLayout(_ string: String) -> TextViewLayout {
        let layout = TextViewLayout(.initialize(string: string, color: theme.colors.grayText, font: .normal(.text)), maximumNumberOfLines: 1)
        layout.measure(width: .greatestFiniteMagnitude)
        return layout
    }

    private func updateCount(current: Int, total: Int, animated: Bool) {
        let previous = countState
        guard previous.current != current || previous.total != total else { return }
        countState = (current, total)
        if total > 0 {
            if previous.total != total || countWidth == 0 {
                countWidth = ceil(countLayout(L.chat.searchCount(total, total)).layoutSize.width)
            }
            let layout = countLayout(L.chat.searchCount(current, total))
            countText = (layout.attributedString.string, layout.layoutSize)
        } else {
            countWidth = 0
        }
        updateLayout(size: NSMakeSize(width, 40), transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate,
                     countAnimation: ChatSearchCountAnimation(animated: animated, previousTotal: previous.total, total: total))
    }

    private func pushRow(countAnimation: ChatSearchCountAnimation = .none) {
        guard let rowLoom else { return }
        func button(_ state: ChatSearchControllerButton, _ id: String) -> ChatSearchRowButton {
            ChatSearchRowButton(id: id, image: state.image, enabled: state.enabled, label: state.label)
        }
        var trailing: [ChatSearchRowButton] = [button(next, "next")]
        if !from.hidden {
            trailing.append(button(from, "from"))
        }
        if !calendar.hidden {
            trailing.append(button(calendar, "calendar"))
        }
        trailing.append(button(cancel, "cancel"))
        let count = (text: countText.text, width: visibleCountWidth, textSize: countText.size, shown: countState.total > 0)
        rowLoom.update(searchWidth: searchWidth, leading: [button(prev, "prev")], count: count, trailing: trailing,
                       tokens: searchView.tokens, context: parentInteractions.interactionContext, countAnimation: countAnimation)
    }

    private func applySearchInput(_ value: CSearchContextState, previous oldValue: CSearchContextState, animated: Bool) {
        guard !isRemoved else { return }
        let context = chatInteraction.interactionContext
        let stateValue = self.query
        updateCount(current: max(value.selectedIndex + 1, 0), total: max(value.totalCount, value.messages.0.count), animated: animated)
        updateSearchState()
        guard let peer = chatInteraction.presentation.peer else { return }
        if value.inputQueryResult != oldValue.inputQueryResult {
            showResults(value.inputQueryResult, selectIndex: value.selectedIndex != -1 ? value.selectedIndex : nil, animated: animated)
        }
        switch value.tokenState {
        case .none:
            from.hidden = !fromAbility(chatInteraction.chatLocation)
            calendar.hidden = !calendarAbility
            pushRow()
            searchView.change(size: NSMakeSize(searchWidth, searchView.frame.height), animated: animated)
            if (peer.isSupergroup || peer.isGroup) && chatInteraction.mode == .history {
                inputInteraction.update(animated: animated, { state in
                    state.updatedInputQueryResult { previousResult in
                        let result = state.searchState.responder ? state.messages : ([], nil)
                        var suggestedPeers: [Peer] = []
                        if state.searchState.responder, case let .searchMessages(_, previousPeers, _)? = previousResult {
                            suggestedPeers = previousPeers
                        }
                        return .searchMessages((result.0, result.1, { searchMessagesState in
                            stateValue.set(SearchStateQuery(state.searchState.request, searchMessagesState))
                        }), suggestedPeers, state.searchState.request)
                    }
                })
                if let (updatedContextQueryState, updatedContextQuerySignal) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], .mention(query: value.searchState.request, includeRecent: false), currentQuery: contextQueryState?.0, context: context, includeSelf: true) {
                    contextQueryState?.1.dispose()
                    contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        self?.inputInteraction.update(animated: animated, { state in
                            state.updatedInputQueryResult { previousResult in
                                let messages = state.searchState.responder ? state.messages : ([], nil)
                                var suggestedPeers: [Peer] = []
                                let inputQueryResult = result(previousResult)
                                if let inputQueryResult, state.searchState.responder, !state.searchState.request.isEmpty, messages.1 != nil {
                                    if case let .mentions(mentions) = inputQueryResult {
                                        suggestedPeers = mentions
                                    }
                                }
                                return .searchMessages((messages.0, messages.1, { searchMessagesState in
                                    stateValue.set(SearchStateQuery(state.searchState.request, searchMessagesState))
                                }), suggestedPeers, state.searchState.request)
                            }
                        })
                    }))
                }
            } else {
                inputInteraction.update(animated: animated, { state in
                    state.updatedInputQueryResult { _ in
                        let result = state.searchState.responder ? state.messages : ([], nil)
                        return .searchMessages((result.0, result.1, { searchMessagesState in
                            stateValue.set(SearchStateQuery(state.searchState.request, searchMessagesState))
                        }), [], state.searchState.request)
                    }
                })
            }
        case let .from(query, complete):
            from.hidden = true
            closeCalendarPopover()
            calendar.hidden = true
            pushRow()
            searchView.change(size: NSMakeSize(searchWidth, searchView.frame.height), animated: animated)
            if complete {
                inputInteraction.update(animated: animated, { state in
                    state.updatedInputQueryResult { _ in
                        let result = state.searchState.responder ? state.messages : ([], nil)
                        return .searchMessages((result.0, result.1, { searchMessagesState in
                            stateValue.set(SearchStateQuery(state.searchState.request, searchMessagesState))
                        }), [], state.searchState.request)
                    }
                })
            } else if let (updatedContextQueryState, updatedContextQuerySignal) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context, includeSelf: true) {
                contextQueryState?.1.dispose()
                var inScope = true
                var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                    guard let self else { return }
                    if Thread.isMainThread && inScope {
                        inScope = false
                        inScopeResult = result
                    } else {
                        self.inputInteraction.update(animated: animated, {
                            $0.updatedInputQueryResult { previousResult in
                                result(previousResult)
                            }.updatedMessages(([], nil)).updatedSelectedIndex(-1)
                        })
                    }
                }))
                inScope = false
                if let inScopeResult {
                    inputInteraction.update(animated: animated, {
                        $0.updatedInputQueryResult { previousResult in
                            inScopeResult(previousResult)
                        }.updatedMessages(([], nil)).updatedSelectedIndex(-1)
                    })
                }
            }
        case .emojiTag:
            from.hidden = true
            closeCalendarPopover()
            calendar.hidden = true
            pushRow()
            searchView.change(size: NSMakeSize(searchWidth, searchView.frame.height), animated: animated)
            inputInteraction.update(animated: animated, { state in
                state.updatedInputQueryResult { _ in
                    let result = state.searchState.responder ? state.messages : ([], nil)
                    return .searchMessages((result.0, result.1, { searchMessagesState in
                        stateValue.set(SearchStateQuery(state.searchState.request, searchMessagesState))
                    }), [], state.searchState.request)
                }
            })
        }
    }

    private func resetSearchForLocationChange() {
        let request = searchView.query
        parentInteractions.updateSearchRequest(SearchMessagesResultState(request, []))
        inputInteraction.update { $0.updatedMessages(([], nil)).updatedSelectedIndex(-1) }
        parentInteractions.loadingMessage.set(.single(true))
        query.set(SearchStateQuery(request, nil))
        parentInteractions.setLocationTag(nil)
    }


}
