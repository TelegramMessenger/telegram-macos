import Cocoa
import InputDataUI
import LoomCore
import LoomUI
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import SwiftSignalKit
import ChatHeaderPanels
import InputTextView
import TelegramContext
import TelegramTheme
import TelegramUtils

extension ChatControllerView {
    func floatingFrames(inputHeight: CGFloat? = nil) -> ChatScreenLoomLayout.FloatingFrames? {
        screenLayout?.floating(.init(width: frame.width, height: frame.height, inputHeight: inputHeight ?? inputView.frame.height,
            selection: chatInteraction.assistantLayout && chatInteraction.presentation.selectionState != nil,
            scrollerHidden: scroller?["hidden"]?.isTruthy ?? true, scrollerBadge: counts.scroller, mentions: counts.mentions,
            reactions: counts.reactions, pollVotes: counts.votes, progress: historyLoading, progressDx: screenProgressDx,
            recording: chatInteraction.presentation.recordingState != nil, fadesIn: scroller?["fadesIn"]?.isTruthy == true))
    }

    func syncScreenChrome(transition: ContainedViewLayoutTransition) {
        if let frames = floatingFrames() { screenNavigationChrome?.update(frames, theme: chatTheme ?? theme, motion: .init(transition)) }
    }

    func updateFloatingColumn(transition: ContainedViewLayoutTransition) {
        guard let frames = floatingFrames() else { return }
        inputView.updateFloatingColumnAnchor(frames.anchor.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }, transition: transition)
        screenNavigationChrome?.update(frames, theme: chatTheme ?? theme, motion: .init(transition))
    }

    func updateMentionsCount(mentionsCount: Int32, reactionsCount: Int32, pollVotesCount: Int32, scrollerCount: Int32, animated: Bool) {
        counts = (scrollerCount, mentionsCount, reactionsCount, pollVotesCount)
        syncScreenChrome(transition: animated ? .animated(duration: panelDuration, curve: .easeOut) : .immediate)
        view.needsLayout = true
    }

    func updateScroller(_ state: ChatHistoryState, onlyIfVisibilityChanged: Bool = false) {
        let initial = historyState == nil
        historyState = state
        guard let screenLayout else { return }
        let facts: [String: Value] = [
            "distance": .double(history.documentOffset.y), "atEnd": .bool(state.isDownOfHistory), "empty": .bool(history.isEmpty),
            "initial": .bool(initial), "dragging": .bool(Platform.current.input.pressedMouseButtons & 1 != 0),
            "hidden": scroller?["hidden"] ?? .null, "fadesIn": scroller?["fadesIn"] ?? .bool(false), "visibilityOnly": .bool(onlyIfVisibilityChanged)
        ]
        guard let plan = screenLayout.request("scrollerTransition", [.record(LoomRecord(facts))]) ?? ChatScreenLoomLayout.presentation("scrollerTransition", facts),
              plan["apply"]?.isTruthy == true, let duration = plan["duration"]?.asFiniteDouble else { return }
        scroller = plan
        updateFloatingColumn(transition: duration > 0 ? .animated(duration: duration, curve: .easeOut) : .immediate)
    }

    func screenFrames(inputHeight measured: CGFloat? = nil, measuredWidth: CGFloat? = nil, vertical: Bool? = nil) -> ChatScreenLoomLayout.Frames? {
        guard let screenLayout else { return nil }
        let inputHeight = measured ?? inputView.height(for: frame.width)
        let windowSize = window?.frame.size ?? frame.size
        let width = measuredWidth ?? frame.width
        let search: Bool
        if case .search = header.state.main {
            search = true
        } else {
            search = false
        }
        let input = ChatScreenLoomLayout.Input(
            width: frame.width,
            height: frame.height,
            tolerance: header.state.toleranceHeight,
            inputHeight: inputHeight,
            themeSelector: themeSelectorSlot != nil,
            overflow: navigationOverflow,
            barHeight: ChatHeaderBubblesView.totalHeight,
            headerHeight: header.state.height,
            inset: currentHeaderInset,
            windowHeight: windowSize.height,
            shadowX: -frame.minX,
            shadowWidth: view.superview?.frame.width ?? frame.width,
            chipsHeight: actionChipsHeight,
            hasHistory: (chatInteraction.presentation.historyCount ?? 0) > 0,
            inline: header.state.canDisplayInline ? bubblesView.inlineHeaderFrame(for: width) : nil,
            pinned: bubblesView.inlinePinnedMessageFrame(for: width),
            selectorHeight: themeSelectorSlot?.view.frame.height ?? 0,
            vertical: vertical ?? (monoforumColumn != nil),
            pinHeight: header.state.inlinePinnedHeight,
            pinInline: header.state.canDisplayPinnedInline,
            search: search,
            minimumSearch: ChatHeaderInlineLayout.minimumSearchAccessoryWidth
        )
        return screenLayout.frames(input)
    }
}

