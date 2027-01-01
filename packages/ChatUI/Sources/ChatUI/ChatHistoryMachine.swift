import ChatCore
import ChatHistoryModel
import ChatModeTypes
import LoomApp
import TelegramContext
import TelegramCore

struct ChatHistoryWindow: Equatable {
    var messages: [EngineMessage.Index] = []
    var hasEarlier = false
    var hasLater = false
    var holeEarlier = false
    var holeLater = false
    var endsAtNewest = false
    var isLoading = false
    var isAnchorOnly = false
    var readIndex: EngineMessage.Index?
    var endsLater: Bool { !hasLater && !holeLater }
}

struct ChatHistoryChange {
    var type: ChatHistoryViewUpdateType = .Generic(type: .Generic)
    var scroll: ChatHistoryViewScrollPosition?
    var side: TableSavingSide?

    private var weight: Int {
        switch type {
        case .Initial: return 2
        case .Generic(.Generic): return 0
        case .Generic: return 1
        }
    }

    func followed(by next: ChatHistoryChange) -> ChatHistoryChange {
        ChatHistoryChange(type: weight > next.weight ? type : next.type, scroll: next.scroll ?? scroll, side: next.side ?? side)
    }
}

struct ChatHistoryAnswer {
    var input: ChatHistoryLocationInput
    var serial = 1
    var change = ChatHistoryChange()
    var window: ChatHistoryWindow?
    var target: EngineMessage.Index?
    var view: EngineRawMessageHistoryView?
    var initialData = ChatHistoryCombinedInitialData.empty
    var mainMessages: [EngineRawMessage] = []
    var emoji: [String: StickerPackItem] = [:]

    var fillsHole: Bool { change.type == .Generic(type: .FillHole) }
}

struct ChatHistoryMachine {
    struct Rules {
        var windowCount = 30
        var pageCount = 90
        var isCustom = false
        var hidesHistory = false
        var readsLiveEdge = false
        var scrollsToUnread = false
        var isProfile = false
    }

    struct Place {
        var visible: [EngineMessage.Index] = []
        var showsOldestRow = false
        var showsNewestRow = false
        var followsNewest = false

        var middle: EngineMessage.Index? { visible.isEmpty ? nil : visible[visible.count / 2] }
    }

    struct Jump {
        enum Target: Equatable {
            case message(EngineMessage.Id)
            case newest
            case oldest
        }

        var target: Target
        var scroll: TableScrollState
    }

    enum Edge {
        case newer
        case older
    }

    enum Unread: Equatable {
        case awaiting
        case at(EngineMessage.Index?)
    }

    enum Event {
        case show(ChatHistoryLocation, ChatLocation, tag: EngineHistoryViewInputTag?)
        case answered(ChatHistoryAnswer, Place)
        case liveEdge([EngineRawMessageHistoryEntry], request: Int32, Place)
        case scrolled(Place, toward: Edge?)
        case jump(Jump)
        case cancelJump
        case unreadAnchor(EngineMessage.Index)
        case applied(request: Int32)
    }

    enum Effect: Equatable {
        case load(ChatHistoryLocationInput)
        case loadMoreContents
        case preload(ChatHistoryLocationInput)
        case promotePreload
        case cancelPreload
        case readLiveEdge(above: EngineMessage.Index, request: Int32)
        case leaveMessage
        case leaveTopic
        case finishJump(landed: Bool)
        case scrollToUnread
    }

    let rules: Rules
    private(set) var request: ChatHistoryLocationInput?
    private(set) var answer: ChatHistoryAnswer?
    private(set) var preload: (input: ChatHistoryLocationInput, jump: Jump)?
    private(set) var heldBack: [EngineRawMessageHistoryEntry] = []
    private(set) var unread = Unread.awaiting
    private(set) var inputs = ChatHistoryInputs()
    private(set) var overlay = ChatHistoryOverlay()
    private var awaited: Set<PartialKeyPath<ChatHistoryInputs>> = []
    private var change: (request: Int32, value: ChatHistoryChange)?
    private var landing: Place?
    private var applied: Int32?
    private var seen = 0
    private var readsEdgeBeforeRefill = false
    private var lastId: Int32 = 0
    private var answerRevision = 0
    private var inputsRevision = 0
    private var isDirty = false

