import LoomAppKit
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
    func syncScreenChrome(_ plan: LoomRecord? = nil, transition: ContainedViewLayoutTransition) {
        guard let chrome = (plan ?? screenPlan())?["chrome"] else { return }
        screenNavigationChrome?.send("screen", [chrome], motion: .init(transition))
    }

    func updateFloatingColumn(_ plan: LoomRecord? = nil, transition: ContainedViewLayoutTransition) {
        guard let plan = plan ?? screenPlan() else { return }
        inputView.updateFloatingColumnAnchor(plan["anchor"]?.asFiniteDouble.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }, transition: transition)
        syncScreenChrome(plan, transition: transition)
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
        updateFloatingColumn(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    func screenPlan(vertical: Bool? = nil) -> LoomRecord? {
        let width = frame.width, state = header.state, presentation = chatInteraction.presentation
        var search = false
        if case .search = state.main { search = true }
        func fields(_ rect: NSRect?) -> [CGFloat]? { rect.map { [$0.minX, $0.minY, $0.width, $0.height] } }
        let facts = ChatScreenFacts(
            w: width, h: frame.height, windowHeight: (window?.frame.size ?? frame.size).height,
            shadowX: -frame.minX, shadowWidth: view.superview?.frame.width ?? width,
            tolerance: state.toleranceHeight, overflow: navigationOverflow, barHeight: ChatHeaderBubblesView.totalHeight,
            headerHeight: state.height, inset: currentHeaderInset, pinHeight: state.inlinePinnedHeight,
            minimumSearch: ChatHeaderInlineLayout.minimumSearchAccessoryWidth,
            inputHeight: inputView.height(for: width), chipsHeight: actionChipsHeight, selectorHeight: themeSelectorSlot?.view.frame.height ?? 0,
            inline: state.canDisplayInline ? fields(bubblesView.inlineHeaderFrame(for: width)) : nil,
            pinned: fields(bubblesView.inlinePinnedMessageFrame(for: width)),
            themeSelector: themeSelectorSlot != nil, hasHistory: (presentation.historyCount ?? 0) > 0,
            vertical: vertical ?? (monoforumColumn != nil), pinInline: state.canDisplayPinnedInline, search: search,
            composer: showsInput, selecting: presentation.state == .selecting,
            assistant: chatInteraction.assistantLayout && presentation.selectionState != nil, recording: presentation.recordingState != nil,
            blur: System.blurEnabled, serviceBlur: (chatTheme ?? theme).shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur),
            scrollerBadge: unread.messages, mentions: unread.mentions, reactions: unread.reactions, pollVotes: unread.pollVotes
        )
        return screenLayout?.request("resolve", [facts.loomValue, LoomSkinHost.chatMetrics(for: "chat.screen")])
    }
}

public final class ChatControllerView: ChatInputDelegate {

    public let view: LoomView
    public var frame: NSRect { view.frame }
    var window: Window? { view.window as? Window }
    var backingScaleFactor: CGFloat { view.backingScaleFactor }

    let history: ChatHistoryViewport
    let loomHistoryList: ChatLoomHistoryListHost
    let screenHost: ChatScreenLoomHost
    var screenNavigationChrome: ChatScreenChromeHost? { screenHost.chrome }
    let screenLayout: ChatScreenLoomLayout?
    private var unread = ChatUnreadCounts()
    var noticeActions: [String: () -> Void] = [:]

    private var accessibleSubviews: [PlatformHost] {
        screenHost.slots.accessibleControls.map(\.view) + view.subviews.filter { !screenHost.slots.contains(ObjectIdentifier($0)) }
    }

