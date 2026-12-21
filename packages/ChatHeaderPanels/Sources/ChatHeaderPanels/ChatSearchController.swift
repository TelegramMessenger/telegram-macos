import QuartzCore
import ChatCore
import InlineStickerLayer
import LoomUI
import LoomCore
import TelegramCore
import LoomAppKit
import SwiftSignalKit
import Postbox
import ChatHistoryModel
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import ColorPalette

struct ChatSearchControllerButton: Equatable {
    let id: String
    var hidden: Bool = false
    var enabled: Bool = true
    var image: CGImage?

    var width: CGFloat {
        image?.backingSize.width ?? 0
    }
}

final class ChatSearchController {
    let searchView: ChatSearchView = ChatSearchView(frame: NSMakeRect(0, 0, 200, 30))
    private(set) var prev = ChatSearchControllerButton(id: "prev")
    private(set) var next = ChatSearchControllerButton(id: "next")
    private(set) var from = ChatSearchControllerButton(id: "from")
    private(set) var calendar = ChatSearchControllerButton(id: "calendar")
    private(set) var cancel = ChatSearchControllerButton(id: "cancel")

    private var countState: (current: Int, total: Int) = (0, 0)
    private var counterState: Value = .null
    private var rowPlan: (facts: LoomRecord, layout: LoomRecord)?

    private var rowLoom: HeaderInputSlot?
    private var savedTags: [EmojiTag]?
    private var tagRecords: Value = .null
    private var selectedReaction: Value = .null
    private var width: CGFloat = 0

    private let interactions: ChatSearchInteractions
    private let chatInteraction: ChatInteraction
    private let parentInteractions: ChatInteraction
    private let query: ValuePromise<SearchStateQuery> = ValuePromise()
    private let disposable = MetaDisposable()
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    private let inputContextHelper: any ChatSearchInputContextHelper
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
        savedTags == nil ? "" : documentRowKey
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
        self.inputContextHelper = ChatHeaderPanelsHooks.shared.makeSearchInputContextHelper(self.chatInteraction)

        if let initialString {
            searchView.setString(initialString)
            query.set(SearchStateQuery(initialString, nil))
        }

        inputContextHelper.onSearchMessageSelected = { [weak self] message in
            self?.inputInteraction.update { state in
                if let index = state.messages.0.firstIndex(where: { $0.id == message.id }) {
                    state.selectedIndex = index
                }
            }
        }
        self.chatInteraction.movePeerToInput = { [weak self] peer in
            self?.inputInteraction.update { $0.peerId = peer.id }
            self?.searchView.completeToken(peer.compactDisplayTitle)
        }
        self.chatInteraction.focusMessageId = { [weak self] fromId, messageId, state in
            self?.parentInteractions.focusMessageId(fromId, messageId, state)
            self?.inputInteraction.update { $0.selectedIndex = $0.messages.0.firstIndex { $0.id == messageId.messageId } ?? -1 }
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
        inputInteraction.update(animated: false) { $0.inputQueryResult = nil }
        if !isRemoved {
            parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
        }
        disposable.dispose()
        loadingDisposable.dispose()
        tokenDisposable.dispose()
        contextQueryState?.1.dispose()
    }

    private func searchControls(_ state: CSearchContextState, token: TokenSearchState) -> LoomRecord? {
        let peer = chatInteraction.presentation.peer
        let mode = chatInteraction.mode
        let facts: LoomRecord = [
            "loaded": .int(state.messages.0.count), "index": .int(state.selectedIndex), "total": .int(state.totalCount),
            "group": .bool(peer?.isGroup == true), "supergroup": .bool(peer?.isSupergroup == true), "monoforum": .bool(peer?.isMonoForum == true),
            "history": .bool(mode == .history), "thread": .bool(mode.isThreadMode), "topic": .bool(mode.isTopicMode),
            "scheduled": .bool(mode == .scheduled), "pinned": .bool(mode == .pinned), "token": .bool(token != .none)
        ]
        guard case let .record(controls)? = searchView.searchPolicy("controls", [.record(facts)]) else { return nil }
        return controls
    }

    private func showResults(_ result: ChatPresentationInputQueryResult?, selectIndex: Int?, animated: Bool) {
        guard let document else { return }
        inputContextHelper.present(result: result, in: document, anchor: "glass.panels", selectIndex: selectIndex, animated: animated)
    }

