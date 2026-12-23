import PlatformServices
import InputDataUI
import LoomCore
import LoomUI
import Foundation; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHeaderPanels
import InputTextView
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatControllerView {
    func syncScreenChrome(transition: ContainedViewLayoutTransition) {
        guard let plan = planScreen("chrome", transition) else { return }
        moveFloatingColumn(plan, transition: transition)
    }

    private func planScreen(_ name: String, _ transition: ContainedViewLayoutTransition) -> LoomRecord? {
        let motion: [Value] = [.double(transition.duration), .string(transition.timingFunction.loomMotionCurve)]
        guard let plan = screenLayout?.request(name, screenFacts + motion) else { return nil }
        screenHost.flush()
        return plan
    }

    private func moveFloatingColumn(_ plan: LoomRecord, transition: ContainedViewLayoutTransition) {
        inputView.updateFloatingColumnAnchor(plan["anchor"]?.asFiniteDouble.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }, transition: transition)
    }

    func show(unread: ChatUnreadCounts) {
        guard self.unread != unread else { return }
        self.unread = unread
        syncScreenChrome(transition: .animated(duration: panelDuration, curve: .easeOut))
        view.needsLayout = true
    }

    func updateScroller(_ state: ChatHistoryState, onlyIfVisibilityChanged: Bool = false) {
        historyState = state
        guard let plan = screenLayout?.request("scroll", [
            .double(history.documentOffset.y), .bool(state.isDownOfHistory), .bool(history.isEmpty),
            .bool(Platform.current.input.pressedMouseButtons & 1 != 0), .bool(onlyIfVisibilityChanged)
        ]), plan.flag("apply") else { return }
        let duration = Double(plan.number("duration"))
        syncScreenChrome(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    func panelTransition(animated: Bool) -> ContainedViewLayoutTransition {
        animated && window != nil ? .animated(duration: panelDuration, curve: .easeOut) : .immediate
    }

    func screenPlan() -> LoomRecord? {
        screenLayout?.request("resolve", screenFacts)
    }

    private var screenFacts: [Value] {
        let width = frame.width, state = header.state, presentation = chatInteraction.presentation
        var search = false
        if case .search = state.main { search = true }
        func fields(_ rect: NSRect?) -> [CGFloat]? { rect.map { [$0.minX, $0.minY, $0.width, $0.height] } }
        let facts = ChatScreenFacts(
            w: width, h: frame.height, windowHeight: (window?.frame.size ?? frame.size).height,
            shadowX: -frame.minX, shadowWidth: view.superview?.frame.width ?? width,
            overflow: navigationOverflow, barHeight: ChatHeaderBubblesView.totalHeight,
            headerHeight: state.height, inset: currentHeaderInset, pinHeight: state.inlinePinnedHeight,
            minimumSearch: ChatHeaderInlineLayout.minimumSearchAccessoryWidth,
            inputHeight: inputView.height(for: width), chipsHeight: actionChipsHeight,
            inline: state.canDisplayInline ? fields(bubblesView.inlineHeaderFrame(for: width)) : nil,
            pinned: fields(bubblesView.inlinePinnedMessageFrame(for: width)),
            themeSelector: themeSelectorSlot != nil, hasHistory: (presentation.historyCount ?? 0) > 0,
            pinInline: state.canDisplayPinnedInline, search: search,
            composer: showsInput, selecting: presentation.state == .selecting,
            assistant: chatInteraction.assistantLayout && presentation.selectionState != nil, recording: presentation.recordingState != nil,
            blur: System.blurEnabled, serviceBlur: (chatTheme ?? theme).shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur),
            scrollerBadge: unread.messages, mentions: unread.mentions, reactions: unread.reactions, pollVotes: unread.pollVotes
        )
        return [facts.loomValue, LoomSkinHost.chatMetrics(for: "chat.screen")]
    }
}

public final class ChatControllerView: ChatInputDelegate {

    public let view: LoomView
    public var frame: NSRect { view.frame }
    var window: HandlerWindow? { view.handlerWindow }
    var backingScaleFactor: CGFloat { view.backingScaleFactor }

    let history: ChatHistoryViewport
    let loomHistoryList: ChatLoomHistoryListHost
    let screenHost: ChatScreenLoomHost
    let screenLayout: ChatScreenLoomLayout?
    private var unread = ChatUnreadCounts()
    var noticeActions: [String: () -> Void] = [:]

