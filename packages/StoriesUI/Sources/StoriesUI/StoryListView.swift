import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Postbox
import TGModernGrowingTextView
import TelegramMedia
import FoundationUtils
import AvatarUI
import ChatHistoryModel
import ChatUI
import EntertainmentUI
import InlineStickers
import InputDataUI
import InputTextView
import LocalAnimations
import InAppSettings
import Localization
import LoomCore
import SceneEffects
import TelegramContext
import Reactions
import TelegramTheme
import TelegramUtils
import TelegramMediaUtils
import InlineStickerLayer

extension MediaArea {
    var title: String {
        switch self {
        case .venue:
            return L.storyView.mediaAreaViewLocation
        case .reaction:
            return ""
        case .weather:
            return ""
        case .channelMessage:
            return L.storyView.mediaAreaViewMessage
        case .link:
            return L.storyView.mediaAreaOpenUrl
        case .starGift:
            return L.story.widgetOpenGift
        }
    }
    var menu: MenuAnimation {
        switch self {
        case .venue:
            return MenuAnimation.menu_location
        case .reaction:
            return MenuAnimation.menu_reactions
        case .channelMessage:
            return MenuAnimation.menu_show_message
        case .link:
            return MenuAnimation.menu_copy_link
        case .weather:
            return MenuAnimation.menu_copy_link
        case .starGift:
            return MenuAnimation.menu_show_message
        }
    }
    var canDraw: Bool {
        switch self {
        case .venue:
            return false
        case .channelMessage:
            return false
        case .reaction:
            return true
        case .link:
            return false
        case .weather:
            return true
        case .starGift:
            return false
        }
    }
    
    var canClick: Bool {
        switch self {
        case .venue:
            return true
        case .channelMessage:
            return true
        case .reaction:
            return false
        case .link:
            return true
        case .weather:
            return false
        case .starGift:
            return true
        }
    }
    
    var reaction: MessageReaction.Reaction? {
        switch self {
        case let .reaction(_, reaction, _):
            return reaction
        default:
            return nil
        }
    }
    var isDark: Bool {
        switch self {
        case let .reaction(_, _, flags):
            return flags.contains(.isDark)
        default:
            return false
        }
    }
    
}

public final class StoryListView : Control {
    

    enum UpdateIndexResult {
        case invoked
        case moveBack
        case moveNext
    }
    
    struct TransitionData {
        let direction: TranslateDirection
        let animateContainer: LayerBackedView
        let view1: LayerBackedView
        let view2: LayerBackedView
        let previous: StoryListView
    }
    
    fileprivate let ready: ValuePromise<Bool> = ValuePromise(false, ignoreRepeated: true)
    
    var getReady: Signal<Bool, NoError> {
        return self.ready.get() |> filter { $0 } |> take(1)
    }
    
    fileprivate var transition: TransitionData?

    var storyId: AnyHashable? {
        if let entry = entry {
            return entry.item.storyItem.id
        }
        return nil
    }
    var story: StoryContentItem? {
        if let entry = entry {
            return entry.item
        }
        return nil
    }
    var id: PeerId? {
        return self.entry?.peer.id
    }
    
    private var entry: StoryContentContextState.FocusedSlice? = nil
    private let magnifyDispsosable = MetaDisposable()
    
    private var messagesView: StoryStreamMessagesView?
    
    
    private var current: StoryLayoutView? {
        didSet {
            if let magnify = current?.magnify {
                controls.redirectView = magnify
                magnifyDispsosable.set(magnify.magnifyUpdaterValue.start(next: { [weak self] value in
                    self?.arguments?.interaction.updateMagnify(value)
                }))
            } else {
                self.arguments?.interaction.updateMagnify(1.0)
                magnifyDispsosable.set(nil)
                controls.redirectView = nil
            }
        }
    }
    private var arguments: StoryArguments?
    private var context: (any AccountContextProtocol)?
    private let controls = StoryTapSurface(frame: .zero)
    private var chrome: StoryChromeView?
    private var captionOn = false
    private var musicFile: TelegramMediaFile?
    private var seekPaused = false
    private var sidePressed: Bool?

    private var interactiveMedias:View = View(frame: .zero)
    private var areaProxies: [View] = []
    private var chromeAreas: [StoryChromeArea] = []

    private var areaMenuShown = false
        
    private(set) var inputView: (NSView & StoryInput)!
    let container = View()
    private let content = StoryMorphContentView()
    
    
    var textView: NSTextView? {
        return self.inputView?.input
    }
    var inputTextView: UITextView? {
        return self.inputView?.text
    }
    
    
    private let presentationDisposable = MetaDisposable()

