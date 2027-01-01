import PlatformServices
import InputDataUI
import LoomApp
import LoomUI
import Foundation; import FoundationUtils
import TelegramCore
import SwiftSignalKit
import ChatHeaderPanels
import InputTextView
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatControllerView {
    func syncScreenChrome(_ motion: Value = .null) {
        _ = screenLayout?.request("chrome", screenFacts + [motion])
        screenHost.flush()
    }

    private func moveFloatingColumn(_ args: [Value]) {
        guard args.count == 3, let duration = args[1].asFiniteDouble, let curve = args[2].asString else { return }
        let anchor = args[0].asFiniteDouble.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }
        inputView.updateFloatingColumnAnchor(anchor, motion: duration > 0 ? ["duration": .double(duration), "curve": .string(curve)] : .null)
    }

    func show(unread: ChatUnreadCounts) { screenHost.update("unread", unread.loomValue) }

    func updateScroller(atEnd: Bool?) {
        let sent = atEnd != nil && atEnd != scrollerAtEnd ? atEnd : nil
        if let atEnd { scrollerAtEnd = atEnd }
        screenHost.update("scroll", .double(history.documentOffset.y), sent.map(Value.bool) ?? .null, .bool(history.isEmpty),
                          .bool(Platform.current.input.pressedMouseButtons & 1 != 0), .bool(history.list.first?.stableId == ChatHistoryPositionBridge.spacerId))
    }

    func movePanels(animated: Bool) { updateLayout(animated && window != nil ? "panels" : .null) }

    func moveComposer(height: CGFloat, animated: Bool) {
        guard !holdsLayout, var placed, case var .record(layout) = placed.facts[0] else { return movePanels(animated: animated) }
        layout["inputHeight"] = .double(height)
        placed.facts[0] = .record(layout)
        guard placed.facts == screenFacts else { return movePanels(animated: animated) }
        let field = inputView.textFieldContainer
        let remaining = field.layer?.presentation().map { field.frame.height - $0.bounds.height } ?? 0
        let motion = animated && window != nil ? loomHistoryList.motion.policy.resize(placed.screen["panelMotion"] ?? .null, by: height - inputView.frame.height, remaining: remaining) : .null
        if self.placed?.facts != placed.facts {
            guard let plan = screenLayout?.request("chrome", placed.facts + [motion]) else { return movePanels(animated: animated) }
            placed.screen = placed.screen.merging(plan)
            self.placed = placed
        }
        holdsLayout = true
        mountComposer(placed.screen.merging(["motion": motion]))
        holdsLayout = false
        guard placed.facts == screenFacts else { return movePanels(animated: animated) }
        textInputSuggestionsView?.updateRect(animated: animated)
    }

    func screenPlan() -> LoomRecord? { screenLayout?.request("resolve", screenFacts) }

    private var screenFacts: [Value] {
        let width = frame.width, presentation = chatInteraction.presentation
        let facts = ChatScreenFacts(
            w: width, h: frame.height, windowHeight: (window?.frame.size ?? frame.size).height,
            shadowX: -frame.minX, shadowWidth: view.superview?.frame.width ?? width,
            overflow: navigationOverflow, barHeight: ChatHeaderBubblesView.totalHeight,
            inset: currentHeaderInset, border: .borderSize, panels: header.facts.panels, animated: header.facts.animated,
            inputHeight: inputView.height(for: width),
            selecting: presentation.state == .selecting,
            assistant: chatInteraction.assistantLayout && presentation.selectionState != nil, recording: presentation.recordingState != nil,
            blur: System.blurEnabled, serviceBlur: (chatTheme ?? theme).shouldBlurService && !isLite(.blur)
        )
        return [facts.loomValue, .record(bubblesView.barFacts(for: width))]
    }
}

public final class ChatControllerView: ChatInputDelegate {

    public let view: any LoomPageView
    public var frame: NSRect { view.frame }
    var window: HandlerWindow? { view.handlerWindow }

    let history: ChatHistoryViewport
    let loomHistoryList: ChatLoomHistoryListHost
    let screenHost: ChatScreenLoomHost
    let screenLayout: ChatScreenLoomLayout?
    var noticeActions: [String: () -> Void] = [:]

    var textInputSuggestionsView: InputSwapSuggestionsPanel?

    private let inputFrame: NSRect
    public private(set) lazy var inputView = ChatInputView(frame: inputFrame, chatInteraction: chatInteraction, scene: screenHost.composer)

    var actionChipsLoom: ChatActionChipsLoom?
    var launchChipFlight: ((ChatTextSendFlightSource) -> Void)?