    private func accessibilityChildren(fallback: () -> [Any]?) -> [Any]? {
        if let alert = screenHost.security?.view, !alert.isHidden { return Platform.current.accessibility.exposed([alert]) }
        let subviews = self.accessibleSubviews
        let headerView = bubblesView.view
        guard Platform.accessibilityTreeEnabled, let index = subviews.firstIndex(where: { $0 === headerView }) else {
            if Platform.accessibilityTreeEnabled {
                return Platform.current.accessibility.exposed(subviews)
            }
            return fallback()
        }
        let header = subviews[index...].filter { view in
            let midY = screenHost.slots.headerContentFrame(of: ObjectIdentifier(view))?.midY ?? view.frame.midY
            return view === headerView || midY < frame.height / 2
        }
        let rest = subviews.filter { view in !header.contains { $0 === view } }
        let headerElements = Platform.current.accessibility.exposed(Array(header))
        guard let window = headerView.window, !headerView.isHidden else {
            return headerElements + Platform.current.accessibility.exposed(rest)
        }
        let row = window.convertToScreen(headerView.convert(bubblesView.barBounds, to: nil))
        let frameOf = Platform.current.accessibility.screenFrame
        let inRow = headerElements.filter { element in
            let frame = frameOf(element)
            return frame.height > 0 && frame.midY >= row.minY && frame.midY <= row.maxY
        }
        let sortedRow = inRow.enumerated().sorted { lhs, rhs in
            let left = frameOf(lhs.element).minX
            let right = frameOf(rhs.element).minX
            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
        let below = headerElements.filter { element in !inRow.contains { $0 as AnyObject === element as AnyObject } }
        return sortedRow + below + Platform.current.accessibility.exposed(rest)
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

    var monoforumColumn: ChatScreenMonoforumHost?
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

    var themeSelectorSlot: LoomSplitSlot?

    let floatingPhotosView: FlippableView = FlippableView()
    var isCopyProtectionEnabled = false

    var backgroundMode: TableBackgroundMode?

    public init(frame frameRect: NSRect, chatInteraction: ChatInteraction, page: LoomScreenController? = nil) {
        self.chatInteraction = chatInteraction
        header = ChatHeaderController(chatInteraction)
        inputContextHelper = InputContextHelper(chatInteraction: chatInteraction)

        guard let host = ChatScreenLoomHost(context: chatInteraction.interactionContext, frame: frameRect, chatTheme: theme, page: page), host.chrome != nil else {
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
        view.usesAppKitAccessibility = true
        view.hostAccessibilityChildren = { [weak self] fallback in
            guard let self else { return fallback() }
            return self.accessibilityChildren(fallback: fallback)
        }
        view.hostAccessibilityParent = { Platform.accessibilityTreeEnabled ? $0() : nil }

        let sharedContext = chatInteraction.interactionContext.sharedContext
        host.watchSecurity(serviceChat: chatInteraction.peerId == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)), activeCall: { sharedContext.hasActiveCall }, back: { [weak self] in
            self?.bubblesView.backHandler?()
        }, confirm: { [weak self] title, text, button, confirmed in
            guard let window = self?.window else { return }
            LoomAppUI.ask(text, title: title, ok: button, destructive: true, for: window) { answer in if answer.ok { confirmed() } }
        })
        screenHost.slots.mount(.init(history.view), slot: .history)
        screenHost.slots.mount(.init(floatingPhotosView), slot: .history)
        history.mountViewportAccessory = { [weak self] control, anchor in
            guard let self else { return }
            self.screenHost.slots.mountHistoryAccessory(control, above: anchor)
            CaptureProtectedMask.update(on: control.view, enabled: self.isCopyProtectionEnabled)
        }

        floatingPhotosView.flip = true
        floatingPhotosView.isEventLess = true
        loomHistoryList.floatingAvatars.pinnedContainer = floatingPhotosView

        inputView.hostHitViewport = { [weak slots = screenHost.slots] in slots?.viewportFrame }
        screenHost.slots.mount(.init(inputView.view), slot: .input)
        bubblesView.popupPlacement = screenHost.headerPopupPlacement
        screenHost.slots.mount(.init(bubblesView.view), slot: .header)
        inputView.isHidden = !showsInput
        header.glassStack = bubblesView.hasGlassStack ? bubblesView : nil
        bubblesView.updateHeaderLayout = { [weak self] transition in
            guard let self else { return }
            self.updateFrame(self.frame, inset: self.currentHeaderInset, transition: transition)
        }
        inputView.delegate = self
        history.view.autoresizingMask = []
        screenNavigationChrome?.onTap = { [weak self, weak chatInteraction] action in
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
            guard let self else { return }
            self.updateFrame(self.frame, inset: self.currentHeaderInset, transition: .immediate)
        }

        loomHistoryList.setStickClasses(primary: ChatLoomHistoryDateItem.self, secondary: ChatLoomHistoryTopicItem.self)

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
    private var appliedHeight: CGFloat?

    func updateNavigationOverflow(_ overflow: CGFloat, transition: ContainedViewLayoutTransition) {
        guard navigationOverflow != overflow else {
            return
        }
        navigationOverflow = overflow
        updateFrame(frame, inset: currentHeaderInset, transition: transition)
    }

    func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        updateFrame(frame, inset: currentHeaderInset, transition: transition)
    }

    func layoutOnce(_ changes: () -> Void) {
        holdsLayout = true
        changes()
        holdsLayout = false
        updateFrame(frame, transition: .immediate)
    }

    func updateFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        guard !holdsLayout else { return }
        bubblesView.batchHeaderDocument {
            applyFrame(frame, inset: inset, transition: transition)
        }
    }

    func applyFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        let transition: ContainedViewLayoutTransition = hasLayout ? transition : .immediate
        let previousHeight = appliedHeight
        appliedHeight = frame.height
        hasLayout = true
        currentHeaderInset = inset

        bubblesView.hasInlinePinnedMessage = header.state.canDisplayPinnedInline
        guard let screen = screenPlan() else { return }
        let headerHeight = screen.number("panelsH")
        bubblesView.displaysInlineHeader = screen.flag("inline")
        bubblesView.extendedContentHeight = headerHeight
        bubblesView.compactTitle = headerHeight == 0
        screenHost.update(screen: frame.size.bounds, wallpaper: screen.rect("wallpaper") ?? frame.size.bounds, transition: transition)
        mountHeader(screen, transition: transition)
        mountHistory(screen, previousHeight: previousHeight, height: frame.height, transition: transition)
        mountComposer(screen, transition: transition)
        mountHistoryAccessories(transition: transition)
        mountOverlays(screen, transition: transition)
        mountTopics(screen, transition: transition)
        updateFloatingColumn(screen, transition: transition)
        self.textInputSuggestionsView?.updateRect(transition: transition)
    }

    public var responder: PlatformResponder? {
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
        monoforumColumn?.refreshTheme()
        loomHistoryList.list.updateTheme(chatTheme)
        loomHistoryList.stickyHeaders.updateColors()

        bubblesView.updateLocalizationAndTheme(theme: chatTheme)
        bubblesView.updatePresentation(chatInteraction.presentation, force: true)
        screenHost.updateTheme(chatTheme)
        syncScreenChrome(transition: .immediate)
    }

}