    func setArguments(_ arguments: StoryArguments?) {
        presentationDisposable.set(nil)
        self.arguments = arguments
        guard let interaction = arguments?.interaction else { return }
        var previous = interaction.presentation
        presentationDisposable.set((interaction.presentationUpdates |> deliverOnMainQueue).start(next: { [weak self] update in
            let oldValue = previous
            previous = update.value
            guard update.value != oldValue else { return }
            self?.applyStoryState(update.value, previous: oldValue, animated: update.animated)
        }))
    }
    public required init(frame frameRect: NSRect) {
        
        super.init(frame: frameRect)
        
        container.layer?.masksToBounds = true
        content.addSubview(self.controls)
        content.addSubview(self.interactiveMedias)
        container.layer?.masksToBounds = false
        content.layer?.masksToBounds = false
        interactiveMedias.layer?.masksToBounds = false
                
        container.addSubview(content)
        
        interactiveMedias.isEventLess = true
        
        controls.controlOpacityEventIgnored = true
        
        addSubview(container)
        controls.layer?.cornerRadius = 10
        
        controls.set(handler: { [weak self] control in
            guard let event = control.interactionEvent else {
                return
            }
            self?.showStoryMenu(event: event, anchor: control)
        }, for: .RightDown)
        
        controls.set(handler: { [weak self] _ in
            self?.updateSides()
           self?.arguments?.down()
        }, for: .Down)
        
        controls.set(handler: { [weak self] _ in
            self?.updateSides()
            self?.arguments?.longDown()
        }, for: .LongMouseDown)
        
        
        controls.set(handler: { [weak self] _ in
            self?.arguments?.up()
            self?.updateSides()
        }, for: .Up)
        
        controls.set(handler: { [weak self] control in
            if let event = Control.currentInteractionEvent {
                let point = control.convert(event.locationInWindow, from: nil)
                if let value = self?.findMediaArea(point) {
                    self?.arguments?.activateMediaArea(value)
                } else {
                    if point.x < control.frame.width / 2 {
                        self?.arguments?.prevStory()
                    } else {
                        self?.arguments?.nextStory()
                    }
                    self?.updateSides()
                }
            }
        }, for: .Click)
        
        
        self.userInteractionEnabled = false
    }
    
    
    private func showStoryMenu(event: NSEvent, anchor control: Control) {
        guard let arguments = self.arguments, let story = self.story, let peer = story.peer else {
            return
        }
        let peerId = peer.id
        if peer.isService {
            if let menu = arguments.storyContextMenu(story) {
                AppMenu.show(menu: menu, event: event, for: control)
            }
        } else {

            var selectedItems: [EmojiesSectionRowItem.SelectedItem] = []

            if let reaction = story.storyItem.myReaction {
                switch reaction {
                case let .builtin(emoji):
                    selectedItems.append(.init(source: .builtin(emoji), type: .transparent))
                case let .custom(fileId):
                    selectedItems.append(.init(source: .custom(fileId), type: .transparent))
                case .stars:
                    break
                }
            }
            let window: Signal<Window?, NoError>
            if story.peerId == arguments.context.peerId {
                window = .single(nil)
            } else {
                window = storyReactionsWindow(context: arguments.context, peerId: peerId, react: arguments.likeAction, onClose: {

                }, selectedItems: selectedItems) |> deliverOnMainQueue
            }

            _ = window.start(next: { [weak arguments] panel in
                if let menu = arguments?.storyContextMenu(story) {

                    menu.topWindow = panel
                    AppMenu.show(menu: menu, event: event, for: control)
                }
            })
        }
    }

    private func mediaAreaViewerRect(_ mediaArea: MediaArea) -> NSRect {
        let referenceSize = self.controls.frame.size
        let size = CGSize(width: 16.0, height: 16.0)
        var frame = CGRect(x: mediaArea.coordinates.x / 100.0 * referenceSize.width - size.width / 2.0, y: (mediaArea.coordinates.y - mediaArea.coordinates.height * 0.5)  / 100.0 * referenceSize.height - size.height / 2.0, width: size.width, height: size.height)
        frame = frame.offsetBy(dx: 0.0, dy: -8)

        return frame
    }
    
    func showMediaAreaViewer(_ mediaArea: MediaArea) {
        guard let event = chrome?.currentEvent, let anchor = chrome?.areaAnchor(self.mediaAreaViewerRect(mediaArea)) else {
            return
        }
        areaMenuShown = true

        let menu = StoryViewerLoomMenus.make(presentation: .current(darkAppearance.colors))
        menu.addItem(ContextMenuItem(mediaArea.title, handler: { [weak self] in
            self?.arguments?.invokeMediaArea(mediaArea)
        }, itemImage: mediaArea.menu.value))
        
        switch mediaArea {
        case .link(_, let url):
            menu.addItem(ContextSeparatorItem())
            let item = ContextMenuItem(url, itemMode: .normal)
            item.isEnabled = false
            menu.addItem(item)
        default:
            break
        }

        menu.onClose = { [weak self] in
            self?.arguments?.deactivateMediaArea(mediaArea)
        }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }
    
    func hideMediaAreaViewer() {
        areaMenuShown = false
    }
    
    
    private func findMediaArea(_ point: NSPoint) -> MediaArea? {
        guard let story = self.story else {
            return nil
        }
        
        let point = NSMakePoint(point.x, point.y)
                
        let referenceSize = self.controls.frame.size
        
        var selectedMediaArea: MediaArea?
                                                
        func isPoint(_ point: CGPoint, in area: MediaArea) -> Bool {
            let tx = point.x - area.coordinates.x / 100.0 * referenceSize.width
            let ty = point.y - area.coordinates.y / 100.0 * referenceSize.height
            
            let rad = -area.coordinates.rotation * Double.pi / 180.0
            let cosTheta = cos(rad)
            let sinTheta = sin(rad)
            let rotatedX = tx * cosTheta - ty * sinTheta
            let rotatedY = tx * sinTheta + ty * cosTheta
            
            return abs(rotatedX) <= area.coordinates.width / 100.0 * referenceSize.width / 2.0 && abs(rotatedY) <= area.coordinates.height / 100.0 * referenceSize.height / 2.0
        }

        
        for area in story.storyItem.mediaAreas {
            if isPoint(point, in: area), area.canClick {
                selectedMediaArea = area
                break
            }
        }
        return selectedMediaArea
    }
    
    private func updateSides(animated: Bool = true) {
        if let args = self.arguments {
            let isPrev: Bool?
            if !args.interaction.presentation.longDown, let event = Control.currentInteractionEvent, event.type == .leftMouseDown {
                let point = controls.convert(event.locationInWindow, from: nil)
                if point.x < controls.frame.width / 2 {
                    isPrev = true
                } else {
                    isPrev = false
                }
            } else {
                isPrev = nil
            }
            
            let pressed: Bool? = !areaMenuShown ? isPrev : nil
            updateChromeShade(pressedPrev: pressed, animated: animated)
        }
    }

    private func updateChromeShade(pressedPrev: Bool?, animated: Bool) {
        sidePressed = pressedPrev
        chrome?.setShade(hasPrev: entry?.previousItemId != nil, hasNext: entry?.nextItemId != nil, prev: pressedPrev == true, next: pressedPrev == false, animated: animated)
    }

    private func installChrome(context: any AccountContextProtocol) {
        guard chrome == nil, let view = StoryChromeView(context: context) else {
            return
        }
        view.onEvent = { [weak self] name, arguments in
            self?.handleChromeEvent(name, arguments)
        }
        chrome = view
        content.addSubview(view)
    }

    private func syncChromeHeader(animated: Bool) {
        guard let chrome = chrome else {
            return
        }
        guard let context = self.context, let arguments = self.arguments, let entry = self.entry else {
            chrome.setHeader(nil, animated: animated)
            return
        }
        let content = StoryChromeHeaderContent(context: context, arguments: arguments, groupId: entry.peer.id, peer: entry.peer._asPeer(), story: entry.item, slice: entry, images: chrome.images)
        chrome.setHeader(content, animated: animated)
        let presentation = arguments.interaction.presentation
        syncChromeMute(isMuted: presentation.isMuted, volume: presentation.volume)
    }