    private func accessibilityChildren(fallback: () -> [Any]?) -> [Any]? {
        let access = Platform.current.accessibility, header = bubblesView.view
        if let alert = screenHost.security?.view, !alert.isHidden { return access.exposed([alert]) }
        guard Platform.accessibilityTreeEnabled else { return fallback() }
        let loose = view.subviews.filter { $0 is LoomView && !screenHost.slots.contains(ObjectIdentifier($0)) }
        let shown = (fallback() ?? []) + loose
        let first = shown.firstIndex { ($0 as AnyObject) === header } ?? shown.count
        let elements = shown.enumerated().flatMap { index, item -> [(element: Any, above: Bool)] in
            guard let view = item as? PlatformHost else { return [(item, false)] }
            let above = index >= first && (view === header || view.frame.midY < frame.height / 2)
            return access.exposed([view]).map { ($0, above) }
        }
        let row = header.isHidden ? nil : header.window?.convertToScreen(header.convert(bubblesView.barBounds, to: nil))
        let order = screenLayout?.request("readingOrder", [.list(elements.map {
            let rect = access.screenFrame(of: $0.element)
            return .list([.bool($0.above)] + [rect.minX, rect.midY, rect.height].map { .double(Double($0)) })
        }), row.map { .list([.double(Double($0.minY)), .double(Double($0.maxY))]) } ?? .null])?["order"]?.asList
        return order?.compactMap { $0.asInt.map { elements[$0].element } } ?? elements.map(\.element)
    }

    var textInputSuggestionsView: InputSwapSuggestionsPanel?

    public let inputView:ChatInputView
    let panelDuration: Double
    let showsInput: Bool
    let chipsOverhang: CGFloat
    let dictationGap: CGFloat

    var actionChipsLoom: ChatActionChipsLoom?
    var launchChipFlight: ((ChatTextSendFlightSource) -> Void)?

    let inputContextHelper:InputContextHelper
    public let bubblesView: ChatHeaderBubblesView
    var historyLoading: Bool { view.runtime.value(of: "historyLoading")?.isTruthy == true }
    var searchInteractions:ChatSearchInteractions!
    let header:ChatHeaderController
    var historyState:ChatHistoryState?
    let chatInteraction: ChatInteraction

    var topicTabs: ChatHeaderState.MonoforumData?
    var monoforumHorizontalData: ChatHeaderState.MonoforumData?
    var forumSidebarOpen = false {
        didSet {
            bubblesView.isForumSidebarOpen = forumSidebarOpen
        }
    }
    var forumSidebarMode = false
    var onForumSidebarToggle: ((Bool) -> Void)?

    var transcriptionLoom: ChatVoiceTranscriptionLoom?
    var dictationEnhanceLoom: ChatDictationEnhanceLoom?
    var chatTheme: TelegramPresentationTheme? {
        didSet {
            guard chatTheme != oldValue else { return }
            if appliedChatTheme != chatTheme ?? theme {
                updateLocalizationAndTheme(theme: chatTheme ?? theme)
            } else {
                bubblesView.updatePresentation(chatInteraction.presentation, force: true)
            }
        }
    }
    private var appliedChatTheme = theme

    var themeSelectorSlot: LoomViewSlot?

    var isCopyProtectionEnabled = false