    init(rules: Rules = Rules()) {
        self.rules = rules
        self.unread = rules.hidesHistory ? .at(nil) : .awaiting
    }

    var isWaitingForFrame: Bool {
        guard isDirty, awaited.isEmpty, let request else { return false }
        guard let shown = answer?.input else { return rules.isProfile && !inputs.search.query.isEmpty }
        return shown.chatLocation == request.chatLocation && shown.tag == request.tag
    }

    private var isAnswered: Bool { answer != nil && answer?.input.id == request?.id }

    var canCoalesce: Bool {
        guard landing == nil, let update = change?.value, let applied else { return false }
        return applied == answer?.input.id && update.scroll == nil && update.type == .Generic(type: .Generic)
    }

    mutating func frame(timeDifference: Double) -> ChatHistoryFrame? {
        guard isWaitingForFrame, let request else { return nil }
        let change = self.change?.value ?? ChatHistoryChange()
        self.change = nil
        isDirty = false
        let readIndex: EngineMessage.Index?
        if case let .at(index) = unread { readIndex = index } else { readIndex = nil }
        return ChatHistoryFrame(answer: answer ?? ChatHistoryAnswer(input: request), change: change, readIndex: readIndex, heldBack: heldBack, inputs: inputs, overlay: overlay,
                                timeDifference: timeDifference, answerRevision: answerRevision, inputsRevision: inputsRevision)
    }

    mutating func expect(_ input: PartialKeyPath<ChatHistoryInputs>) {
        awaited.insert(input)
    }

    mutating func set<Value: Equatable>(_ input: WritableKeyPath<ChatHistoryInputs, Value>, _ value: Value) {
        awaited.remove(input)
        guard inputs[keyPath: input] != value else { return }
        inputs[keyPath: input] = value
        reviseInputs()
    }

    mutating func set(overlay value: ChatHistoryOverlay) {
        guard overlay != value else { return }
        overlay = value
        isDirty = true
    }

    mutating func handle(_ event: Event) -> [Effect] {
        switch event {
        case let .show(content, chatLocation, tag):
            if rules.isProfile, content.isAtUpperBound, request?.chatLocation == chatLocation, request?.tag == tag {
                guard request?.content != content else { return [] }
                answer = nil
            }
            landing = nil
            return show(content, chatLocation, tag)
        case let .answered(answer, place):
            if answer.input.id == preload?.input.id { return preloaded(answer) }
            return answer.input.id == request?.id ? answered(answer, landing ?? place) : []
        case let .liveEdge(entries, id, place): return id == request?.id ? readEdge(entries, landing ?? place) : []
        case let .scrolled(place, edge): return scrolled(place, toward: edge)
        case let .jump(jump): return start(jump)
        case .cancelJump: return cancelJump()
        case let .unreadAnchor(index):
            unread = .at(index)
            reviseInputs()
            return [.scrollToUnread]
        case let .applied(id):
            applied = id
            if change == nil { landing = nil }
            return []
        }
    }

    private mutating func reviseInputs() {
        inputsRevision += 1
        isDirty = true
    }

    private mutating func nextId() -> Int32 {
        lastId += 1
        return lastId
    }

    private mutating func show(_ content: ChatHistoryLocation, _ chatLocation: ChatLocation, _ tag: EngineHistoryViewInputTag?) -> [Effect] {
        var input = ChatHistoryLocationInput(content: content, chatLocation: chatLocation, tag: tag, id: nextId())
        let entersTopic = request?.chatLocation != chatLocation
        guard entersTopic || request?.tag != tag else {
            if case .Navigation = content { input.keptMessageIds = Set((answer?.window?.messages ?? []).map(\.id)) }
            return load(input)
        }
        let leaves = request != nil
        let cancelled = cancelJump()
        heldBack = []
        if entersTopic, !rules.hidesHistory { unread = .awaiting }
        return cancelled + (leaves ? [.leaveMessage] : []) + (leaves && entersTopic ? [.leaveTopic] : []) + load(input)
    }