    private func syncChromeMute(isMuted: Bool, volume: Float) {
        guard let story = self.story, let arguments = self.arguments else {
            return
        }
        let silent = isMuted || volume == 0
        if arguments.interaction.hasNoSound(story.storyItem) {
            chrome?.setMute(image: StoryChromeImages.cantUnmute, label: L.story.controlsVideoNoSound)
        } else {
            chrome?.setMute(image: silent ? StoryChromeImages.muted : StoryChromeImages.unmuted, label: silent ? L.voiceOver.commonUnmute : L.voiceOver.commonMute)
        }
    }

    private func handleChromeEvent(_ name: String, _ arguments: [Value]) {
        switch name {
        case "seekStart":
            self.arguments?.interaction.update { current in
                var current = current
                current.isSeeking = true
                return current
            }
            if case .playing = current?.state {
                seekPaused = true
                current?.pause()
            } else {
                seekPaused = false
            }
        case "seek":
            if let value = arguments.first?.asDouble {
                current?.seek(toProgress: value)
            }
        case "seekFinish":
            self.arguments?.interaction.update { current in
                var current = current
                current.isSeeking = false
                return current
            }
            if case .paused = current?.state, seekPaused {
                current?.play()
            }
            seekPaused = false
        case "pauseOverlay":
            resetInputView()
        case "author":
            if let peerId = story?.peer?.id {
                self.arguments?.openPeerInfo(peerId, chrome?.anchor(for: .author))
            }
        case "date":
            if let peerId = chrome?.dateTargetPeerId {
                self.arguments?.openChat(peerId, nil, nil)
            }
        case "mute":
            if let story = story, let arguments = self.arguments {
                if arguments.interaction.hasNoSound(story.storyItem) {
                    arguments.showTooltipText(L.story.controlsVideoNoSound, MenuAnimation.menu_speaker_muted)
                } else {
                    arguments.interaction.toggleMuted()
                }
            }
        case "volume":
            if let event = chrome?.currentEvent, let anchor = chrome?.anchor(for: .muted) {
                let menu = StoryVolumeLoomMenu.make(volume: FastSettings.volumeStoryRate) { [weak self] value in
                    self?.arguments?.interaction.setVolume(value)
                }
                AppMenu.show(menu: menu, event: event, for: anchor)
            }
        case "more":
            if let event = chrome?.currentEvent, let anchor = chrome?.anchor(for: .more), let story = story, let menu = self.arguments?.storyContextMenu(story) {
                AppMenu.show(menu: menu, event: event, for: anchor)
            }
        case "privacy":
            if let story = story, let arguments = self.arguments, let anchor = chrome?.anchor(for: .privacy) {
                if story.peerId != arguments.context.peerId {
                    arguments.showFriendsTooltip(anchor, story)
                } else {
                    arguments.setupPrivacy(story)
                }
            }
        case "area":
            if let index = arguments.first?.asInt {
                playChromeArea(index)
            }
        case "music":
            showMusicMenu()
        case "captionToggle":
            if let revealed = chrome?.captionState.revealed {
                self.arguments?.interaction.update { current in
                    var current = current
                    current.readingText = !revealed
                    current.isSpacePaused = false
                    return current
                }
            }
        case "repost":
            openChromeRepost()
        case "rightDown":
            if let event = chrome?.currentEvent {
                showStoryMenu(event: event, anchor: controls)
            }
        default:
            break
        }
    }
    
    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }
    

    func resetInputView() {
        self.inputView?.resetInputView()
        self.arguments?.interaction.update { current in
            var current = current
            current.hasReactions = false
            return current
        }
    }
    
    private func applyStoryState(_ value: StoryInteraction.State, previous oldValue: StoryInteraction.State, animated: Bool) {
        guard let context = self.arguments?.context else {
            return
        }
        
        
        
        var isPaused: Bool = false

        if let current = current, current.isEqual(to: value.storyId) {
            if value.isPaused {
                current.pause()
                isPaused = true
            } else {
                current.play()
                isPaused = false
            }
        } else {
            current?.pause()
            isPaused = true
        }
        
        if oldValue.isMuted != value.isMuted {
            if value.isMuted {
                current?.mute()
            } else {
                current?.unmute()
            }
        }
        
        if oldValue.volume != value.volume {
            current?.setVolume(value.volume)
        }
        
        syncChromeMute(isMuted: value.isMuted, volume: value.volume)
        
        if oldValue.readingText != value.readingText {
            if let story = self.current?.story {
                self.updateText(story, state: value.readingText ? .revealed : .concealed, animated: animated, context: context)
            }
        }
        
        if value.inputRecording != oldValue.inputRecording {
            self.updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        }
        
        self.applyMessages(value.mediaCall?.messages, lastHideMessageId: value.lastHideMessageId, animated: animated)
        
        if let groupId = self.entry?.peer.id {
            let curInput = value.inputs[groupId]
            let prevInput = oldValue.inputs[groupId]
            if let curInput = curInput, let prevInput = prevInput {
                inputView.updateInputText(curInput, prevState: prevInput, animated: animated)
            }
            inputView.updateState(value, animated: animated)
        }
                
        
        let showsPause = isPaused && self.current != nil && self.entry?.peer.id == value.entryId && (value.wideInput || value.inputRecording != nil || value.hasReactions)
        if showsPause {
            chrome?.setPause(shown: true, label: L.voiceOver.commonClose, animated: animated)
        } else if chrome?.pauseShown == true {
            self.updateLayout(size: frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
            chrome?.setPause(shown: false, label: L.voiceOver.commonClose, animated: animated)
        }

        self.controls.userInteractionEnabled = !value.magnified


        let isControlHid = value.longDown || value.magnified //|| value.isSpacePaused
        let prevIsControlHid = oldValue.longDown || oldValue.magnified //|| oldValue.isSpacePaused

        if isControlHid != prevIsControlHid {
            self.chrome?.setHidden(isControlHid, animated: animated)
        }
        self.chrome?.setCaptionHidden(isControlHid || value.wideInput, animated: animated)

        self.updateSides(animated: animated)
        
        DispatchQueue.main.async { [weak self] in
            self?.syncChromeHeader(animated: false)
        }
        
        
    }
    
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        
        if let morph = self.morph, morph.phase == .opening, size != self.morphLayoutSize {
            morph.finish()
        }
        
        var bottomInset: CGFloat = 110
        if let inputView = self.inputView {
            bottomInset = inputView.reservesStageInset
        }
        
        let maxSize = NSMakeSize(frame.width - 100, frame.height - bottomInset)
        let aspect = StoryLayoutView.size.aspectFitted(maxSize)
        let containerSize: NSSize
        if let arguments = self.arguments, arguments.interaction.presentation.wideInput || arguments.interaction.presentation.inputRecording != nil {
            containerSize = NSMakeSize(min(aspect.width + 60, size.width - 20), aspect.height)
        } else {
            containerSize = aspect
        }
        if container.superview == self {
            transition.updateFrame(view: container, frame: CGRect(origin: CGPoint(x: floorToScreenPixels(backingScaleFactor, (frame.width - containerSize.width) / 2), y: 20), size: NSMakeSize(containerSize.width, size.height)))
        }

        
        if let current = self.current, self.content.superview == container {
            let rect = CGRect(origin: CGPoint(x: (containerSize.width - aspect.width) / 2, y: 0), size: aspect)
            transition.updateFrame(view: self.content, frame: rect)

            transition.updateFrame(view: self.interactiveMedias, frame: rect.size.bounds)
            
            transition.updateFrame(view: current, frame: rect.size.bounds)
            
            transition.updateFrame(view: controls, frame: rect.size.bounds)
                        
            if let chrome = chrome {
                transition.updateFrame(view: chrome, frame: rect.size.bounds)
            }

            layoutInteractiveMedia(transition: transition)
        }
        inputView?.updateInputState(animated: transition.isAnimated)
        
        if captionOn, let chrome = chrome, chrome.captionWidth != controls.frame.width {
            chrome.captionWidth = controls.frame.width
            if let metrics = chrome.captionHost.resize(width: controls.frame.width, transition: .immediate) {
                chrome.setCaption(metrics, revealed: chrome.captionState.revealed, animated: false)
            }
        }
        self.updateMusicBottom()
    }
    
    private var morph: StoryMorphTransition?
    private var pendingMorphSource: NSView?
    private var morphLayoutSize: NSSize = .zero

    static var reduceMotion: Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-StoryMorphReduceMotion") {
            return true
        }
        #endif
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    private var morphChrome: [NSView] {
        return self.content.subviews.filter { !($0 is StoryLayoutView) }
    }

    private func setMorphInTransition(_ value: Bool) {
        self.arguments?.interaction.update { current in
            var current = current
            current._inTransition = value
            return current
        }
    }

    func animateAppearing(from control: NSView?) {
        self.morph?.finish()
        if StoryListView.reduceMotion {
            return
        }
        guard let control = control else {
            self.animateAppearingWithoutSource()
            return
        }
        self.pendingMorphSource = control
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        self.content.alphaValue = 0
        CATransaction.commit()
        if self.window != nil {
            self.startPendingMorph()
        }
    }

    private func startPendingMorph() {
        guard let control = self.pendingMorphSource, let window = self.window else {
            return
        }
        self.pendingMorphSource = nil
        window.contentView?.layoutSubtreeIfNeeded()
        self.morphLayoutSize = self.frame.size
        self.setMorphInTransition(true)
        let morph = StoryMorphTransition.open(content: self.content, from: control, targetRadius: 10, chrome: { [weak self] in
            return self?.morphChrome ?? []
        }, restore: { [weak self] content in
            self?.restoreMorphContent(content)
        })
        guard let morph = morph else {
            self.setMorphInTransition(false)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            self.content.alphaValue = 1
            CATransaction.commit()
            self.animateAppearingWithoutSource()
            return
        }
        self.morph = morph
        self.content.didAddSubviewHandler = { [weak self] in
            self?.morph?.syncChrome()
        }
        morph.onPhaseCompleted = { [weak self, weak morph] phase in
            guard let self = self, let morph = morph, self.morph === morph else {
                return
            }
            if phase == .open {
                self.morph = nil
                self.setMorphInTransition(false)
            }
        }
        self.animateInputAppearing()
    }

    private func animateAppearingWithoutSource() {
        storyMorphIsolatedAnimations(duration: 0.4) {
            self.container.layer?.animateScaleSpring(from: 0.94, to: 1, duration: 0.4, bounce: true)
        }
    }

    private func animateInputAppearing() {
        guard let layer = self.inputView?.layer else {
            return
        }
        let plan = StoryMorphPlan(from: StoryMorphState(center: CGPoint(x: 0, y: 40), size: CGSize(width: 1, height: 1), roundness: 0, openness: 0), to: StoryMorphState(center: .zero, size: CGSize(width: 1, height: 1), roundness: 0, openness: 1), springs: .expand)
        let times = StoryMorphSampling.times(duration: plan.duration)
        guard plan.duration > 0, times.count > 1 else {
            return
        }
        storyMorphIsolatedAnimations(duration: plan.duration) {
            layer.animateKeyframes(values: times.map { NSNumber(value: Double(plan.state(at: $0).center.y)) }, duration: plan.duration, keyPath: "position.y", timingFunction: .linear, additive: true)
        }
    }

    private func restoreMorphContent(_ content: NSView) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        if let first = self.container.subviews.first {
            self.container.addSubview(content, positioned: .below, relativeTo: first)
        } else {
            self.container.addSubview(content)
        }
        content.alphaValue = 1
        self.updateLayout(size: self.frame.size, transition: .immediate)
        CATransaction.commit()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window != nil, self.pendingMorphSource != nil {
            DispatchQueue.main.async { [weak self] in
                self?.startPendingMorph()
            }
        }
    }

    var contentView: NSView {
        return container
    }

    func animateDisappearing(to control: NSView?) {
        self.pendingMorphSource = nil
        if let morph = self.morph {
            switch morph.phase {
            case .opening:
                morph.close(to: control, completion: {})
                return
            case .closing:
                return
            case .open, .closed:
                self.morph = nil
            }
        }
        guard !StoryListView.reduceMotion, self.window != nil, self.content.superview === self.container else {
            return
        }
        self.morph = StoryMorphTransition.close(content: self.content, to: control, targetRadius: 10, chrome: { [weak self] in
            return self?.morphChrome ?? []
        }, completion: {})
        self.content.didAddSubviewHandler = { [weak self] in
            self?.morph?.syncChrome()
        }
    }

    func zoomIn() {
        self.current?.magnify?.zoomIn()
    }
    func zoomOut() {
        self.current?.magnify?.zoomOut()
    }

    func update(context: any AccountContextProtocol, entry: StoryContentContextState.FocusedSlice?) {
                
        
        self.context = context
        self.entry = entry
        self.controls.isHidden = entry == nil
        self.installChrome(context: context)
        self.chrome?.isHidden = entry == nil

        guard let arguments = self.arguments else {
            return
        }

        if let entry = entry {
            self.chrome?.progress.initialize(count: entry.item.dayCounters?.totalCount ?? entry.totalCount)

            if self.inputView == nil {
                let maxSize = NSMakeSize(frame.width - 100, frame.height - 110)
                let aspect = StoryLayoutView.size.aspectFitted(maxSize)
                
                self.inputView = StoryInputFactory.make(entry: entry, context: arguments.context, width: aspect.width)
                self.container.addSubview(self.inputView)
                
                inputView.installInputStateUpdate({ [weak self] state in
                    switch state {
                    case .focus:
                        self?.arguments?.inputFocus()
                    case .none:
                        self?.arguments?.inputUnfocus()
                    }
                    if let `self` = self {
                        self.updateLayout(size: self.frame.size, transition: .animated(duration: 0.2, curve: .easeOut))
                    }
                })
                
                self.inputView.update(entry.item, animated: false)
                self.inputView.setArguments(self.arguments, groupId: entry.peer.id)
            }
            
            if let current = self.current, !current.isEqual(to: entry.item.storyItem.id) {
                self.redraw()
                self.syncChromeAreas(animated: false)
            } else if let current = self.current, current.isHighQuality != entry.additionalPeerData.preferHighQualityStories {
                self.redraw()
            } else if let current = self.current {
                self.updateStoryState(current.state)
                self.syncChromeHeader(animated: true)
                self.inputView.update(entry.item, animated: true)
                self.syncChromeAreas(animated: true)
            } else {
                self.redraw()
                self.syncChromeAreas(animated: false)
            }
        } else {
            let size = NSMakeSize(frame.width - 100, frame.height - 110)
            let aspect = StoryLayoutView.size.aspectFitted(size)
            let current = StoryLayoutView(frame: aspect.bounds)
            self.current = current
            content.addSubview(current, positioned: .below, relativeTo: self.controls)
            self.updateLayout(size: frame.size, transition: .immediate)
        }
        
    }
    
    private let disposable = MetaDisposable()
    func redraw() {
        guard let context = context, let arguments = self.arguments, let entry = self.entry else {
            return
        }
        let groupId = entry.peer.id
        let previous = self.current
        
        let size = NSMakeSize(frame.width - 100, frame.height - 110)
        let aspect = StoryLayoutView.size.aspectFitted(size)
        let current = StoryLayoutView.makeView(for: entry.item.storyItem, isHighQuality: entry.additionalPeerData.preferHighQualityStories, peerId: entry.peer.id, peer: entry.peer._asPeer(), context: context, frame: aspect.bounds, arguments: arguments)
        
        self.current = current
        self.firstPlayingState = true
        
        if let previous = previous {
            previous.onStateUpdate = nil
            previous.disappear()
        }
        
        if previous?.story?.id != entry.item.storyItem.id {
            self.captionOn = false
            self.chrome?.setCaption(nil, revealed: false, animated: false)
            self.chrome?.setRepost(nil, arguments: nil, animated: false)
        }
        
        let story = entry.item
        


        
        self.content.addSubview(current, positioned: .below, relativeTo: self.controls)

        self.updateChromeShade(pressedPrev: sidePressed, animated: false)

        self.applyMessages(arguments.interaction.presentation.mediaCall?.messages, lastHideMessageId: arguments.interaction.presentation.lastHideMessageId, animated: true)

        
        self.updateLayout(size: self.frame.size, transition: .immediate)

        self.syncChromeHeader(animated: false)

        
        arguments.interaction.flushPauses()
        
        
        current.onStateUpdate = { [weak self] state in
            self?.updateStoryState(state)
        }
        
        current.appear(isMuted: arguments.interaction.presentation.isMuted, volume: arguments.interaction.presentation.volume)
        self.updateStoryState(current.state)

        self.inputView.update(entry.item, animated: false)
        
        
        self.updateText(story.storyItem, state: .concealed, animated: false, context: context)

        self.ready.set(true)
        
        
        let ready: Signal<Bool, NoError> = current.getReady
        
        _ = ready.start(next: { [weak previous, weak current] _ in
            previous?.removeFromSuperview()
            current?.backgroundColor = NSColor.black
        })
        applyStoryState(arguments.interaction.presentation, previous: arguments.interaction.presentation, animated: false)
        
    }
    
    private func applyMessages(_ state: GroupCallMessagesContext.State?, lastHideMessageId: Int64?, animated: Bool) {
        if let state = state, !state.messages.isEmpty, let arguments {
            let current: StoryStreamMessagesView
            if let view = self.messagesView {
                current = view
            } else {
                let height = floorToScreenPixels(content.bounds.height / 2)
                current = StoryStreamMessagesView(frame: NSMakeRect(0, height, content.bounds.width, height))
                self.messagesView = current
                let anchor: NSView = chrome ?? interactiveMedias
                content.addSubview(current, positioned: .below, relativeTo: anchor)
            }
            current.update(state: state, lastHideMessageId: lastHideMessageId, arguments: arguments, animated: animated)
        } else if let view = self.messagesView {
            performSubviewRemoval(view, animated: animated)
            self.messagesView = nil
        }
    }
    
    private func syncChromeAreas(animated: Bool) {
        guard let chrome = chrome, let arguments = self.arguments, let item = self.entry?.item.storyItem else {
            return
        }
        var areas: [StoryChromeArea] = []
        for media in item.mediaAreas where media.canDraw {
            switch media {
            case let .reaction(coordinates, reaction, flags):
                let count = item.views?.reactions.first(where: { $0.value == reaction })?.count
                areas.append(.reaction(StoryChromeReactionArea(coordinates: coordinates, reaction: reaction, isDark: flags.contains(.isDark), isFlipped: flags.contains(.isFlipped), count: Int(count ?? 0))))
            case let .weather(coordinates, emoji, temperature, color):
                areas.append(.weather(StoryChromeWeatherArea(coordinates: coordinates, emoji: emoji, temperature: temperature, color: color)))
            default:
                break
            }
        }
        chromeAreas = areas
        while areaProxies.count > areas.count {
            areaProxies.removeLast().removeFromSuperview()
        }
        while areaProxies.count < areas.count {
            let proxy = View(frame: .zero)
            proxy.isEventLess = true
            interactiveMedias.addSubview(proxy)
            areaProxies.append(proxy)
        }
        layoutInteractiveMedia(transition: .immediate)
        chrome.setAreas(areas, key: "\(self.entry?.peer.id.toInt64() ?? 0).\(item.id)", reactions: arguments.interaction.presentation.reactions, animated: animated)
    }

    func layoutInteractiveMedia(transition: ContainedViewLayoutTransition) {
        for (index, area) in chromeAreas.enumerated() where areaProxies.indices.contains(index) {
            transition.updateFrame(view: areaProxies[index], frame: StoryChromeAreaGeometry.rect(area.coordinates, in: controls.frame.size))
        }
    }

    private func playChromeArea(_ index: Int) {
        guard chromeAreas.indices.contains(index), areaProxies.indices.contains(index), case let .reaction(area) = chromeAreas[index], let arguments = self.arguments else {
            return
        }
        guard chrome?.replayArea(index) == true else {
            return
        }
        let update: UpdateMessageReaction
        switch area.reaction {
        case let .builtin(string):
            update = .builtin(string)
        case let .custom(fileId):
            update = .custom(fileId: fileId, file: nil)
        case .stars:
            update = .stars
        }
        arguments.like(area.reaction, arguments.interaction.presentation)
        playStoryReaction(StoryReactionAction(item: update, fromRect: nil), context: arguments.context, in: areaProxies[index])
    }

    private func syncChromeMusic(_ story: EngineStoryItem) {
        guard let file = story.music?._asMedia() as? TelegramMediaFile else {
            musicFile = nil
            chrome?.setMusic(nil)
            return
        }
        musicFile = file
        let music = file.musicText
        let title = music.0.isEmpty ? (file.fileName ?? "Audio") : music.0
        let artist = music.1
        let label = artist.isEmpty ? title : L.voiceOver.chatMusicTitle(title, artist)
        chrome?.setMusic(StoryChromeMusicContent(title: title, artist: artist, label: label))
        updateMusicBottom()
    }

    private func updateMusicBottom() {
        let textBottom: CGFloat
        if captionOn {
            textBottom = -4
        } else {
            textBottom = controls.frame.maxY - 4
        }
        chrome?.setMusicBottom(textBottom)
    }

    private func openChromeRepost() {
        guard let story = self.story?.storyItem, let arguments = self.arguments, let forwardInfo = story.forwardInfo else {
            return
        }
        guard case let .known(peer, id, _) = forwardInfo else {
            return
        }
        let storyId = StoryId(peerId: peer.id, id: id)
        if storyId.id != 0 {
            arguments.openStory(storyId)
        } else {
            for media in story.mediaAreas {
                if case let .channelMessage(_, messageId) = media {
                    arguments.openChat(messageId.peerId, messageId, nil)
                }
            }
        }
    }

    private func showMusicMenu() {
        guard let file = self.musicFile, let context = self.context, let event = chrome?.currentEvent, let anchor = chrome?.anchorForMusic() else { return }
        let menu = StoryViewerLoomMenus.make()
        menu.addItem(ContextMenuItem(L.storyListView.addToSavedMessages, handler: { [weak context] in
            guard let context else { return }
            _ = Sender.enqueue(message: .message(text: "", attributes: [], inlineStickers: [:], mediaReference: .standalone(media: file), threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: []), context: context, peerId: context.peerId).start()
            showModalText(for: context.window, text: L.audio.playlistAlertSavedSuccess)
        }, itemImage: MenuAnimation.menu_bookmark.value))

        menu.addItem(ContextMenuItem(L.storyListView.addToProfile, handler: { [weak context] in
            guard let context else { return }
            _ = context.engine.peers.addSavedMusic(file: .standalone(media: file)).start()
            showModalText(for: context.window, text: L.audio.playlistAlertAddedToProfile)
        }, itemImage: MenuAnimation.menu_music_add.value))

        AppMenu.show(menu: menu, event: event, for: anchor)
    }

    private func updateText(_ story: EngineStoryItem, state: StoryCaptionHostView.State, animated: Bool, context: any AccountContextProtocol) {
        
        let text = story.text
        
        let entities: [MessageTextEntity] = story.entities
        
        var hasText: Bool = !text.isEmpty && !(story.media._asMedia() is TelegramMediaUnsupported)
        if let _ = story.forwardInfo {
            hasText = true
        }
        
        if hasText, let chrome = self.chrome {
            let transition: ContainedViewLayoutTransition
            if animated {
                transition = .animated(duration: 0.2, curve: .easeOut)
            } else {
                transition = .immediate
            }
            let metrics = chrome.captionHost.update(text: text, entities: entities, context: context, state: state, width: controls.frame.width, transition: transition, toggleState: { [weak self] state in
                self?.arguments?.interaction.update { current in
                    var current = current
                    current.readingText = state == .revealed
                    current.isSpacePaused = false
                    return current
                }
            }, arguments: arguments)
            captionOn = true
            chrome.captionWidth = controls.frame.width
            chrome.setCaption(metrics, revealed: state == .revealed, animated: animated)
            if let forwardInfo = story.forwardInfo {
                chrome.setRepost(StoryChromeRepostContent(forwardInfo: forwardInfo, context: context), arguments: arguments, animated: animated)
            } else {
                chrome.setRepost(nil, arguments: nil, animated: animated)
            }
        } else {
            captionOn = false
            chrome?.setCaption(nil, revealed: false, animated: false)
            chrome?.setRepost(nil, arguments: nil, animated: false)
        }

        self.syncChromeMusic(story)
    }

    private var firstPlayingState = true
    
    private func updateStoryState(_ state: StoryLayoutView.State) {
        guard let view = self.current, let entry = self.entry else {
            return
        }
        
        switch state {
        case .playing:
            self.syncChromeProgress(view, entry: entry)
            if firstPlayingState {
                self.arguments?.markAsRead(entry.peer.id, entry.item.storyItem.id)
            }
            firstPlayingState = false
        case .finished:
            self.arguments?.nextStory()
        default:
            self.syncChromeProgress(view, entry: entry)
        }
    }

    private func syncChromeProgress(_ view: StoryLayoutView, entry: StoryContentContextState.FocusedSlice) {
        let playback: StoryChromeProgress.Playback
        switch view.state {
        case let .playing(status):
            playback = .playing(timestamp: status.timestamp, generation: status.generationTimestamp, rate: status.baseRate, seek: status.seekId)
        case .stream:
            playback = .stream
        default:
            playback = .position(view.state.status?.timestamp)
        }
        self.chrome?.progress.apply(index: entry.item.dayCounters?.position ?? entry.item.position ?? 0, seekable: view is StoryVideoView, duration: view.duration, playback: playback)
    }
    
    var contentSize: NSSize {
        return self.container.frame.size
    }
    var contentRect: CGRect {
        let maxSize = NSMakeSize(frame.width - 100, frame.height - 110)
        let aspect = StoryLayoutView.size.aspectFitted(maxSize)
        return CGRect(origin: CGPoint(x: floorToScreenPixels(backingScaleFactor, (frame.width - aspect.width) / 2), y: 20), size: NSMakeSize(aspect.width, frame.height))
    }
    var storyRect: CGRect {
        if let current = self.current {
            return NSMakeRect(contentRect.minX, 20, current.frame.width, current.frame.height)
        }
        return self.container.frame
    }
    
    
    func previous() -> UpdateIndexResult {
        guard let entry = self.entry else {
            return .invoked
        }
        if entry.previousItemId != nil {
            return .invoked
        } else {
            return .moveBack
        }
    }
    
    func next() -> UpdateIndexResult {
        guard let entry = self.entry else {
            return .invoked
        }
        if entry.nextItemId != nil {
            return .invoked
        } else {
            return .moveNext
        }
    }
    
    func restart() {
        self.current?.restart()
//        self.select(at: 0)
    }
    
    func play() {
        self.current?.play()
    }
    func pause() {
        self.current?.pause()
    }
    
    func showVoiceError() {
        if let control = self.inputView?.actionAnchor, let peer = self.story?.peer?._asPeer() {
            tooltip(for: control, text: L.chat.sendVoicePrivacyError(peer.compactDisplayTitle), makePlainText: {
                LoomPlainTooltip.make(text: $0, maxWidth: $1, filtersColorGlyphs: true)
            })
        }
    }
    
    func showShareError() {
        if let control = self.inputView?.actionAnchor {
            tooltip(for: control, text: L.story.listViewCannotBeShared, makePlainText: {
                LoomPlainTooltip.make(text: $0, maxWidth: $1, filtersColorGlyphs: true)
            })
        }
    }
    
    deinit {
        self.disposable.dispose()
        magnifyDispsosable.dispose()
        presentationDisposable.dispose()
        //self.current?.disappear()
    }
}