public final class ChatControllerView: ChatInputDelegate {

    public let view: LoomView
    public var frame: NSRect { view.frame }
    public var window: NSWindow? { view.window }
    var backingScaleFactor: CGFloat { view.backingScaleFactor }

    let history: ChatHistoryViewport
    let loomHistoryList: ChatLoomHistoryListHost
    let screenHost: ChatScreenLoomHost
    var screenNavigationChrome: ChatScreenChromeHost? { screenHost.chrome }
    let screenLayout: ChatScreenLoomLayout?
    private var counts: (scroller: Int32, mentions: Int32, reactions: Int32, votes: Int32) = (0, 0, 0, 0)
    var screenProgressDx: CGFloat = 0
    var screenOverlays: ChatScreenOverlays?

    private var accessibleSubviews: [NSView] {
        screenHost.slots.accessibleControls.map(\.view) + view.subviews.filter { !screenHost.slots.contains(ObjectIdentifier($0)) }
    }

    private func accessibilityChildren(fallback: () -> [Any]?) -> [Any]? {
        if let alert = screenHost.security?.view, !alert.isHidden { return NSAccessibility.unignoredChildren(from: [alert]) }
        let subviews = self.accessibleSubviews
        let headerView = bubblesView.view
        guard Platform.accessibilityTreeEnabled, let index = subviews.firstIndex(where: { $0 === headerView }) else {
            if Platform.accessibilityTreeEnabled {
                return NSAccessibility.unignoredChildren(from: subviews)
            }
            return fallback()
        }
        let header = subviews[index...].filter { view in
            let midY = screenHost.slots.headerContentFrame(of: ObjectIdentifier(view))?.midY ?? view.frame.midY
            return view === headerView || midY < frame.height / 2
        }
        let rest = subviews.filter { view in !header.contains { $0 === view } }
        let headerElements = NSAccessibility.unignoredChildren(from: header)
        guard let window = headerView.window, !headerView.isHidden else {
            return headerElements + NSAccessibility.unignoredChildren(from: rest)
        }
        let row = window.convertToScreen(headerView.convert(bubblesView.barBounds, to: nil))
        let frameOf: (Any) -> NSRect = { ($0 as? NSAccessibilityProtocol)?.accessibilityFrame() ?? .zero }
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
        return sortedRow + below + NSAccessibility.unignoredChildren(from: rest)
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
    private var scroller: LoomRecord?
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
            if appliedChatTheme.map({ $0 != (chatTheme ?? theme) }) ?? true {
                updateLocalizationAndTheme(theme: chatTheme ?? theme)
            } else {
                bubblesView.updatePresentation(chatInteraction.presentation, force: true)
            }
        }
    }
    private var appliedChatTheme: TelegramPresentationTheme?

    var themeSelectorSlot: LoomSplitSlot?

    let floatingPhotosView: FlippableView = FlippableView()
    var isCopyProtectionEnabled = false

    var backgroundMode: TableBackgroundMode?
    var cachedEdgeColor: NSColor?
    var cachedEdgeColorMode: TableBackgroundMode?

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
        let historyFrame = ChatScreenLoomLayout.rect(initial?["history"]) ?? frameRect.size.bounds
        let model = ChatLoomHistoryModel(frame: historyFrame)
        guard let loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                                     bubbleShape: .direct, drawnOptions: .init(showsHostedBackdrops: true)) else { fatalError("chat history host did not open") }
        history = loomHost.model
        loomHistoryList = loomHost

        bubblesView = ChatHeaderBubblesView(frame: ChatScreenLoomLayout.rect(initial?["bar"]) ?? .zero, chatInteraction: chatInteraction)
        inputView = ChatInputView(frame: ChatScreenLoomLayout.rect(initial?["input"]) ?? .zero, chatInteraction: chatInteraction)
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
        prepareEdgeColor()

        let sharedContext = chatInteraction.interactionContext.sharedContext
        host.watchSecurity(serviceChat: chatInteraction.peerId == PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(777000)), activeCall: { sharedContext.hasActiveCall }, back: { [weak self] in
            self?.bubblesView.backHandler?()
        }, confirm: { [weak self] title, text, button, confirmed in
            guard let window = self?.window as? Window else { return }
            LoomAppUI.ask(text, title: title, ok: button, destructive: true, for: window) { answer in if answer.ok { confirmed() } }
        })
        let overlays = ChatScreenOverlays(layout: screenLayout)
        overlays.push = { [weak self] transition in
            self?.pushScreenOverlays(transition)
        }
        overlays.setVideoThumbnail = { [weak host] item in
            host?.chrome?.setVideoThumbnail(item)
        }
        host.chrome?.onOverlay = { [weak overlays] name in
            switch name {
            case "toast":
                overlays?.tapToast()
            case "star":
                overlays?.tapStar()
            case "video":
                overlays?.tapVideo()
            case "videoAction":
                overlays?.tapVideoAction()
            default:
                break
            }
        }
        screenOverlays = overlays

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
        screenNavigationChrome?.onNavigation = { [weak chatInteraction] action in
            switch action {
            case "scroller": chatInteraction?.scrollToLatest(false)
            case "mentions": chatInteraction?.mentionPressed()
            case "reactions": chatInteraction?.reactionPressed()
            case "pollVotes": chatInteraction?.pollVotePressed()
            case "clearMentions": chatInteraction?.clearMentions()
            case "clearReactions": chatInteraction?.clearReactions()
            default: break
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

    var previousHeaderInsets: (stick: CGFloat, content: CGFloat)?

    var currentHeaderInset: CGFloat = 0

    var navigationOverflow: CGFloat = 0
    private var hasLayout: Bool = false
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

    func updateFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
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
        screenProgressDx = 0
        let inputHeight = inputView.height(for: frame.width)
        guard let screen = screenFrames(inputHeight: inputHeight, measuredWidth: frame.width),
              let floating = floatingFrames(inputHeight: screen.input.height) else { return }
        let headerHeight = screen.panelHeight
        bubblesView.displaysInlineHeader = screen.inline
        bubblesView.extendedContentHeight = headerHeight
        bubblesView.compactTitle = headerHeight == 0
        screenHost.update(screen: frame.size.bounds, wallpaper: screen.wallpaper, transition: transition)
        screenNavigationChrome?.layout(size: frame.size)
        mountHeader(screen, transition: transition)
        mountHistory(screen, previousHeight: previousHeight, height: frame.height, transition: transition)
        mountComposer(screen, transition: transition)
        mountEdges(screen, transition: transition)
        inputView.updateFloatingColumnAnchor(floating.anchor.map { view.convert(NSPoint(x: 0, y: $0), to: nil) }, transition: transition)
        mountHistoryAccessories(transition: transition)
        mountOverlays(screen, width: frame.width, transition: transition)
        mountTopics(screen, transition: transition)
        screenNavigationChrome?.update(floating, theme: chatTheme ?? theme, motion: .init(transition))
        self.textInputSuggestionsView?.updateRect(transition: transition)
    }

    public var responder: NSResponder? {
        return inputView.responder
    }

    public func updateLocalizationAndTheme(theme: PresentationTheme) {
        for child in view.subviews where !screenHost.slots.contains(ObjectIdentifier(child)) {
            (child as? AppearanceViewProtocol)?.updateLocalizationAndTheme(theme: theme)
        }
        inputView.updateLocalizationAndTheme(theme: theme)

        let chatTheme = self.chatTheme ?? theme as! TelegramPresentationTheme
        appliedChatTheme = chatTheme
        prepareEdgeColor()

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