    private func initialize(_ state: ChatHeaderState) {
        tokenDisposable.set(searchView.tokenPromise.get().start(next: { [weak self] state in
            guard let self else { return }
            let peerId = self.inputInteraction.state.peerId
            self.inputInteraction.update { $0.setToken(state) }
            if peerId != self.inputInteraction.state.peerId {
                self.searchView.searchInteractions?.textModified(.init(state: self.searchView.state, request: self.searchView.query, responder: true))
            }
        }))

        searchView.searchInteractions = SearchInteractions({ [weak self] state, _ in
            if state.state == .None {
                self?.parentInteractions.loadingMessage.set(.single(false))
                self?.parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                self?.inputInteraction.update {
                    $0.clearResults()
                    $0.searchState = state
                }
            }
        }, { [weak self] state in
            guard let self else { return }
            self.inputInteraction.update {
                $0.clearResults()
                $0.searchState = state
            }
            self.updateSearchState()
            self.applyEditedQuery(state.request, token: self.searchView.tokenState)
        }, responderModified: { [weak self] state in
            self?.inputInteraction.update { $0.searchState = state }
        })

        let apply = query.get() |> mapToSignal { [weak self] state -> Signal<([Message], SearchMessagesState?, String, Int), NoError> in
            guard let self, let query = state.query else { return .single(([], nil, "", 0)) }
            let page = Signal<SearchMessagesState?, NoError>.single(state.state)
            return (state.state == nil ? page |> delay(0.3, queue: Queue.mainQueue()) : page) |> mapToSignal { [weak self] state in
                guard let self else { return .single(([], nil, "", 0)) }
                let tags: [EmojiTag]
                switch self.inputInteraction.state.tokenState {
                case let .emojiTag(tag): tags = [tag]
                case .from: tags = []
                case .none:
                    guard !query.isEmpty else { return .single(([], nil, "", 0)) }
                    tags = []
                }
                return self.interactions.searchRequest(query, self.inputInteraction.state.peerId, state, tags) |> map { ($0.0, $0.1, query, Int($0.2)) }
            }
        } |> deliverOnMainQueue

        disposable.set(apply.start(next: { [weak self] messages in
            guard let self else { return }
            self.parentInteractions.updateSearchRequest(SearchMessagesResultState(messages.2, messages.0))
            let previous = self.inputInteraction.state
            let previousMessages = previous.messages.0
            let prefixMatches = zip(previousMessages, messages.0).allSatisfy { $0.id == $1.id }
            let result = self.searchView.searchPolicy("page", [.int(previousMessages.count), .int(messages.0.count), .bool(prefixMatches), .int(previous.selectedIndex)])
            let page: LoomRecord?
            if case let .record(fields)? = result { page = fields } else { page = nil }
            self.inputInteraction.update { state in
                state.messages = (messages.0, messages.1)
                state.totalCount = messages.3
                if let index = page?["index"]?.asInt { state.selectedIndex = index }
            }
            if page?["jump"]?.isTruthy == true, let first = messages.0.first {
                self.interactions.jump(first)
            }
            self.parentInteractions.loadingMessage.set(.single(false))
        }))

        rowLoom = ChatHeaderLoomPanels.make(HeaderInputSlot.self, chatInteraction, size: NSMakeSize(380, 40), document: document)
        rowLoom?.input = searchView.presentationView
        rowLoom?.source = "search:field"
        rowLoom?.action = { [weak self] event, args in
            guard let self else { return }
            switch event {
            case .previousSearchResult: self.prevAction()
            case .nextSearchResult: self.nextAction()
            case .searchFrom: self.searchView.initToken()
            case .searchCalendar: self.showCalendar()
            case .cancelSearch: self.cancelSearch()
            case .selectSearchTag:
                guard self.chatInteraction.interactionContext.isPremium, let key = args.first?.asString else { return }
                if key.isEmpty { self.parentInteractions.setLocationTag(nil) }
                else if let tag = self.tag(key) {
                    self.parentInteractions.setLocationTag(.customTag(ReactionsMessageAttribute.messageTag(reaction: tag.tag.reaction), nil))
                }
            default: break
            }
        }
        rowLoom?.layer = { [weak self] name in
            guard name.hasPrefix("searchtag:"), let self, let tag = self.tag(String(name.dropFirst("searchtag:".count))) else { return nil }
            return LoomAnimatedEmoji(InlineStickerItemLayer(account: self.chatInteraction.interactionContext.account, file: tag.file,
                                                            size: NSMakeSize(16, 16), playPolicy: .framesCount(1)))
        }

        updateTheme(theme)
        update(with: state, animated: false)
    }