    let inputContextHelper:InputContextHelper
    private let barFrame: NSRect
    public private(set) lazy var bubblesView = ChatHeaderBubblesView(frame: barFrame, chatInteraction: chatInteraction, scene: screenHost.header)
    var historyLoading: Bool { view.value(of: "historyLoading")?.isTruthy == true }
    var searchInteractions:ChatSearchInteractions!
    let header:ChatHeaderController
    let chatInteraction: ChatInteraction

    var topicTabs: ChatHeaderState.MonoforumData?
    var monoforumHorizontalData: ChatHeaderState.MonoforumData?
    var forumSidebarOpen: Bool { view.value(of: "sidebarOpen")?.isTruthy == true }
    var onForumSidebarToggle: ((Bool) -> Void)?

    var transcriptionLoom: ChatVoiceTranscriptionLoom?
    var dictationEnhanceLoom: ChatDictationEnhanceLoom?
    var chatTheme: TelegramPresentationTheme? {
        didSet {
            guard chatTheme != oldValue else { return }
            if appliedChatTheme != chatTheme ?? theme { applyChatTheme() }
            else if !chatInteraction.isProfileTab { bubblesView.updatePresentation(chatInteraction.presentation) }
        }
    }
    private var appliedChatTheme = theme

    var isCopyProtectionEnabled = false