    var backgroundMode: TableBackgroundMode?

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, page: LoomScreenController? = nil) {
        self.chatInteraction = chatInteraction
        header = ChatHeaderController(chatInteraction)
        inputContextHelper = InputContextHelper(chatInteraction: chatInteraction)

        guard let host = ChatScreenLoomHost(context: chatInteraction.interactionContext, frame: frameRect, chatTheme: theme, page: page) else {
            fatalError("chat screen did not open")
        }
        let layout = ChatScreenLoomLayout(view: host.view)
        let initial = layout?.request("initialScreen", [
            .double(Double(frameRect.width)), .double(Double(frameRect.height)), .double(Double(ChatHeaderBubblesView.totalHeight)),
            .bool(chatInteraction.mode == .preview), .double(Double(ChatActionChipsLoom.height)), LoomSkinHost.chatMetrics(for: "chat.screen")
        ])
        screenLayout = layout
        screenHost = host
        view = host.view
        panelDuration = initial?["duration"]?.asFiniteDouble ?? 0
        showsInput = initial?["composer"]?.isTruthy == true
        chipsOverhang = CGFloat(initial?["chips"]?.asFiniteDouble ?? 0)
        dictationGap = CGFloat(initial?["dictationGap"]?.asFiniteDouble ?? 0)
        if let bottom = initial?["bottom"]?.asFiniteDouble {
            _ = chatInteraction.bottomInset.swap(CGFloat(bottom))
        }
        let historyFrame = initial?.rect("history") ?? frameRect.size.bounds
        let model = ChatLoomHistoryModel(frame: historyFrame)
        guard let loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                                     bubbleShape: .direct, drawnOptions: .init(showsHostedBackdrops: true)) else { fatalError("chat history host did not open") }
        history = loomHost.model
        loomHistoryList = loomHost

        bubblesView = ChatHeaderBubblesView(frame: initial?.rect("bar") ?? .zero, chatInteraction: chatInteraction)
        inputView = ChatInputView(frame: initial?.rect("input") ?? .zero, chatInteraction: chatInteraction)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.acceptsTouchEvents = true
        view.autoresizesSubviews = false
        if #available(macOS 14.0, *) { view.clipsToBounds = false }
        view.layer?.masksToBounds = false
        view.hostAccessibilityChildren = { [weak self] fallback in
            guard let self else { return fallback() }
            return self.accessibilityChildren(fallback: fallback)
        }
        view.hostAccessibilityHitTest = { [weak self] point, fallback in
            guard let self, let window = view.window else { return fallback() }
            let local = view.convert(window.convertPoint(fromScreen: point), from: nil)
            guard !screenHost.claims(local), let native = view.subviews.reversed().lazy.compactMap({ $0.hitTest(local) }).first else { return fallback() }
            return native.accessibilityHitTest(point)
        }
        view.hostAccessibilityParent = { Platform.accessibilityTreeEnabled ? $0() : nil }

        let sharedContext = chatInteraction.interactionContext.sharedContext
        host.watchSecurity(serviceChat: chatInteraction.peerId == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)), activeCall: { sharedContext.hasActiveCall }, back: { [weak self] in
            self?.bubblesView.backHandler?()
        }, confirm: { [weak self] title, text, button, confirmed in
            guard let window = self?.window else { return }
            LoomAppUI.ask(text, title: title, ok: button, destructive: true, for: window) { answer in if answer.ok { confirmed() } }
        })
        screenHost.slots.mount(LoomSplitSlot(history.view), slot: .history)
        history.mountViewportAccessory = { [weak self] control, anchor in
            guard let self else { return }
            self.screenHost.slots.mountHistoryAccessory(control, above: anchor)
            control.view.protectFromCapture(self.isCopyProtectionEnabled)
        }

        inputView.hostHitViewport = { [weak slots = screenHost.slots] in slots?.viewportFrame }
        screenHost.slots.mount(LoomSplitSlot(inputView.view), slot: .input)
        bubblesView.popupPlacement = screenHost.headerPopupPlacement
        screenHost.slots.mount(LoomSplitSlot(bubblesView.view), slot: .header)
        inputView.isHidden = !showsInput
        header.glassStack = bubblesView.hasGlassStack ? bubblesView : nil
        bubblesView.updateHeaderLayout = { [weak self] transition in
            self?.updateLayout(transition: transition)
        }
        inputView.delegate = self
        history.view.autoresizingMask = []
        screenHost.onEvent = { [weak self, weak chatInteraction] name, args in
            guard name == "tap" else {
                self?.performTopics(name, args)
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

        view.onHostLayout = { [weak self] in
            self?.updateLayout(transition: .immediate)
        }

        history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            guard let self = self else { return }
            if let state = self.historyState {
                self.updateScroller(state, onlyIfVisibilityChanged: true)
            }
        }))

    }

    var currentHeaderInset: CGFloat = 0

    var navigationOverflow: CGFloat = 0
    private var hasLayout = false, holdsLayout = false

    func updateNavigationOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        guard navigationOverflow != overflow else {
            return
        }
        navigationOverflow = overflow
        updateLayout(transition: transition)
    }

    func layoutOnce(_ changes: () -> Void) {
        holdsLayout = true
        changes()
        holdsLayout = false
        updateLayout(transition: .immediate)
    }

    func updateLayout(transition: ContainedViewLayoutTransition) {
        guard !holdsLayout else { return }
        bubblesView.batchHeaderDocument {
            applyLayout(hasLayout ? transition : .immediate)
        }
    }

    private func applyLayout(_ transition: ContainedViewLayoutTransition) {
        hasLayout = true
        bubblesView.hasInlinePinnedMessage = header.state.canDisplayPinnedInline
        guard let screen = planScreen("place", transition) else { return }
        let headerHeight = screen.number("panelsH")
        bubblesView.displaysInlineHeader = screen.flag("inline")
        bubblesView.extendedContentHeight = headerHeight
        bubblesView.compactTitle = headerHeight == 0
        mountHeader(screen, transition: transition)
        mountHistory(screen, transition: transition)
        mountComposer(screen, transition: transition)
        if isCopyProtectionEnabled { protectHistory() }
        moveFloatingColumn(screen, transition: transition)
        self.textInputSuggestionsView?.updateRect(transition: transition)
    }

    public var responder: LoomFocusTarget? {
        return inputView.responder
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        for child in view.subviews where !screenHost.slots.contains(ObjectIdentifier(child)) {
            (child as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
        }
        inputView.updateLocalizationAndTheme(theme: theme)

        let chatTheme = self.chatTheme ?? theme as! TelegramPresentationTheme
        appliedChatTheme = chatTheme

        header.updateLocalizationAndTheme(theme: chatTheme)
        if let topicTabs { showTopics(topicTabs, animated: false) }
        loomHistoryList.list.updateTheme(chatTheme)
        loomHistoryList.headers.update()

        bubblesView.updateLocalizationAndTheme(theme: chatTheme)
        bubblesView.updatePresentation(chatInteraction.presentation, force: true)
        screenHost.updateTheme(chatTheme)
        syncScreenChrome(transition: .immediate)
    }

}