    private mutating func load(_ input: ChatHistoryLocationInput, promotingPreload: Bool = false) -> [Effect] {
        request = input
        seen = 0
        readsEdgeBeforeRefill = false
        if landing != nil { change = change.map { (input.id, $0.value) } }
        return [promotingPreload ? .promotePreload : .load(input)]
    }

    private mutating func reload(around place: Place) -> [Effect] {
        guard let request else { return [] }
        return load(request.afterHoleChange(visibleAnchor: place.middle, shownMessages: answer?.window?.messages ?? [],
                                           count: landing == nil ? rules.windowCount : rules.pageCount, id: nextId()))
    }

    private func unloads(_ place: Place, _ next: ChatHistoryWindow?) -> Bool {
        guard !rules.isCustom, !place.followsNewest, applied == request?.id, let next, next.hasEarlier, let oldest = place.visible.first,
              let shown = answer?.window?.messages.first, let first = next.messages.first else { return false }
        return shown <= oldest && oldest < first
    }

    private mutating func answered(_ next: ChatHistoryAnswer, _ place: Place) -> [Effect] {
        if rules.isProfile {
            guard let window = next.window, !window.isLoading || !window.messages.isEmpty else { return [] }
        }
        let isNew = next.serial != seen
        seen = next.serial
        if next.fillsHole, !rules.isCustom, !rules.isProfile { return isNew ? refill(place) : [] }
        guard let request else { return [] }
        if !rules.isProfile, unloads(place, next.window) { return reload(around: place) }
        answer = next
        answer?.input = request
        answerRevision += 1
        isDirty = true
        guard isNew else { return [] }
        let pending = change.flatMap { $0.request == request.id ? $0.value : nil }
        var change = pending?.followed(by: next.change) ?? next.change
        if landing != nil, let scroll = pending?.scroll { change.scroll = scroll }
        self.change = (request.id, change)
        return resolveUnread() + refreshHeldBack()
    }

    private mutating func resolveUnread() -> [Effect] {
        guard unread == .awaiting, let window = answer?.window, !window.isLoading, !window.isAnchorOnly else { return [] }
        let index = window.readIndex.flatMap { index in window.messages.last.map { index.id >= $0.id } == true ? nil : index }
        unread = .at(index)
        reviseInputs()
        return rules.scrollsToUnread && index != nil && !window.messages.isEmpty ? [.scrollToUnread] : []
    }

    private mutating func refreshHeldBack() -> [Effect] {
        guard let last = heldBack.last?.index, let request else { return [] }
        guard let window = answer?.window, !window.hasLater, let newest = window.messages.last, last > newest else {
            hold([])
            return []
        }
        return [.readLiveEdge(above: newest, request: request.id)]
    }

    private mutating func hold(_ entries: [EngineRawMessageHistoryEntry]) {
        guard !heldBack.isEmpty || !entries.isEmpty else { return }
        heldBack = entries
        reviseInputs()
    }

    private mutating func refill(_ place: Place) -> [Effect] {
        guard !readsEdgeBeforeRefill, let request else { return [] }
        guard isAnswered, applied == request.id, let window = answer?.window else {
            return show(request.content, request.chatLocation, request.tag)
        }
        if rules.readsLiveEdge, request.tag == nil, request.chatLocation.threadId == nil, place.followsNewest, !window.hasLater,
           let newest = window.messages.last {
            readsEdgeBeforeRefill = true
            return [.readLiveEdge(above: newest, request: request.id)]
        }
        return reload(around: place)
    }

    private mutating func readEdge(_ entries: [EngineRawMessageHistoryEntry], _ place: Place) -> [Effect] {
        guard readsEdgeBeforeRefill else {
            hold(entries)
            return []
        }
        if !entries.isEmpty { hold(entries) }
        return reload(around: place)
    }

    private mutating func scrolled(_ place: Place, toward edge: Edge?) -> [Effect] {
        if rules.isCustom { return edge == .older ? [.loadMoreContents] : [] }
        guard let request, isAnswered, applied == request.id, landing == nil, !readsEdgeBeforeRefill, let window = answer?.window else { return [] }
        let anchor: EngineMessageHistoryAnchorIndex, side: TableSavingSide
        if window.hasEarlier, !rules.hidesHistory, edge == .older || place.showsOldestRow, let oldest = place.visible.first {
            (anchor, side) = (.message(oldest), .upper)
        } else if window.hasLater, edge == .newer || place.showsNewestRow, let newest = place.visible.last {
            (anchor, side) = (.message(newest), .lower)
        } else if edge == .newer, window.endsLater, !window.endsAtNewest, !request.content.isAtUpperBound {
            (anchor, side) = (.upperBound, .lower)
        } else {
            return []
        }
        let content = ChatHistoryLocation.Navigation(index: anchor, anchorIndex: anchor, count: rules.pageCount, side: side)
        return content == request.content ? [] : show(content, request.chatLocation, request.tag)
    }