    var backgroundMode: TableBackgroundMode?

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, page: LoomScreenController? = nil) {
        self.chatInteraction = chatInteraction
        header = ChatHeaderController(chatInteraction)
        inputContextHelper = InputContextHelper(chatInteraction: chatInteraction)
        inputContextHelper.launchSendFlight = { [weak chatInteraction] in chatInteraction?.launchMediaSendFlight($0, $1, $2, $3) }

        guard let host = ChatScreenLoomHost(context: chatInteraction.interactionContext, frame: frameRect, chatTheme: theme, page: page, profile: chatInteraction.isProfileTab) else {
            fatalError("chat screen did not open")
        }
        let layout = host.layout
        let initial = layout?.request("initialScreen", [
            .double(Double(frameRect.width)), .double(Double(frameRect.height)), .double(Double(ChatHeaderBubblesView.totalHeight)),
            .bool(chatInteraction.mode == .preview), LoomSkinHost.chatMetrics(for: "chat.screen")
        ])
        screenLayout = layout
        screenHost = host
        view = host.view
        if let bottom = initial?["bottom"]?.asFiniteDouble { _ = chatInteraction.bottomInset.swap(CGFloat(bottom)) }
        let historyFrame = initial?.rect("history") ?? frameRect.size.bounds
        _ = ChatLoomHistoryModel.installTwidgetResolver
        let model = ChatLoomHistoryModel(frame: historyFrame)
        model.positionBridge.composerInset = chatInteraction.bottomInset
        guard let loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                                     bubbleShape: .direct, drawnOptions: .init(showsHostedBackdrops: true)) else { fatalError("chat history host did not open") }
        history = loomHost.model
        loomHistoryList = loomHost

        barFrame = initial?.rect("bar") ?? .zero
        inputFrame = initial?.rect("input") ?? .zero
        if chatInteraction.isProfileTab {
            let gap = CGFloat(initial?["sectionGap"]?.asFiniteDouble ?? 0)
            model.positionBridge.sectionGap = gap
            loomHost.list.insets = (gap, gap)
            loomHost.surfaceView.set("profileTab", .bool(true))
            screenHost.slots.mount(LoomViewSlot(history.view), slot: .history, placement: .fill)
            return
        }

        _ = bubblesView
        _ = inputView
        let sharedContext = chatInteraction.interactionContext.sharedContext
        host.watchSecurity(serviceChat: chatInteraction.peerId == EnginePeer.Id(namespace: Namespaces.Peer.CloudUser, id: EnginePeer.Id.Id._internalFromInt64Value(777000)), activeCall: { sharedContext.hasActiveCall }, back: { [weak self] in
            self?.bubblesView.backHandler?()
        }, confirm: { [weak self] title, text, button, confirmed in
            guard let window = self?.window else { return }
            LoomAppUI.ask(text, title: title, ok: button, destructive: true, for: window) { answer in if answer.ok { confirmed() } }
        })
        screenHost.slots.mount(LoomViewSlot(history.view), slot: .history, placement: .fill)
        if let pins = host.pins { loomHistoryList.pins.attach(to: view, sources: pins) }
        history.onEmpty = { [pins = loomHistoryList.pins] in pins.empty.show($0, animated: $1) }

        screenHost.partClaims = { [weak bubblesView, weak composer = inputView.document] in bubblesView?.claims($0) == true || composer?.claims($0) == true }
        header.glassStack = bubblesView
        bubblesView.updateHeaderLayout = { [weak self] in self?.updateLayout($0 ? "header" : .null) }
        inputView.delegate = self
        screenHost.onEvent = { [weak self, weak chatInteraction] name, args in
            guard name == "tap" else {
                switch name {
                case "anchor": self?.moveFloatingColumn(args)
                case "sidebarToggled": self?.onForumSidebarToggle?(args.first?.isTruthy == true)
                default: self?.performTopics(name, args)
                }
                return
            }
            let action = args.first?.text ?? ""
            switch action {
            case "scroller": chatInteraction?.scrollToLatest(false)
            case "mentions": chatInteraction?.mentionPressed()
            case "reactions": chatInteraction?.reactionPressed()
            case "pollVotes": chatInteraction?.pollVotePressed()
            case "clearMentions": chatInteraction?.clearMentions()
            case "clearReactions": chatInteraction?.clearReactions()
            default: self?.noticeActions[action]?()
            }
        }

        searchInteractions = ChatScreenHeaderLibrary.search(chatInteraction)

        var laidWidth: CGFloat = 0
        view.onHostLayout = { [weak self] in
            guard let self, placed != nil || view.window != nil else { return }
            if !refreshHeaderIfPlaced() { updateLayout() }
            else {
                if isCopyProtectionEnabled { protectHistory() }
                textInputSuggestionsView?.updateRect(animated: false)
            }
            guard laidWidth != frame.width else { return }
            laidWidth = frame.width
            syncHistoryInset(inputView.height(for: laidWidth))
        }

        history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in self?.updateScroller(atEnd: nil) }))
    }

    var currentHeaderInset: CGFloat = 0, navigationOverflow: CGFloat = 0
    private var holdsLayout = false, placed: (facts: [Value], screen: LoomRecord)?, scrollerAtEnd: Bool?

    func updateNavigationOverflow(_ overflow: CGFloat, _ motion: Value) {
        guard navigationOverflow != overflow else { return }
        navigationOverflow = overflow
        updateLayout(motion)
    }

    func layoutOnce(_ changes: () -> Void) {
        holdsLayout = true
        changes()
        holdsLayout = false
        updateLayout()
    }

    var isPlaced: Bool { !bubblesView.awaitsLayout && refreshHeaderIfPlaced() }

    func refreshHeaderIfPlaced() -> Bool {
        guard !holdsLayout, let previous = placed?.facts else { return false }
        let facts = screenFacts, bar = facts[1] != previous[1]
        guard facts[0] == previous[0], let plan = screenLayout?.request("resolve", bar ? [facts[0], facts[1], .bool(true)] : facts),
              !bar || plan["head"] != nil, plan.keys.allSatisfy({ $0 == "chrome" || $0 == "anchor" || $0 == "head" || plan[$0] == placed?.screen[$0] }) else { return false }
        if bar {
            placed?.facts = facts
            placed?.screen["head"] = plan["head"]
        }
        if bar || bubblesView.awaitsLayout, let placed { mountHeader(placed.screen, animated: false) }
        return true
    }

    func updateLayout(_ motion: Value = .null) {
        guard !holdsLayout else { return }
        bubblesView.batchHeaderDocument { applyLayout(placed == nil ? .null : motion) }
    }

    private func applyLayout(_ motion: Value) {
        var facts = screenFacts
        guard var screen = screenLayout?.request("place", facts + [motion]) else { return }
        if screen["again"]?.isTruthy == true {
            screenHost.flush()
            facts = screenFacts
            screen = screenLayout?.request("place", facts + [motion]) ?? screen
        }
        placed = (facts, screen)
        updateHeaderInsets(screen)
        mountHeader(screen, animated: motion != .null)
        loomHistoryList.holdContent(screen["slide"]) {
            mountComposer(screen)
            screenHost.slots.ensure(in: view)
        }
        if isCopyProtectionEnabled { protectHistory() }
        self.textInputSuggestionsView?.updateRect(animated: motion != .null)
    }

    public var responder: LoomFocusTarget? {
        (screenHost.view.value(of: "barSearch")?.isTruthy == true ? header.searchResponder : nil) ?? inputView.responder
    }

    func applyChatTheme() {
        let chatTheme = self.chatTheme ?? theme
        appliedChatTheme = chatTheme
        if chatInteraction.isProfileTab {
            loomHistoryList.list.updateTheme(chatTheme)
            return
        }
        inputView.applyAppearance(chatTheme)
        header.applyAppearance(chatTheme)
        if let topicTabs { showTopics(topicTabs, animated: false) }
        loomHistoryList.list.updateTheme(chatTheme)
        loomHistoryList.pins.headers.update()

        bubblesView.applyAppearance(chatTheme)
        bubblesView.updatePresentation(chatInteraction.presentation)
        screenHost.updateTheme(chatTheme)
        syncScreenChrome()
    }

}
