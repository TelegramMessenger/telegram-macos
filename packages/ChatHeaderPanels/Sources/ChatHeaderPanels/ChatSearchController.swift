import Foundation
import ChatCore
import LoomApp
import TelegramCore
import SwiftSignalKit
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
    var image: LoomPixelImage?

    var width: CGFloat { image?.pointSize(scale: System.backingScale).width ?? 0 }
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
    private var tagFrames: [EmojiFrameRegistration?] = []
    private var tokenFrame: EmojiFrameRegistration?
    private var selectedReaction: Value = .null
    private var width: CGFloat = 0

    private let interactions: ChatSearchInteractions
    private let chatInteraction: ChatInteraction
    private let parentInteractions: ChatInteraction
    private let query = ValuePipe<(String?, SearchMessagesState?)>()
    private let disposable = MetaDisposable()
    private let inputContextHelper: (any ChatSearchInputContextHelper)?
    private var suggestions: Disposable?
    private var inputQueryResult: ChatPresentationInputQueryResult?
    private var input = SearchState(state: .None, request: "")
    private var sender: EnginePeer.Id?
    private var results: (messages: [EngineRawMessage], page: SearchMessagesState?, total: Int) = ([], nil, 0)
    private let subscriptions = DisposableSet()
    private var isRemoved = false
    private weak var document: ChatHeaderDocumentView?

    var documentRowKey: String { rowLoom?.documentKey ?? "" }
    var documentTagsKey: String { savedTags == nil ? "" : documentRowKey }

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
        self.chatInteraction.update { $0.updatingHeader { $0.peer = chatInteraction.presentation.peer } }
        self.inputContextHelper = ChatHeaderPanelsHooks.makeSearchInputContextHelper(self.chatInteraction)

        if let initialString { searchView.setString(initialString) }

        self.chatInteraction.movePeerToInput = { [weak self] in self?.selectSender(EnginePeer($0)) }
        self.chatInteraction.focusMessageId = { [weak self] fromId, messageId, state in
            guard let self else { return }
            let index = self.results.messages.firstIndex { $0.id == messageId.messageId }
            if let index { self.interactions.jump(EngineMessage(self.results.messages[index]), state) } else { self.parentInteractions.focusMessageId(fromId, messageId, state) }
            self.applySearchInput(index: index ?? -1)
            _ = self.searchView.presentationView.window?.makeFirstResponder(nil)
        }

        initialize(state, document: document, initialString: initialString)

        parentInteractions.loadingMessage.set(.single(false))
        subscriptions.add((parentInteractions.loadingMessage.get() |> deliverOnMainQueue).start(next: { [weak self] in self?.searchView.isLoading = $0 }))
        if let initialPeer { selectSender(initialPeer) }
        var previousLocation = chatInteraction.presentation.chatLocation
        let locations = chatInteraction.chatLocationUpdates |> map { $0.value } |> distinctUntilChanged |> deliverOnMainQueue
        subscriptions.add(locations.start(next: { [weak self] location in
            guard let self, location != previousLocation else { return }
            previousLocation = location
            let request = self.searchView.query
            self.parentInteractions.updateSearchRequest(SearchMessagesResultState(request, []))
            self.clearResults()
            self.parentInteractions.loadingMessage.set(.single(true))
            self.query.putNext((request, nil))
            self.parentInteractions.setLocationTag(nil)
        }))
    }

    deinit {
        subscriptions.dispose()
        if !isRemoved { parentInteractions.updateSearchRequest(SearchMessagesResultState("", [])) }
        disposable.dispose()
        suggestions?.dispose()
    }

    private func searchControls(index: Int? = nil, token: TokenSearchState) -> LoomRecord? {
        let peer = chatInteraction.presentation.peer
        let mode = chatInteraction.mode
        let facts: LoomRecord = [
            "loaded": .int(results.messages.count), "index": index.map(Value.int) ?? .null,
            "total": .int(results.total), "answered": .bool(results.page != nil),
            "group": .bool(peer?.isGroup == true), "supergroup": .bool(peer?.isSupergroup == true), "monoforum": .bool(peer?.isMonoForum == true),
            "history": .bool(mode == .history), "thread": .bool(mode.isThreadMode), "topic": .bool(mode.isTopicMode),
            "scheduled": .bool(mode == .scheduled), "pinned": .bool(mode == .pinned), "token": .bool(token != .none)
        ]
        guard case let .record(controls)? = searchView.searchPolicy("controls", [.record(facts)]) else { return nil }
        return controls
    }

    private func initialize(_ state: ChatHeaderState, document: ChatHeaderDocumentView, initialString: String?) {
        searchView.onSearch = { [weak self] event, state in
            guard let self, !isRemoved else { return }
            switch event {
            case "searchState":
                guard state.state == .None else { return }
                parentInteractions.loadingMessage.set(.single(false))
                parentInteractions.updateSearchRequest(SearchMessagesResultState(state.request, []))
                input = state
                clearResults()
            case "searchText":
                let token = searchView.tokenState
                switch token {
                case .from(_, true): break
                default: sender = nil
                }
                input = state
                clearResults()
                applyEditedQuery(state.request, token: token)
            default:
                guard input != state else { return }
                input = state
                applySearchInput()
            }
        }

        let apply = query.signal() |> mapToSignal { [weak self] query, cursor -> Signal<([EngineRawMessage], SearchMessagesState?, String, Int), NoError> in
            guard let query else { return .single(([], nil, "", 0)) }
            let page = Signal<SearchMessagesState?, NoError>.single(cursor)
            return (cursor == nil ? page |> delay(0.3, queue: Queue.mainQueue()) : page) |> mapToSignal { [weak self] state in
                guard let self else { return .single(([], nil, "", 0)) }
                let token = self.searchView.tokenState
                if token == .none, query.isEmpty { return .single(([], nil, "", 0)) }
                let tags: [EmojiTag] = if case let .emojiTag(tag) = token { [tag] } else { [] }
                return self.interactions.searchRequest(query, self.sender, state, tags) |> map { ($0.0, $0.1, query, Int($0.2)) }
            } |> deliverOnMainQueue
        }

        disposable.set(apply.start(next: { [weak self] messages in
            guard let self else { return }
            self.parentInteractions.updateSearchRequest(SearchMessagesResultState(messages.2, messages.0))
            let previous = self.results.messages
            let prefixMatches = zip(previous, messages.0).allSatisfy { $0.id == $1.id }
            let result = self.searchView.searchPolicy("page", [.int(previous.count), .int(messages.0.count), .bool(prefixMatches)])
            let page: LoomRecord? = if case let .record(fields)? = result { fields } else { nil }
            let changed = page?["jump"]?.isTruthy == true || self.results.page != messages.1 || self.results.total != messages.3
                || previous.count != messages.0.count || !previous.elementsEqual(messages.0, by: isEqualMessages)
            self.results = (messages.0, messages.1, messages.3)
            if changed { self.applySearchInput() }
            if page?["jump"]?.isTruthy == true, let first = messages.0.first {
                self.interactions.jump(EngineMessage(first), nil)
            }
            self.parentInteractions.loadingMessage.set(.single(messages.1 == nil && !messages.0.isEmpty))
        }))

        if let initialString { query.putNext((initialString, nil)) }
        rowLoom = ChatHeaderLoomPanels.make(HeaderInputSlot.self, chatInteraction, document: document)
        rowLoom?.input = searchView.presentationView
        rowLoom?.source = "search:field"
        rowLoom?.action = { [weak self] event, args in
            guard let self else { return }
            switch event {
            case .previousSearchResult: self.prevAction()
            case .nextSearchResult: self.nextAction()
            case .searchFrom: self.searchView.initToken()
            case .searchCalendar: _ = self.parentInteractions.showCalendar(at: Date())
            case .cancelSearch:
                self.resetResults()
                self.interactions.cancel()
            case .selectSearchTag:
                guard self.chatInteraction.interactionContext.isPremium, let key = args.first?.asString else { return }
                if key.isEmpty { self.parentInteractions.setLocationTag(nil) }
                else if let tag = self.tag(key) {
                    self.parentInteractions.setLocationTag(.customTag(ReactionsMessageAttribute.messageTag(reaction: tag.tag.reaction), nil))
                }
            default: break
            }
        }
        updateTheme(theme)
        update(with: state, animated: false)
    }

    func update(with state: ChatHeaderState, animated: Bool) {
        guard case let .search(_, _, _, tags, tag, _) = state.main else { return }
        if let controls = searchControls(token: searchView.tokenState) {
            calendar.hidden = controls["calendar"]?.isTruthy != true
            from.hidden = controls["from"]?.isTruthy != true
        }
        let hadTags = savedTags != nil
        let context = chatInteraction.interactionContext
        if savedTags != tags {
            savedTags = tags
            tagFrames = (tags ?? []).map { EmojiFrames.register(file: $0.file, context: context) }
            tagRecords = .list(zip(tags ?? [], tagFrames).map { item, frame in
                .record(["reaction": ChatNavigationHooks.savedTagReaction(item.tag.reaction), "key": .string(String(item.file.fileId.id)),
                         "title": item.tag.title.map(Value.string) ?? .null, "count": .int(Int(item.tag.count)),
                         "emojiLabel": .string(item.emoji), "fileEmojiLabel": .string(item.file.customEmojiText ?? ""),
                         "frameKey": .string(frame?.key ?? "")])
            })
        }
        selectedReaction = tag.map { ChatNavigationHooks.savedTagReaction($0.tag.reaction) } ?? .null
        if searchView.tokenState != (tag.map(TokenSearchState.emojiTag) ?? .none) {
            tokenFrame = tags == nil ? nil : tag.flatMap { EmojiFrames.register(file: $0.file, context: context) }
        }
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
        searchView.updateTheme(theme)
        updateButtons(searchControls(token: searchView.tokenState))
        pushRow(refreshCounter: true)
    }

    private func updateButtons(_ controls: LoomRecord?) {
        if let controls {
            prev.enabled = controls["previous"]?.isTruthy == true
            next.enabled = controls["next"]?.isTruthy == true
        }
        next.image = next.enabled ? theme.icons[.chat_search_next] : theme.icons[.chat_search_next_disabled]
        prev.image = prev.enabled ? theme.icons[.chat_search_prev] : theme.icons[.chat_search_prev_disabled]
    }

    func updateLayout(width: CGFloat, animated: Bool) {
        self.width = width
        placeRow(animated: animated)
        if let document { inputContextHelper?.updateLayout(in: document) }
    }

    private func placeRow(animated: Bool, counts: Bool = false) {
        let plan = planRow(animated: counts)
        searchView.presentationView.dispatch("searchPlate", [plan?["plate"] ?? .null])
        searchView.setWidth(CGFloat(plan?["field"]?.asDouble ?? 0), animated: animated)
        pushRow(layout: plan)
    }

    func remove() {
        guard !isRemoved else { return }
        isRemoved = true
        searchView.onSearch = nil
        disposable.set(nil)
        suggestions?.dispose()
        suggestions = nil
        inputContextHelper?.dismiss()
        parentInteractions.loadingMessage.set(.single(false))
        resetResults()
    }

    func selectSender(_ peer: EnginePeer) {
        sender = peer.id
        searchView.completeToken(peer._asPeer().compactDisplayTitle)
    }

    func applySearchResponder(_ animated: Bool) {
        searchView.presentationView.layoutSubtreeIfNeeded()
        searchView.focus(animated)
    }

    private func closeCalendarPopover() {
        if !calendar.hidden, let window = searchView.presentationView.hostWindow {
            LoomPopovers.closeAll(in: window)
        }
    }

    private func resetResults() {
        sender = nil
        input = SearchState(state: .None, request: "")
        clearResults()
        parentInteractions.updateSearchRequest(SearchMessagesResultState("", []))
    }

    func prevAction() { stepSearchResult(previous: true) }

    func nextAction() { stepSearchResult(previous: false) }

    private func stepSearchResult(previous: Bool) {
        guard case let .record(step)? = searchView.searchPolicy("step", [.bool(previous), .int(results.messages.count)]) else { return }
        if step["changed"]?.isTruthy == true { applySearchInput() }
        if let page = results.page, step["wantsOlder"]?.isTruthy == true {
            parentInteractions.loadingMessage.set(.single(true))
            query.putNext((searchView.query, page))
        }
        _ = searchView.presentationView.window?.makeFirstResponder(nil)
        if let index = step["index"]?.asInt, results.messages.indices.contains(index) {
            interactions.jump(EngineMessage(results.messages[index]), nil)
        }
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
        let context = chatInteraction.interactionContext
        var fields: LoomRecord = [
            "searchWidth": .double(field), "scale": .double(System.backingScale), "count": layout["counter"] ?? .null,
            "leading": .list([button(prev)]), "trailing": .list(trailing.map(button)), "tokens": searchView.tokens,
            "tokenEmoji": .string(tokenFrame?.key ?? "")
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

    private func clearResults() {
        results = ([], nil, 0)
        applySearchInput(index: -1)
    }

    private func present(_ result: ChatPresentationInputQueryResult?, index: Int?) {
        guard !isRemoved, inputQueryResult != result, let document else { return }
        inputQueryResult = result
        inputContextHelper?.present(result: result, in: document, anchor: "glass.panels", selectIndex: index, animated: true)
    }

    private func publishResults(_ peers: [EngineRawPeer], index: Int?) {
        let request = input.request
        let messages = input.responder ? results.messages : []
        let cursor = input.responder ? results.page : nil
        present(.searchMessages((messages, cursor, { [query] in query.putNext((request, $0)) }), peers, request), index: index)
    }

    private func applySearchInput(index: Int? = nil) {
        guard !isRemoved else { return }
        let token = searchView.tokenState
        guard let controls = searchControls(index: index, token: token) else { return }
        if controls["closeCalendar"]?.isTruthy == true { closeCalendarPopover() }
        from.hidden = controls["from"]?.isTruthy != true
        calendar.hidden = controls["calendar"]?.isTruthy != true
        let counts = (controls["current"]?.asInt ?? 0, controls["total"]?.asInt ?? 0)
        let changed = countState != counts
        countState = counts
        updateButtons(controls)
        if changed {
            placeRow(animated: true, counts: true)
        } else {
            searchView.setWidth(pushRow(), animated: true)
        }
        guard chatInteraction.presentation.peer != nil else { return }

        suggestions?.dispose()
        suggestions = nil
        let selected = controls["suggestionIndex"]?.asInt
        let member: String?
        if case let .from(query, false) = token {
            member = query
        } else {
            member = nil
            let includePeers = controls["suggestMembers"]?.isTruthy == true
            if includePeers, input.responder, case let .searchMessages(_, peers, _)? = inputQueryResult {
                publishResults(peers, index: selected)
            } else {
                publishResults([], index: selected)
            }
            guard includePeers else { return }
        }
        let mention = ChatPresentationInputQuery.mention(query: member ?? input.request, includeRecent: false)
        guard let (_, updates) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], mention, currentQuery: nil, context: chatInteraction.interactionContext, includeSelf: true) else { return }
        suggestions = (updates |> deliverOnMainQueue).start(next: { [weak self] update in
            guard let self, !isRemoved else { return }
            let result = update(inputQueryResult)
            if member != nil {
                present(result, index: selected)
            } else if input.responder, !input.request.isEmpty, results.page != nil, case let .mentions(peers)? = result {
                publishResults(peers, index: selected)
            } else {
                publishResults([], index: selected)
            }
        })
    }

    private func applyEditedQuery(_ request: String, token: TokenSearchState) {
        let peer = chatInteraction.presentation.peer
        let incompleteSender = if case .from(_, false) = token { true } else { false }
        let facts: LoomRecord = [
            "request": .string(request),
            "token": .bool(token != .none), "incompleteSender": .bool(incompleteSender),
            "group": .bool(peer?.isGroup == true), "supergroup": .bool(peer?.isSupergroup == true)
        ]
        guard case let .record(plan)? = searchView.searchPolicy("draft", [.record(facts)]) else { return }
        if let words = plan["words"]?.asString { return searchView.initToken(words: words) }
        parentInteractions.updateSearchRequest(SearchMessagesResultState(request, []))
        parentInteractions.loadingMessage.set(.single(plan["loading"]?.isTruthy == true))
        query.putNext((plan["query"]?.asString, nil))
        if plan["clearTag"]?.isTruthy == true { parentInteractions.setLocationTag(nil) }
    }
}