extension StoryListView {
    enum TranslateDirection {
        case left
        case right
    }
    
    
    func initAnimateTranslate(previous: StoryListView, direction: TranslateDirection) {
        
        
        let animateContainer = LayerBackedView()
        animateContainer.frame = container.frame
        animateContainer.layer?.masksToBounds = false

        addSubview(animateContainer, positioned: .above, relativeTo: container)

        let view1 = LayerBackedView()
        view1.layer?.isDoubleSided = false
        view1.layer?.masksToBounds = false
        previous.container.frame = animateContainer.bounds
        view1.addSubview(previous.container)

        let view2 = LayerBackedView()
        view2.layer?.isDoubleSided = false
        view2.layer?.masksToBounds = false
        self.container.frame = animateContainer.bounds
        view2.addSubview(self.container)

        view1.frame = animateContainer.bounds
        view2.frame = animateContainer.bounds
        animateContainer.addSubview(view1)
        animateContainer.addSubview(view2)


        animateContainer._anchorPoint = NSMakePoint(0.5, 0.5)
        view1._anchorPoint = NSMakePoint(1.0, 1.0)
        view2._anchorPoint = NSMakePoint(1.0, 1.0)

        var view2Transform:CATransform3D = CATransform3DMakeTranslation(0.0, 0.0, 0.0)
        switch direction {
        case .right:
            view2Transform = CATransform3DTranslate(view2Transform, -view2.bounds.size.width, 0, 0);
            view2Transform = CATransform3DRotate(view2Transform, CGFloat(-(Double.pi/2)), 0, 1, 0);
        case .left:
            view2Transform = CATransform3DRotate(view2Transform, CGFloat(Double.pi/2), 0, 1, 0);
            view2Transform = CATransform3DTranslate(view2Transform, view2.bounds.size.width, 0, 0);
        }

        view2._transformation = view2Transform

        var sublayerTransform:CATransform3D = CATransform3DIdentity
        sublayerTransform.m34 = CGFloat(1.0 / (-3500))
        animateContainer._sublayerTransform = sublayerTransform
        
        self.transition = .init(direction: direction, animateContainer: animateContainer, view1: view1, view2: view2, previous: previous)

    }
    