    func update(with state: ChatHeaderState, animated: Bool) {
        guard case let .search(_, _, _, tags, tag, _) = state.main else { return }
        if let controls = searchControls(inputInteraction.state, token: .none) {
            calendar.hidden = controls["calendar"]?.isTruthy != true
            from.hidden = controls["from"]?.isTruthy != true
        }
        let hadTags = savedTags != nil
        savedTags = tags
        selectedReaction = tag.map { ChatNavigationHooks.savedTagReaction($0.tag.reaction) } ?? .null
        tagRecords = .list((tags ?? []).map { item in
            .record(["reaction": ChatNavigationHooks.savedTagReaction(item.tag.reaction), "key": .string(String(item.file.fileId.id)),
                     "title": item.tag.title.map(Value.string) ?? .null, "count": .int(Int(item.tag.count)),
                     "emojiLabel": .string(item.emoji), "fileEmojiLabel": .string(item.file.customEmojiText ?? "")])
        })
        if tags != nil {
            if let tag { searchView.completeEmojiToken(tag) }
            else {
                searchView.cancelEmojiToken(animated: animated)
                parentInteractions.setLocationTag(nil)
            }
        } else if hadTags {
            searchView.cancelEmojiToken(animated: animated)
        }
        pushRow()
    }

    func updateTheme(_ theme: TelegramPresentationTheme) {
        calendar.image = theme.icons[.chat_search_calendar]
        cancel.image = theme.icons[.chat_search_cancel]
        from.image = theme.icons[.chat_search_from]
        let transparent = theme.colors.grayBackground.withAlphaComponent(0.5)
        searchView.searchTheme = SearchTheme(transparent, theme.search.searchImage, theme.search.clearImage, theme.search.placeholder, theme.search.textColor, theme.search.placeholderColor)
        rowLoom?.updateLocalizationAndTheme(theme: theme)
        updateSearchState(refreshCounter: true)
    }

    private func updateSearchState(refreshCounter: Bool = false, controls: LoomRecord? = nil) {
        let state = inputInteraction.state
        if let controls = controls ?? searchControls(state, token: state.tokenState) {
            prev.enabled = controls["previous"]?.isTruthy == true
            next.enabled = controls["next"]?.isTruthy == true
        }
        next.image = next.enabled ? theme.icons[.chat_search_next] : theme.icons[.chat_search_next_disabled]
        prev.image = prev.enabled ? theme.icons[.chat_search_prev] : theme.icons[.chat_search_prev_disabled]
        pushRow(refreshCounter: refreshCounter)
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition, animateCounter: Bool = false) {
        width = size.width
        rowLoom?.updateLayout(size: NSMakeSize(size.width, 40), transition: transition)
        let plan = planRow(animated: animateCounter)
        let fieldSize = NSMakeSize(CGFloat(plan?["field"]?.asDouble ?? 0), 30)
        let field = searchView.presentationView
        transition.updateFrame(view: field, frame: NSRect(origin: field.frame.origin, size: fieldSize))
        pushRow(layout: plan)
        inputContextHelper.updateLayout(animated: transition.isAnimated)
    }

    func remove() {
        guard !isRemoved else { return }
        isRemoved = true
        searchView.searchInteractions = nil
        tokenDisposable.set(nil)
        disposable.set(nil)
        contextQueryState?.1.dispose()
        contextQueryState = nil
        inputContextHelper.dismiss()
        parentInteractions.loadingMessage.set(.single(false))
        resetResults()
    }

    func applySearchResponder(_ animated: Bool = false) {
        guard !isRemoved else { return }
        searchView.presentationView.layoutSubtreeIfNeeded()
        if searchView.state == .Focus, let window = searchView.window, window.firstResponder != searchView.field.textInput {
            _ = window.makeFirstResponder(searchView.field.textInput)
        }
        searchView.change(state: .Focus, animated)
    }

    private func showCalendar() {
        let interaction = parentInteractions
        _ = ChatNavigationHooks.shared.showCalendar(interaction, Date(), {}, interactions.calendarAction)
    }

    private func closeCalendarPopover() {
        if !calendar.hidden, let window = searchView.window as? Window {
            LoomPopovers.closeAll(in: window)
        }
    }

    private func cancelSearch() {
        resetResults()
        interactions.cancel()
    }

