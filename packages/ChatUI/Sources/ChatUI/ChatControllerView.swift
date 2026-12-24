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
        _ = planScreen("chrome", transition)
        screenHost.flush()
    }

    private func planScreen(_ name: String, _ transition: ContainedViewLayoutTransition) -> LoomRecord? {
        screenLayout?.request(name, screenFacts + [.double(transition.duration), .string(transition.timingFunction.loomMotionCurve)])
    }

    private func moveFloatingColumn(_ args: [Value]) {
        guard args.count == 3, let duration = args[1].asFiniteDouble, let curve = args[2].asString else { return }
        let anchor = args[0].asFiniteDouble.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }
        inputView.updateFloatingColumnAnchor(anchor, transition: duration > 0 ? .named(curve, duration: duration) : .immediate)
    }

    func show(unread: ChatUnreadCounts) {
        screenHost.update("unread", unread.loomValue)
    }

    func updateScroller(atEnd: Bool?) {
        screenHost.update("scroll", .double(history.documentOffset.y), atEnd.map(Value.bool) ?? .null, .bool(history.isEmpty),
                          .bool(Platform.current.input.pressedMouseButtons & 1 != 0))
    }

    func panelTransition(animated: Bool) -> ContainedViewLayoutTransition {
        animated && window != nil ? .animated(duration: panelDuration, curve: .easeOut) : .immediate
    }

    func screenPlan() -> LoomRecord? {
        screenLayout?.request("resolve", screenFacts)
    }

    private var screenFacts: [Value] {
        let width = frame.width, presentation = chatInteraction.presentation
        let facts = ChatScreenFacts(
            w: width, h: frame.height, windowHeight: (window?.frame.size ?? frame.size).height,
            shadowX: -frame.minX, shadowWidth: view.superview?.frame.width ?? width,
            overflow: navigationOverflow, barHeight: ChatHeaderBubblesView.totalHeight,
            inset: currentHeaderInset, border: .borderSize, panels: header.facts.panels, animated: header.facts.animated,
            inputHeight: inputView.height(for: width), chipsHeight: actionChipsHeight,
            hasHistory: (presentation.historyCount ?? 0) > 0,
            selecting: presentation.state == .selecting,
            assistant: chatInteraction.assistantLayout && presentation.selectionState != nil, recording: presentation.recordingState != nil,
            blur: System.blurEnabled, serviceBlur: (chatTheme ?? theme).shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur)
        )
        return [facts.loomValue, .record(bubblesView.barFacts(for: width))]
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
    var noticeActions: [String: () -> Void] = [:]

    var textInputSuggestionsView: InputSwapSuggestionsPanel?

    public let inputView:ChatInputView
    let panelDuration: Double

    var actionChipsLoom: ChatActionChipsLoom?
    var launchChipFlight: ((ChatTextSendFlightSource) -> Void)?

    let inputContextHelper:InputContextHelper
    public let bubblesView: ChatHeaderBubblesView
    var historyLoading: Bool { view.runtime.value(of: "historyLoading")?.isTruthy == true }
    var searchInteractions:ChatSearchInteractions!
    let header:ChatHeaderController
    let chatInteraction: ChatInteraction

    var topicTabs: ChatHeaderState.MonoforumData?
    var monoforumHorizontalData: ChatHeaderState.MonoforumData?
    var forumSidebarOpen: Bool { view.runtime.value(of: "sidebarOpen")?.isTruthy == true }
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
            .bool(chatInteraction.mode == .preview), LoomSkinHost.chatMetrics(for: "chat.screen")
        ])
        screenLayout = layout
        screenHost = host
        view = host.view
        panelDuration = initial?["duration"]?.asFiniteDouble ?? 0
        if let bottom = initial?["bottom"]?.asFiniteDouble {
            _ = chatInteraction.bottomInset.swap(CGFloat(bottom))
        }
        let historyFrame = initial?.rect("history") ?? frameRect.size.bounds
        _ = ChatLoomHistoryModel.installTwidgetResolver
        let model = ChatLoomHistoryModel(frame: historyFrame)
        guard let loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                                     bubbleShape: .direct, drawnOptions: .init(showsHostedBackdrops: true)) else { fatalError("chat history host did not open") }
        history = loomHost.model
        loomHistoryList = loomHost

        bubblesView = ChatHeaderBubblesView(frame: initial?.rect("bar") ?? .zero, chatInteraction: chatInteraction, scene: host.header)
        inputView = ChatInputView(frame: initial?.rect("input") ?? .zero, chatInteraction: chatInteraction, scene: host.composer)
        view.backgroundToken = "clear"
        view.acceptsFocus = false
        view.acceptsTouchEvents = true
        view.autoresizesSubviews = false
        if #available(macOS 14.0, *) { view.clipsToBounds = false }
        view.layer?.masksToBounds = false
        view.hostAccessibilityParent = { Platform.accessibilityTreeEnabled ? $0() : nil }

        let sharedContext = chatInteraction.interactionContext.sharedContext
        host.watchSecurity(serviceChat: chatInteraction.peerId == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)), activeCall: { sharedContext.hasActiveCall }, back: { [weak self] in
            self?.bubblesView.backHandler?()
        }, confirm: { [weak self] title, text, button, confirmed in
            guard let window = self?.window else { return }
            LoomAppUI.ask(text, title: title, ok: button, destructive: true, for: window) { answer in if answer.ok { confirmed() } }
        })
        screenHost.slots.mount(LoomViewSlot(history.view), slot: .history, placement: .fill)
        history.mountViewportAccessory = { [weak self] control, anchor in
            guard let self else { return }
            self.screenHost.slots.mountHistoryAccessory(control, above: anchor)
            control.view.protectFromCapture(self.isCopyProtectionEnabled)
        }

        screenHost.partClaims = { [weak bubblesView, weak composer = inputView.document] in bubblesView?.claims($0) == true || composer?.claims($0) == true }
        header.glassStack = bubblesView
        bubblesView.updateHeaderLayout = { [weak self] transition in
            self?.updateLayout(transition: transition)
        }
        inputView.delegate = self
        history.view.autoresizingMask = []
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

        view.onHostLayout = { [weak self] in
            self?.updateLayout(transition: .immediate)
        }

        history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            self?.updateScroller(atEnd: nil)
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
        guard var screen = planScreen("place", transition) else { return }
        if screen["again"]?.isTruthy == true {
            screenHost.flush()
            screen = planScreen("place", transition) ?? screen
        }
        updateHeaderInsets(screen, animated: transition.isAnimated)
        mountHeader(screen, transition: transition)
        loomHistoryList.holdContent(transition) { screenHost.flush() }
        mountComposer(screen, transition: transition)
        if isCopyProtectionEnabled { protectHistory() }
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