    func translate(progress: CGFloat, finish: Bool, cancel: Bool = false, completion:@escaping(Bool, StoryListView)->Void) {
            
        guard let transition = self.transition else {
            return
        }
        
        
        let animateContainer = transition.animateContainer
        let view1 = transition.view1
        let view2 = transition.view2
        let previous = transition.previous
        
        if finish {
            self.transition = nil
        }
        
        let completed: (Bool)->Void = { [weak self, weak previous, weak animateContainer, weak view1, weak view2] completed in
            
            view1?.removeFromSuperview()
            view2?.removeFromSuperview()
            
            if let previous = previous {
                if cancel {
                    previous.addSubview(previous.container)
                    previous.updateLayout(size: previous.frame.size, transition: .immediate)
                } else {
                    previous.removeFromSuperview()
                }
            }
            
            
            animateContainer?.removeFromSuperview()
            if !cancel {
                if let container = self?.container {
                    self?.addSubview(container, positioned: .below, relativeTo: nil)
                }
            }
            
            if let `self` = self {
                self.updateLayout(size: self.frame.size, transition: .immediate)
            }
            if let previous = previous {
                completion(!cancel, previous)
            }
            
        }
        
        if finish, progress != 1 {
            
            let duration = 0.25
            
            let rotation:CABasicAnimation
            let translation:CABasicAnimation
            let translationZ:CABasicAnimation

            let group:CAAnimationGroup = CAAnimationGroup()
            group.duration = duration
            group.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            
            if !cancel {
                switch transition.direction {
                case .right:
                    let toValue:Float = Float(animateContainer.bounds.size.width / 2)
                    translation = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
                    translation.toValue = NSNumber(value: toValue)
                    
                    rotation = CABasicAnimation(keyPath: "sublayerTransform.rotation.y")
                    rotation.toValue = NSNumber(value: (Double.pi/2))
                    
                    translationZ = CABasicAnimation(keyPath: "sublayerTransform.translation.z")
                    translationZ.toValue = NSNumber(value: -toValue)
                case .left:
                    let toValue:Float = Float(animateContainer.bounds.size.width / 2)
                    translation = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
                    translation.toValue = NSNumber(value: -toValue)
                    
                    rotation = CABasicAnimation(keyPath: "sublayerTransform.rotation.y")
                    rotation.toValue = NSNumber(value: -(Double.pi/2))
                    
                    translationZ = CABasicAnimation(keyPath: "sublayerTransform.translation.z")
                    translationZ.toValue = NSNumber(value: -toValue)
                }
                view2._change(opacity: 1, duration: duration, timingFunction: .easeOut)
                view1._change(opacity: 0, duration: duration, timingFunction: .easeOut)
            } else {
                translation = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
                translation.toValue = NSNumber(value: 0)
                
                rotation = CABasicAnimation(keyPath: "sublayerTransform.rotation.y")
                rotation.toValue = NSNumber(value: 0)
                
                translationZ = CABasicAnimation(keyPath: "sublayerTransform.translation.z")
                translationZ.toValue = NSNumber(value: 0)
                
                view2._change(opacity: 0, duration: duration, timingFunction: .easeOut)
                view1._change(opacity: 1, duration: duration, timingFunction: .easeOut)

            }
            
            group.animations = [rotation, translation, translationZ]
            group.fillMode = .forwards
            group.isRemovedOnCompletion = false
            
            group.completion = completed
            
            animateContainer.layer?.add(group, forKey: "translate")
        } else {
            switch transition.direction {
            case .right:
                let toValue:CGFloat = CGFloat(animateContainer.bounds.size.width / 2)
                animateContainer.layer?.setValue(NSNumber(value: toValue * progress), forKeyPath: "sublayerTransform.translation.x")
                animateContainer.layer?.setValue(NSNumber(value: (Double.pi/2) * progress), forKeyPath: "sublayerTransform.rotation.y")
                animateContainer.layer?.setValue(NSNumber(value: -toValue * progress), forKeyPath: "sublayerTransform.translation.z")
                animateContainer._sublayerTransform = animateContainer.layer?.sublayerTransform
            case .left:
                let toValue:CGFloat = CGFloat(animateContainer.bounds.size.width / 2)
                animateContainer.layer?.setValue(NSNumber(value: -toValue * progress), forKeyPath: "sublayerTransform.translation.x")
                animateContainer.layer?.setValue(NSNumber(value: -(Double.pi/2) * progress), forKeyPath: "sublayerTransform.rotation.y")
                animateContainer.layer?.setValue(NSNumber(value: -toValue * progress), forKeyPath: "sublayerTransform.translation.z")
                animateContainer._sublayerTransform = animateContainer.layer?.sublayerTransform
            }
            view2.layer?.opacity = Float(1 * progress)
            view1.layer?.opacity = Float(1 - progress)

            if progress == 1, finish {
                completed(true)
            }
        }
    }
    