    private func resetResults() {
        inputInteraction.reset()
        parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
    }

    func prevAction() {
        stepSearchResult(previous: true)
    }

    func nextAction() {
        stepSearchResult(previous: false)
    }

    private func stepSearchResult(previous: Bool) {
        let state = inputInteraction.state
        if let index = searchView.searchPolicy("step", [.bool(previous), .int(state.selectedIndex), .int(state.messages.0.count)])?.asInt {
            inputInteraction.update { $0.selectedIndex = index }
        }
        _ = searchView.window?.makeFirstResponder(nil)
        if let currentMessage = inputInteraction.currentMessage {
            interactions.jump(currentMessage)
        }
    }

    private func updateCount(current: Int, total: Int, animated: Bool) {
        guard countState.current != current || countState.total != total else { return }
        countState = (current, total)
        updateLayout(size: NSMakeSize(width, 40), transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate,
                     animateCounter: animated)
    }

    private func planRow(animated: Bool = false, refresh: Bool = false) -> LoomRecord? {
        let buttons = [prev, next, from, calendar, cancel].compactMap { $0.hidden ? nil : Value.double(Double($0.width)) }
        let facts: LoomRecord = ["width": .double(Double(width)), "buttons": .list(buttons),
                                 "current": .int(countState.current), "total": .int(countState.total)]
        if !animated, !refresh, let rowPlan, facts == rowPlan.facts { return rowPlan.layout }
        guard let plan = document?.request("searchRowPlan", facts.merging([
            "previous": counterState, "animated": .bool(animated), "refresh": .bool(refresh)
        ])) else { return nil }
        counterState = plan["state"] ?? .null
        rowPlan = (facts, plan)
        return plan
    }

    @discardableResult
    private func pushRow(layout: LoomRecord? = nil, refreshCounter: Bool = false) -> CGFloat {
        guard let rowLoom, let layout = layout ?? planRow(refresh: refreshCounter) else { return searchView.presentationView.frame.width }
        let trailing = [next, from, calendar, cancel].filter { !$0.hidden }
        let field = CGFloat(layout["field"]?.asDouble ?? 0)
        func button(_ item: ChatSearchControllerButton) -> Value {
            guard case let .record(asset) = rowLoom.asset(item.id, item.image) else { return .null }
            return .record(asset.merging(["id": .string(item.id), "enabled": .bool(item.enabled)]))
        }
        let images = rowLoom.images as? ChatHeaderClusterImages
        let context = chatInteraction.interactionContext
        if case let .emojiTag(tag) = searchView.tokenState {
            images?.deferred = (ChatHeaderClusterImages.prefix + "tag.\(tag.file.fileId.id)", { [account = context.account] size, scale in
                ChatHeaderPanelsHooks.shared.emojiImage(tag.file, account, size, scale, theme.colors.accent)
            })
        } else { images?.deferred = nil }
        var fields: LoomRecord = [
            "searchWidth": .double(field), "scale": .double(System.backingScale), "count": layout["counter"] ?? .null,
            "leading": .list([button(prev)]), "trailing": .list(trailing.map(button)), "tokens": searchView.tokens,
            "tokenEmoji": .string(images?.deferred?.name ?? "")
        ]
        if savedTags != nil {
            fields["isPremium"] = .bool(context.isPremium)
            fields["assets"] = .record(["lock": rowLoom.asset("lock", theme.icons[.chat_search_premium_lock]),
                                         "arrow": rowLoom.asset("arrow", theme.icons[.chat_search_chevron])])
            fields["selected"] = selectedReaction
            fields["tags"] = tagRecords
        }
        rowLoom.push(.record(fields))
        return field
    }

    private func tag(_ key: String) -> EmojiTag? {
        guard let id = Int64(key) else { return nil }
        return savedTags?.first { $0.file.fileId.id == id }
    }

    private func publishResults(animated: Bool, suggestions: (CSearchContextState) -> [Peer] = { _ in [] }) {
        let query = self.query
        inputInteraction.update(animated: animated) { state in
            let messages = state.searchState.responder ? state.messages : ([], nil)
            let request = state.searchState.request
            let peers = suggestions(state)
            state.inputQueryResult = .searchMessages((messages.0, messages.1, { next in
                query.set(SearchStateQuery(request, next))
            }), peers, request)
        }
    }