    private mutating func start(_ jump: Jump) -> [Effect] {
        guard let request else { return [] }
        let cancelled = cancelJump()
        guard isAnswered, let (scroll, place) = loadedPlace(jump) else { return cancelled + startPreload(jump) }
        let next = ChatHistoryChange(type: .Generic(type: .UpdateVisible), scroll: scroll)
        change = (request.id, change?.value.followed(by: next) ?? next)
        landing = place
        isDirty = true
        return cancelled + [.finishJump(landed: true)]
    }

    private func loadedPlace(_ jump: Jump) -> (ChatHistoryViewScrollPosition, Place)? {
        guard let window = answer?.window, !window.isLoading else { return nil }
        let endsEarlier = !window.hasEarlier && !window.holeEarlier
        switch jump.target {
        case .newest:
            return window.endsLater ? (.scroll(jump.scroll), Place(visible: window.messages.suffix(1), followsNewest: true)) : nil
        case .oldest:
            return endsEarlier || rules.hidesHistory ? (.scroll(jump.scroll), Place(visible: Array(window.messages.prefix(1)))) : nil
        case let .message(id):
            guard !rules.hidesHistory, let position = window.messages.lastIndex(where: { $0.id == id }) else { return nil }
            let margin = rules.windowCount / 2
            guard rules.isCustom || (endsEarlier || position >= margin) && (window.endsLater || window.messages.count - position > margin) else { return nil }
            return (scroll(to: window.messages[position], jump), Place(visible: [window.messages[position]]))
        }
    }

    private func scroll(to index: EngineMessage.Index, _ jump: Jump) -> ChatHistoryViewScrollPosition {
        .index(index: .message(index), position: jump.scroll, directionHint: .Up, animated: jump.scroll.animated)
    }

    private mutating func startPreload(_ jump: Jump) -> [Effect] {
        guard let request else { return [] }
        let content: ChatHistoryLocation
        switch jump.target {
        case let .message(id):
            content = .InitialSearch(location: .id(id, nil, nil), count: rules.windowCount)
        case .newest, .oldest:
            let bound: EngineMessageHistoryAnchorIndex = jump.target == .newest ? .upperBound : .lowerBound
            content = .Scroll(index: bound, anchorIndex: bound, sourceIndex: bound, scrollPosition: jump.scroll, count: rules.windowCount, animated: true)
        }
        let input = ChatHistoryLocationInput(content: content, chatLocation: request.chatLocation, tag: request.tag, id: nextId())
        preload = (input, jump)
        return [.preload(input)]
    }

    private mutating func cancelJump() -> [Effect] {
        guard preload != nil else { return [] }
        preload = nil
        return [.cancelPreload]
    }

    private mutating func preloaded(_ next: ChatHistoryAnswer) -> [Effect] {
        guard let jump = preload?.jump, var input = preload?.input else { return [] }
        if next.fillsHole { return startPreload(jump) }
        guard let window = next.window, !window.isLoading else { return [] }
        if jump.target == .newest, !window.endsLater { return [] }
        var next = next
        if case .message = jump.target {
            guard let target = next.target else { return cancelJump() + [.finishJump(landed: false)] }
            next.change = ChatHistoryChange(type: .Generic(type: .UpdateVisible), scroll: scroll(to: target, jump))
            input.content = .Scroll(index: .message(target), anchorIndex: .message(target), sourceIndex: .message(target), scrollPosition: jump.scroll,
                                    count: rules.windowCount, animated: jump.scroll.animated)
        }
        (preload, landing) = (nil, nil)
        return load(input, promotingPreload: true) + answered(next, Place()) + [.finishJump(landed: true)]
    }
}