    var hasInput: Bool {
        return self.textView != nil
    }

}

func playStoryReaction(_ reaction: StoryReactionAction, context: any AccountContextProtocol, in view: NSView) -> Void {
         
        let size = NSMakeSize(view.frame.width * 3.0, view.frame.height * 3.0)
        
         var effectFileId: Int64?
         var effectFile: TelegramMediaFile?
         switch reaction.item {
         case let .custom(fileId, file):
             effectFileId = fileId
             effectFile = file
         case let .builtin(string):
             let reaction = context.reactions.available?.reactions.first(where: { $0.value.string.withoutColorizer == string.withoutColorizer })
             effectFile = reaction?.aroundAnimation?._parse()
         case .stars:
             break
         }
         
                
         let play:(NSView)->Void = { [weak view] container in
             guard let view = view else {
                 return
             }
             if let effectFileId = effectFileId {
                 let player = CustomReactionEffectView(frame: NSMakeSize(size.width * 2, size.height * 2).bounds, context: context, fileId: effectFileId, file: effectFile)
                 player.isEventLess = true
                 player.triggerOnFinish = { [weak player] in
                     player?.removeFromSuperview()
                 }
                 let rect = player.frame.size.centered(around: NSMakePoint(view.frame.midX, view.frame.midY))
                 player.frame = rect
                 container.addSubview(player)
                 
             } else if let effectFile = effectFile {
                 let player = InlineStickerView(account: context.account, file: effectFile, size: size, playPolicy: .playCount(1), controlContent: false)
                 player.isEventLess = true
                 player.animateLayer.isPlayable = true
                 let rect = player.frame.size.centered(around: NSMakePoint(view.frame.midX, view.frame.midY))

                 player.frame = rect
                 
                 container.addSubview(player)
                 player.animateLayer.triggerOnState = (.finished, { [weak player] state in
                     player?.removeFromSuperview()
                 })
             }
         }
         
         let completed: (Bool)->Void = { [weak view]  _ in
             DispatchQueue.main.async {
                 if let container = view?.superview {
                     play(container)
                 }
             }
         }
        completed(true)
}