    private func applySearchInput(_ value: CSearchContextState, previous oldValue: CSearchContextState, animated: Bool) {
        guard !isRemoved else { return }
        let controls = searchControls(value, token: value.tokenState)
        if let current = controls?["current"]?.asInt, let total = controls?["total"]?.asInt {
            updateCount(current: current, total: total, animated: animated)
        }
        updateSearchState(controls: controls)
        guard let peer = chatInteraction.presentation.peer else { return }
        if value.inputQueryResult != oldValue.inputQueryResult {
            showResults(value.inputQueryResult, selectIndex: controls?["suggestionIndex"]?.asInt, animated: animated)
        }
        if let controls {
            from.hidden = controls["from"]?.isTruthy != true
            if controls["closeCalendar"]?.isTruthy == true { closeCalendarPopover() }
            calendar.hidden = controls["calendar"]?.isTruthy != true
        }
        let field = pushRow()
        searchView.field.setSize(NSMakeSize(field, searchView.presentationView.frame.height), animated: animated)

        let context = chatInteraction.interactionContext
        switch value.tokenState {
        case .none where (peer.isSupergroup || peer.isGroup) && chatInteraction.mode == .history:
            publishResults(animated: animated) { state in
                if state.searchState.responder, case let .searchMessages(_, peers, _)? = state.inputQueryResult {
                    return peers
                }
                return []
            }
            if let (updatedQuery, updates) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], .mention(query: value.searchState.request, includeRecent: false), currentQuery: contextQueryState?.0, context: context, includeSelf: true) {
                contextQueryState?.1.dispose()
                contextQueryState = (updatedQuery, (updates |> deliverOnMainQueue).start(next: { [weak self] result in
                    self?.publishResults(animated: animated) { state in
                        let inputQueryResult = result(state.inputQueryResult)
                        if state.searchState.responder, !state.searchState.request.isEmpty, state.messages.1 != nil,
                           case let .mentions(peers)? = inputQueryResult {
                            return peers
                        }
                        return []
                    }
                }))
            }
        case let .from(query, false):
            if let (updatedQuery, updates) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], .mention(query: query, includeRecent: false), currentQuery: contextQueryState?.0, context: context, includeSelf: true) {
                contextQueryState?.1.dispose()
                var inScope = true
                var synchronousResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                let apply: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?) -> Void = { [weak self] result in
                    self?.inputInteraction.update(animated: animated) {
                        $0.inputQueryResult = result($0.inputQueryResult)
                        $0.clearResults()
                    }
                }
                contextQueryState = (updatedQuery, (updates |> deliverOnMainQueue).start(next: { result in
                    if Thread.isMainThread && inScope {
                        inScope = false
                        synchronousResult = result
                    } else {
                        apply(result)
                    }
                }))
                inScope = false
                if let synchronousResult { apply(synchronousResult) }
            }
        default:
            publishResults(animated: animated)
        }
    }

    private func applyEditedQuery(_ request: String, token: TokenSearchState) {
        let peer = chatInteraction.presentation.peer
        let incompleteSender: Bool
        if case .from(_, false) = token { incompleteSender = true } else { incompleteSender = false }
        let facts: LoomRecord = [
            "request": .string(request), "senderKeyword": .string(L.chat.searchFrom),
            "token": .bool(token != .none), "incompleteSender": .bool(incompleteSender),
            "group": .bool(peer?.isGroup == true), "supergroup": .bool(peer?.isSupergroup == true)
        ]
        guard case let .record(plan)? = searchView.searchPolicy("draft", [.record(facts)]),
              let published = plan["published"]?.asString else { return }
        let plannedQuery = SearchStateQuery(plan["query"]?.asString, nil)
        if plan["chooseSender"]?.isTruthy == true {
            query.set(plannedQuery)
            parentInteractions.updateSearchRequest(SearchMessagesResultState(published, []))
            searchView.initToken()
            return
        }
        parentInteractions.updateSearchRequest(SearchMessagesResultState(published, []))
        parentInteractions.loadingMessage.set(.single(plan["loading"]?.isTruthy == true))
        query.set(plannedQuery)
        if plan["clearTag"]?.isTruthy == true { parentInteractions.setLocationTag(nil) }
    }

    private func resetSearchForLocationChange() {
        let request = searchView.query
        parentInteractions.updateSearchRequest(SearchMessagesResultState(request, []))
        inputInteraction.update { $0.clearResults() }
        parentInteractions.loadingMessage.set(.single(true))
        query.set(SearchStateQuery(request, nil))
        parentInteractions.setLocationTag(nil)
    }


}
