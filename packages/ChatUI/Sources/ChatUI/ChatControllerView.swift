import DocumentXPC
import Cocoa
import ImageDecodeXPC
import HostedRows
import TGUIKit
import ColorPalette
import TelegramCore
import CalendarUtils
import Postbox
import SwiftSignalKit
import LoomCore
import LoomUI
import InAppSettings
import ObjcUtils
import ThemeSettings
import DustLayer
import TelegramMedia
import FoundationUtils
import AlertsUI
import BoostUI
import CaptureExclusion
import ChatHistoryModel
import ChatModeTypes
import FilePanels
import InputDataUI
import InputTextView
import InstantPageUI
import LocalAnimations
import Localization
import MediaRecorderUI
import MessageTextUtils
import MessageUtils
import PremiumUI
import ShortPeerRow
import StarsUI
import SystemPermissions
import TelegramCallsCore
import TelegramContext
import Reactions
import TelegramLinks
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils
import Strings
import InputView
import HTMLBubbles
import AppAnalytics
import HiddenChats
import AudioPlayerCore
import OnDeviceSpeech

extension ChatControllerView {
    func placeSubview(_ view: NSView, in slot: ChatScreenSlot, positioned place: NSWindow.OrderingMode? = nil, relativeTo other: NSView? = nil) {
        if let screenHost {
            screenHost.add(view, to: slot, positioned: place ?? .above, relativeTo: other)
        } else if let place {
            addSubview(view, positioned: place, relativeTo: other)
        } else {
            addSubview(view)
        }
    }

    func screenFrames(navInputHeight: CGFloat?, headerHeight: CGFloat? = nil) -> ChatScreenLoomLayout.Frames? {
        guard screenHost != nil, let screenLayout else { return nil }
        let inputHeight = inputView.height(for: frame.width)
        let windowSize = window?.frame.size ?? frame.size
        let input = ChatScreenLoomLayout.Input(
            width: frame.width,
            height: frame.height,
            tolerance: header.state.toleranceHeight,
            inputHeight: inputHeight,
            themeSelector: themeSelectorView != nil,
            overflow: navigationOverflow,
            barHeight: ChatHeaderBubblesView.totalHeight,
            headerHeight: headerHeight ?? self.headerHeight,
            inset: currentHeaderInset,
            windowHeight: windowSize.height,
            shadowX: -frame.minX,
            shadowWidth: (superview?.frame.width).map { max($0, frame.width) } ?? frame.width,
            selection: selectionColumnInset,
            navInputHeight: navInputHeight ?? max(50, inputHeight),
            scrollerHidden: scroller.controlIsHidden,
            scrollerBadge: scroller.hasBadge,
            mentions: .init(on: mentions != nil, badge: mentions?.hasBadge ?? false),
            reactions: .init(on: reactions != nil, badge: reactions?.hasBadge ?? false),
            pollVotes: .init(on: pollVotes != nil, badge: pollVotes?.hasBadge ?? false),
            progress: state == .progress,
            progressDx: screenProgressDx
        )
        return screenLayout.frames(input)
    }

    func pushScreenChrome(_ frames: ChatScreenLoomLayout.Frames, transition: ContainedViewLayoutTransition) {
        guard let chrome = screenHost?.chrome else { return }
        let resolved = chatInputResolvedTheme(chatTheme)
        let entries: [(ChatScreenChromeHost.Button, ChatNavigationScroller?, ChatNavigationScroller.Source, NSRect?)] = [
            (.scroller, scroller.controlIsHidden ? nil : scroller, .scroller, frames.scroller),
            (.mentions, mentions, .mentions, frames.mentions),
            (.reactions, reactions, .reactions, frames.reactions),
            (.pollVotes, pollVotes, .pollVotes, frames.pollVotes),
        ]
        var buttons: [ChatScreenChromeHost.NavButton] = []
        for (id, button, source, rect) in entries {
            guard let button, let rect else { continue }
            buttons.append(.init(id: id, frame: rect, icon: source.image(resolved), active: source.active(resolved), count: screenNavCounts[id] ?? 0, label: button.accessibilityDefaultLabel ?? "", value: (button.accessibilityValue() as? String) ?? "", appearsWithFade: id == .scroller ? screenScrollerFadesIn : true))
        }
        var progress: ChatScreenChromeHost.Progress?
        if state == .progress, let rect = frames.progress {
            let blur = resolved.shouldBlurService && !TelegramUtilsHooks.shared.isLite(.blur)
            progress = .init(frame: rect, blur: blur, fill: blur ? .clear : resolved.chatServiceItemColor, tint: blur ? resolved.blurServiceColor : .clear, color: resolved.chatServiceItemTextColor)
        }
        chrome.update(nav: buttons, progress: progress, motion: .init(transition))
    }

    func pushScreenOverlays(_ transition: ContainedViewLayoutTransition) {
        guard let screenOverlays, let chrome = screenHost?.chrome else { return }
        chrome.update(overlays: screenOverlays, motion: .init(transition))
    }

    func syncScreenChrome(transition: ContainedViewLayoutTransition) {
        guard let frames = screenFrames(navInputHeight: inputView.frame.height) else { return }
        pushScreenChrome(frames, transition: transition)
        syncScreenInputGlass(transition: transition)
    }

    func syncScreenInputGlass(transition: ContainedViewLayoutTransition) {
        guard let document = inputView.document, !document.rendersOwnGlass else { return }
        pushScreenInputGlass(document.inputGlassSlots(), fallback: .init(transition))
    }

    func pushScreenInputGlass(_ slots: [ChatInputDocumentGlassSlot], fallback: ChatScreenChromeHost.Motion) {
        guard let chrome = screenHost?.chrome, let document = inputView.document, !document.rendersOwnGlass else { return }
        guard showsInput, !inputView.isHidden, inputView.superview != nil else {
            chrome.update(inputGlass: [], motion: fallback)
            return
        }
        let origin = chrome.view.convert(NSPoint(x: 0, y: inputView.bounds.height), from: inputView)
        let moving = ChatInputDocumentGeometry.motion(of: inputView, upTo: self).map { ChatScreenChromeHost.Motion(duration: $0.duration, curve: $0.curve) } ?? fallback
        let tint = document.glassTint
        let members: [ChatScreenChromeHost.InputMember] = slots.filter(\.visible).map { slot in
            let own = ChatScreenChromeHost.Motion(duration: slot.motion.duration, curve: slot.motion.curve)
            return ChatScreenChromeHost.InputMember(id: slot.id, frame: slot.frame.offsetBy(dx: origin.x, dy: origin.y), radius: slot.radius, tint: slot.tint.map(ChatInputRootGlassLoomHost.tintValue) ?? tint, usesDefaultTint: slot.usesDefaultTint, motion: own.isAnimated ? own : moving, transition: slot.transition, fadesOut: slot.exitFade != nil)
        }
        chrome.update(inputGlass: members, motion: moving)
    }

    func pressScreenNav(_ button: ChatScreenChromeHost.Button, event: ControlEvent) {
        switch button {
        case .scroller:
            scroller.send(event: event)
        case .mentions:
            mentions?.send(event: event)
        case .reactions:
            reactions?.send(event: event)
        case .pollVotes:
            pollVotes?.send(event: event)
        }
    }

    public var historyCount: Int {
        history.count
    }

    public var historyView: NSView {
        history.view
    }

    var historyItems: [HostedRowItem] {
        var result: [HostedRowItem] = []
        history.enumerateItems(with: { item in
            result.append(item)
            return true
        })
        return result
    }

    public func historyVisibleItems() -> [HostedRowItem] {
        var result: [HostedRowItem] = []
        history.enumerateVisibleItems(with: { item in
            result.append(item)
            return true
        })
        return result
    }

    public func historyVisibleMessageIds() -> [MessageId] {
        historyVisibleItems().flatMap { ($0 as? any ChatHistoryMessageRow)?.messages.map(\.id) ?? [] }
    }

    public func historyVisibleReactionPicker() -> Signal<Window?, NoError>? {
        for item in historyVisibleItems().reversed() {
            guard let row = item as? any ChatHistoryMessageRow, row.message?.id.namespace == Namespaces.Message.Cloud, row.canReact else { continue }
            return row.historyRowActions.menuAdditionView()
        }
        return nil
    }

    public func historyScrollWheel(with event: NSEvent) {
        history.historyScrollWheel(with: event)
    }

    var scroll: ScrollPosition {
        return self.history.scrollPosition().current
    }

    static func showsInput(in mode: ChatMode) -> Bool {
        return mode != .preview
    }

    func bottomInset(forInputHeight inputHeight: CGFloat) -> CGFloat {
        return ChatHistoryBottomRowItem.bottomInset(showsInput: showsInput, inputOverlayHeight: max(0, inputHeight - ChatInputView.inputBottomInset) + actionChipsHeight)
    }

    var actionChipsHeight: CGFloat {
        return actionChipsView != nil || actionChipsLoom != nil ? ChatActionChipsView.height + ChatActionChipsView.gap : 0
    }

    func setActionChips(_ chips: [ChatCustomActionChip]) {
        if inputView.document != nil, setActionChipsLoom(chips, context: chatInteraction.interactionContext) { return }
        let had = actionChipsView != nil
        if chips.isEmpty {
            if let view = actionChipsView {
                performSubviewRemoval(view, animated: true)
                actionChipsView = nil
            }
        } else {
            let view: ChatActionChipsView
            let isNew = actionChipsView == nil
            if let current = actionChipsView {
                view = current
            } else {
                view = ChatActionChipsView(frame: actionChipsFrame)
                view.context = chatInteraction.interactionContext
                view.launch = { [weak self] source in
                    self?.launchChipFlight?(source)
                }
                placeSubview(view, in: .input, positioned: .below, relativeTo: inputView)
                actionChipsView = view
            }
            view.update(chips, animated: !isNew)
            if isNew {
                view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            }
        }
        if had != (actionChipsView != nil) {
            inputChanged(height: inputView.height(for: frame.width), animated: true)
        }
    }

    var actionChipsFrame: NSRect {
        let textContainer = inputView.textFieldContainer.convert(inputView.textFieldContainer.bounds, to: self)
        return NSMakeRect(textContainer.minX, textContainer.minY - ChatActionChipsView.height - ChatActionChipsView.gap, textContainer.width, ChatActionChipsView.height)
    }

    func updateCopyProtection(_ enabled: Bool) {
        guard isCopyProtectionEnabled != enabled else { return }
        isCopyProtectionEnabled = enabled
        CaptureProtectedMask.update(on: history.view, enabled: enabled)
        CaptureProtectedMask.update(on: floatingPhotosView, enabled: enabled)
        header.updateCopyProtection(enabled)
    }

    var headerState: ChatHeaderState {
        return header.state
    }

    func edgeEffectColor() -> NSColor {
        let mode = self.backgroundMode ?? self.chatTheme?.controllerBackgroundMode ?? theme.controllerBackgroundMode
        if let cached = cachedEdgeColor, let cachedMode = cachedEdgeColorMode, cachedMode == mode {
            return cached
        }
        let color = ChatControllerView.computeEdgeColor(for: mode, theme: self.chatTheme ?? theme)
        cachedEdgeColor = color
        cachedEdgeColorMode = mode
        return color
    }

    static func averageColor(_ colors: [NSColor]) -> NSColor {
        guard !colors.isEmpty else { return .clear }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        for c in colors {
            var cr: CGFloat = 0, cg: CGFloat = 0, cb: CGFloat = 0, ca: CGFloat = 0
            (c.usingColorSpace(.deviceRGB) ?? c).getRed(&cr, green: &cg, blue: &cb, alpha: &ca)
            r += cr; g += cg; b += cb; a += ca
        }
        let n = CGFloat(colors.count)
        return NSColor(deviceRed: r / n, green: g / n, blue: b / n, alpha: a / n)
    }

    static func sampleAverageColor(from image: NSImage) -> NSColor? {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        let bitmapInfo = CGImageAlphaInfo.premultipliedLast.rawValue
        var pixel: [UInt8] = [0, 0, 0, 0]
        guard let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: colorSpace, bitmapInfo: bitmapInfo) else {
            return nil
        }
        context.interpolationQuality = .medium
        context.draw(cgImage, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let r = CGFloat(pixel[0]) / 255.0
        let g = CGFloat(pixel[1]) / 255.0
        let b = CGFloat(pixel[2]) / 255.0
        let a = CGFloat(pixel[3]) / 255.0
        return NSColor(deviceRed: r, green: g, blue: b, alpha: max(a, 1.0))
    }

    func updateBackground(_ mode: TableBackgroundMode, navigationView: NSView?, isStandalone: Bool) {
        self.navigationView = navigationView
        if self.backgroundMode != mode {
            self.cachedEdgeColor = nil
            self.cachedEdgeColorMode = nil
            self.needsLayout = true
        }
        self.backgroundMode = mode

        if let screenHost {
            screenHost.updateWallpaper(mode)
            return
        }
        if backgroundView == nil {
            let bgView = BackgroundView(frame: bounds)
            bgView.useSharedAnimationPhase = false
            addSubview(bgView, positioned: .below, relativeTo: self.subviews.first)
            self.backgroundView = bgView
        }
        backgroundView?.backgroundMode = mode
    }

    func showChatThemeSelector(_ view: NSView, animated: Bool) {
        self.themeSelectorView?.removeFromSuperview()
        self.themeSelectorView = view
        placeSubview(view, in: .overlay)
        updateFrame(self.frame, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        self.inputHeightChanged?(view.frame.height)
    }

    func hideChatThemeSelector(animated: Bool) {
        if let view = self.themeSelectorView {
            self.themeSelectorView = nil
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            self.updateFrame(self.frame, transition: transition)
            self.inputHeightChanged?(inputView.height(for: frame.width))
            if animated {
                transition.updateFrame(view: view, frame: CGRect(origin: CGPoint(x: 0, y: frame.maxY), size: view.frame.size), completion: { [weak view] _ in
                    view?.removeFromSuperview()
                })
            } else {
                view.removeFromSuperview()
            }
        }
    }

    func updateScroller(_ historyState: ChatHistoryState, onlyIfVisibilityChanged: Bool = false) {
        let prev = self.historyState
        self.historyState = historyState
        let isHidden = (history.documentOffset.y < 80 && historyState.isDownOfHistory) || history.isEmpty

        let visibilityChanged = scrollerTargetIsHidden != isHidden
        scrollerTargetIsHidden = isHidden
        if onlyIfVisibilityChanged && !visibilityChanged {
            return
        }

        if !isHidden {
            scroller.isHidden = false
        }
        
        let transition: ContainedViewLayoutTransition
        if prev == nil || (NSEvent.pressedMouseButtons & (1 << 0)) != 0 {
            transition = .immediate
        } else {
            transition = .animated(duration: 0.2, curve: .easeOut)
        }
        
        if visibilityChanged, !isHidden, screenHost != nil {
            screenScrollerFadesIn = transition.isAnimated && (scroller.layer?.opacity ?? 1) < 1
        }
        if visibilityChanged {
            scroller.change(opacity: isHidden ? 0 : 1, animated: transition.isAnimated) { [weak self] completed in
                if completed, let self = self, self.scrollerTargetIsHidden == isHidden {
                    self.scroller.isHidden = isHidden
                }
            }
        }
        

        transition.updateFrame(view: scroller, frame: scrollerRect)
        
        if let mentions = mentions {
            transition.updateFrame(view: mentions, frame: mentionsRect)
        }
        if let reactions = reactions {
            transition.updateFrame(view: reactions, frame: reactionsRect)
        }
        if let pollVotes = pollVotes {
            transition.updateFrame(view: pollVotes, frame: pollVotesRect)
        }
        inputView.updateFloatingColumnAnchor(floatingColumnAnchor, transition: transition)
        if screenHost != nil {
            syncScreenChrome(transition: transition)
        }
    }

    public func inputChanged(height: CGFloat, animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated && window != nil ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        updateInputLayout(height: height, transition: transition)
    }

    func updateInputLayout(height: CGFloat, transition: ContainedViewLayoutTransition) {
        if superview != nil {
            updateFrame(frame, transition: transition)
        }
        inputHeightChanged?(height)
    }

    var tableRect: NSRect {
        let tableHeight = frame.height - header.state.toleranceHeight
        let tableRect = NSMakeRect(0, header.state.toleranceHeight, frame.width, tableHeight)

        return tableRect
    }

    var headerHeight: CGFloat {
        return inlineHeaderFrame(for: frame.width) != nil ? 0 : header.state.height - (bubblesView.inlinePinnedMessageFrame(for: frame.width) == nil ? 0 : header.state.inlinePinnedHeight)
    }

    func inlineHeaderFrame(for width: CGFloat) -> NSRect? {
        guard !header.state.canDisplayPinnedInline, header.state.canDisplayInline, let frame = bubblesView.inlineHeaderFrame(for: width) else {
            return nil
        }
        if case .search = header.state.main, frame.width < ChatHeaderInlineLayout.minimumSearchAccessoryWidth {
            return nil
        }
        return frame
    }

    func openingHistoryLeadingEdge(of item: HostedRowItem) -> CGFloat {
        history.clipBounds.maxY - history.rectOf(item: item).maxY
    }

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

    func change(state:ChatControllerViewState, animated:Bool) {
        let state = chatInteraction.presentation.isNotAccessible ? .visible : state
        if state != self.state, screenHost != nil {
            self.state = state
            
            if state == .progress {
                screenProgressDx = monoforum_VerticalView.map { $0.frame.width / 2 } ?? 0
            }
            syncScreenChrome(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        } else if state != self.state {
            self.state = state

            switch state {
            case .progress:
                if progressView == nil {
                    self.progressView = ProgressIndicator(frame: NSMakeRect(0,0,30,30))
                    self.progressView?.innerInset = 6
                    progressView!.animates = true
                    addSubview(progressView!)
                    
                    var leftInset: CGFloat = 0
                    if let monoforum_VerticalView {
                        leftInset += monoforum_VerticalView.frame.width / 2
                    }
                    progressView!.frame = progressView!.centerFrame().offsetBy(dx: leftInset, dy: -inputView.frame.height/2)
                }
                let currentTheme = self.chatTheme ?? theme
                if currentTheme.shouldBlurService, !TelegramUtilsHooks.shared.isLite(.blur) {
                    progressView?.blurBackground = currentTheme.blurServiceColor
                    progressView?.backgroundColor = .clear
                } else {
                    progressView?.backgroundColor = currentTheme.chatServiceItemColor
                    progressView?.blurBackground = nil
                }
                progressView?.progressColor = currentTheme.chatServiceItemTextColor
                progressView?.layer?.cornerRadius = 15
            case .visible:
                if let view = progressView {
                    performSubviewRemoval(view, animated: animated)
                    progressView = nil
                }
            }
        }
        if chatInteraction.presentation.isNotAccessible {
            history.updateEmpties()
        }
    }

    func updateHeader(_ interfaceState:ChatPresentationInterfaceState, _ animated:Bool, _ animateOnlyHeader: Bool = false) {
        let animated = animated && window != nil

        var voiceChat: ChatActiveGroupCallInfo?
        if interfaceState.groupCall?.data?.groupCall == nil, interfaceState.threadInfo == nil, interfaceState.chatMode != .preview {
            if let data = interfaceState.groupCall?.data {
                if data.participantCount == 0 && interfaceState.groupCall?.activeCall.scheduleTimestamp == nil {
                    voiceChat = nil
                } else {
                    voiceChat = interfaceState.groupCall
                }
            } else {
                voiceChat = nil
            }
        } else {
            voiceChat = nil
        }

        let pinnedContentSettings = chatInteraction.interactionContext.contentSettings
        let pinnedValue: () -> ChatHeaderState.Value? = {
            guard let pinnedMessageId = interfaceState.pinnedMessageId, !interfaceState.interfaceState.dismissedPinnedMessageId.contains(pinnedMessageId.messageId), !interfaceState.hidePinnedMessage, interfaceState.chatMode != .pinned else {
                return nil
            }
            guard pinnedMessageId.message?.restrictedText(pinnedContentSettings) == nil else {
                return nil
            }
            let translation: ChatLiveTranslateContext.State.Result?
            if let translate = interfaceState.translateState, let message = pinnedMessageId.message {
                translation = translate.pinnedTranslationResult(for: message, accountPeerId: self.chatInteraction.interactionContext.peerId)
            } else {
                translation = nil
            }
            return .pinned(pinnedMessageId, translation, doNotChangeTable: interfaceState.chatLocation.threadId != nil)
        }

        var value:ChatHeaderState.Value
        if let settings = interfaceState.peerStatus?.peerStatusSettings, let stars = settings.paidMessageStars, let peer = interfaceState.peer {
            value = .removePaidMessages(peer, stars)
        } else if let removePaidMessageFeeData = interfaceState.removePaidMessageFeeData, let peer = interfaceState.peer {
            value = .removePaidMessages(peer, removePaidMessageFeeData.amount)
        } else if interfaceState.peer?.restrictionText(interfaceState.contentSettings) != nil {
            value = .none
        } else if interfaceState.chatMode != .preview, let threadData = interfaceState.threadInfo, threadData.isClosed, let peer = interfaceState.peer as? TelegramChannel, peer.adminRights != nil || peer.flags.contains(.isCreator) || threadData.isOwnedByMe {
            value = .restartTopic
        } else if interfaceState.managedBotNeedsPhoto {
            value = .setBotPhoto
        } else if let count = interfaceState.inviteRequestsPending, let inviteRequestsPendingPeers = interfaceState.inviteRequestsPendingPeers, !inviteRequestsPendingPeers.isEmpty, interfaceState.threadInfo == nil {
            value = .pendingRequests(Int(count), inviteRequestsPendingPeers)
        } else if interfaceState.reportMode != nil {
            value = .none
        } else if let initialAction = interfaceState.initialAction, case let .ad(kind) = initialAction {
            value = .promo(kind)
        } else if let peerStatus = interfaceState.peerStatus, let settings = peerStatus.peerStatusSettings, !settings.flags.isEmpty {
            
            if interfaceState.mainPeer?.isBot == true, settings.botInviterId != nil,
               settings.contains(.canReport) || (settings.contains(.canBlock) && interfaceState.isBlocked != true) {
                var actions = settings.flags.intersection(.suspiciousPeer)
                if interfaceState.isBlocked == true {
                    actions.remove(.canBlock)
                }
                value = .report(autoArchived: settings.contains(.autoArchived), status: nil, invitedBot: actions)
            } else if let requestChatTitle = settings.requestChatTitle, let date = settings.requestChatDate, let mainPeer = interfaceState.mainPeer {
                let text: String
                if settings.requestChatIsChannel == true {
                    text = L.chat.inviteRequestAdminChannel(mainPeer.displayTitle, requestChatTitle)
                } else {
                    text = L.chat.inviteRequestAdminGroup(mainPeer.displayTitle, requestChatTitle)
                }
                
                let formatter = DateSelectorUtil.chatFullDateFormatter
                
                let alertText = L.chat.inviteRequestInfo(requestChatTitle, formatter.string(from: Date(timeIntervalSince1970: TimeInterval(date))))
                value = .requestChat(text, alertText)
            } else if peerStatus.canAddContact && settings.contains(.canAddContact) {
                value = .addContact(block: settings.contains(.canReport) || settings.contains(.canBlock), autoArchived: settings.contains(.autoArchived))
            } else if settings.contains(.canReport) {
                value = .report(autoArchived: settings.contains(.autoArchived), status: nil)
            } else if settings.contains(.canShareContact) {
                value = .shareInfo
            } else {
                value = pinnedValue() ?? .none
            }
        } else {
            value = pinnedValue() ?? .none
        }
        var pinnedBesideSearch: ChatHeaderState.Value?
        if interfaceState.searchMode.inSearch, interfaceState.peer?.restrictionText(interfaceState.contentSettings) == nil, !value.isRemovePaidMessages {
            if case .pinned = value {
                pinnedBesideSearch = value
            }
            var tags: [EmojiTag]? = nil
            
            if let savedMessageTags = interfaceState.savedMessageTags {
                if interfaceState.accountPeer?.isPremium == false || !savedMessageTags.tags.isEmpty, chatInteraction.peerId == chatInteraction.interactionContext.peerId {
                    tags = []
                }
                for tag in savedMessageTags.tags {
                    switch tag.reaction {
                    case .builtin:
                        if let file = chatInteraction.interactionContext.reactions.available?.enabled.first(where: { $0.value == tag.reaction })?.activateAnimation._parse() {
                            tags?.append(.init(emoji: tag.reaction.string, tag: tag, file: file))
                        }
                    case let .custom(fileId):
                        if let file = savedMessageTags.files[fileId] {
                            tags?.append(.init(emoji: tag.reaction.string, tag: tag, file: file))
                        }
                    case .stars:
                        break
                    }
                }
            }
            
            let selected: EmojiTag?
            if let tag = interfaceState.searchMode.tag, case let .customTag(memoryBuffer, _) = tag {
                let tag = ReactionsMessageAttribute.reactionFromMessageTag(tag: memoryBuffer)
                selected = tags?.first(where: { $0.tag.reaction == tag })
            } else {
                selected = nil
            }
            
            value = .search(searchInteractions, interfaceState.searchMode.peer?._asPeer(), interfaceState.searchMode.query, tags, selected, interfaceState.chatLocation)
        }
        var translate: ChatPresentationInterfaceState.TranslateState?
        if interfaceState.peer?.restrictionText(interfaceState.contentSettings) == nil {
            if let translateState = interfaceState.translateState, translateState.canTranslate {
                if case .search = value {
                    translate = nil
                } else {
                    translate = translateState
                }
            } else {
                translate = nil
            }
        } else {
            translate = nil
        }

        let botAd: Message? = (interfaceState.historyCount ?? 0) >= 2 ? interfaceState.adMessage : nil
        
             
        let state: ChatHeaderState = .init(main: value, pinnedBesideSearch: pinnedBesideSearch, voiceChat: voiceChat, translate: translate, botManager: interfaceState.chatMode == .preview ? nil : interfaceState.connectedBot, botAd: botAd.flatMap { .init(message: $0, chatInteraction: chatInteraction) }, monoforumHorizontal: interfaceState.monoforumState == .horizontal ? monoforumHorizontalData : nil)

        let monoforumInset: CGFloat = interfaceState.monoforumState == .vertical && !forumSidebarMode ? 92 : 0
        state.measure(frame.width - monoforumInset - 24)

        header.updateState(state, animated: animated, for: screenHost?.headerSlot ?? self, inset: monoforumInset, relativeView: header.monoforumView, mergeGlassOnRemoval: bubblesView.displaysInlineHeader)

        bubblesView.hasInlinePinnedMessage = state.canDisplayPinnedInline
        updateHeaderInsets(width: frame.width, animated: animated)

        if superview != nil {
            updateFrame(frame, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        }
    }

    func setForumSidebarOpen(_ open: Bool) {
        guard forumSidebarOpen != open else { return }
        forumSidebarOpen = open
        onForumSidebarToggle?(open)
    }

    func updateMonoforumState(state: MonoforumUIState?, items: [MonoforumItem], threadId: Int64?, sidebarMode: Bool, animated: Bool) {
        if sidebarMode, state != nil {
            monoforum_VerticalView?.removeFromSuperview()
            monoforum_VerticalView = nil
            monoforumHorizontalData = nil
            forumSidebarMode = true
            bubblesView.forumSidebarHandler = { [weak self] in
                guard let self else { return }
                self.setForumSidebarOpen(!self.forumSidebarOpen)
            }
            bubblesView.showsForumSidebarButton = true
            updateFrame(frame, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
            return
        }
        bubblesView.showsForumSidebarButton = false
        bubblesView.forumSidebarHandler = nil
        forumSidebarMode = false
        setForumSidebarOpen(false)
        if let state {
            switch state {
            case .sidebar:
                monoforum_VerticalView?.removeFromSuperview()
                monoforum_VerticalView = nil
                monoforumHorizontalData = nil
            case .horizontal:
                if let view = monoforum_VerticalView {
                    performSubviewPosRemoval(view, pos: NSMakePoint(-view.frame.width, view.frame.minY), animated: animated)
                    self.monoforum_VerticalView = nil
                }
                self.monoforumHorizontalData = .init(items: items, selected: threadId)

            case .vertical:
                self.monoforumHorizontalData = nil

                let current: any ChatMonoforumColumn
                if let view = self.monoforum_VerticalView {
                    current = view
                } else {
                    let y = bubblesView.frame.maxY
                    let columnFrame = NSMakeRect(0, y, 80, tableRect.height - y)
                    if screenHost != nil, let loom = ChatScreenMonoforumView(frame: columnFrame, chatInteraction: chatInteraction) {
                        current = loom
                        placeSubview(current, in: .monoforum)
                    } else {
                        current = MonoforumVerticalView(frame: columnFrame)
                        placeSubview(current, in: .input, positioned: .below, relativeTo: inputView)
                    }
                    self.monoforum_VerticalView = current

                    if animated {
                        current.layer?.animateAlpha(from: 0.5, to: 1, duration: 0.2)
                        current.layer?.animatePosition(from: NSMakePoint(-current.frame.width, 0), to: .zero)
                    }
                }

                current.set(items: items, selected: threadId, chatInteraction: chatInteraction, animated: animated)
            }
        } else {
            if let view = monoforum_VerticalView {
                performSubviewPosRemoval(view, pos: NSMakePoint(-view.frame.width, 0), animated: animated)
                self.monoforum_VerticalView = nil
            }
            self.monoforumHorizontalData = nil
        }
        
        updateFrame(self.frame, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
    }

    var floatingColumnAnchor: NSPoint? {
        let entries: [(ChatNavigationScroller?, NSRect)] = [(scroller, scrollerRect), (mentions, mentionsRect), (reactions, reactionsRect), (pollVotes, pollVotesRect)]
        var top: CGFloat?
        for (button, rect) in entries {
            guard let button, !button.controlIsHidden else {
                continue
            }
            let diameter = button.glassSize?.height ?? rect.height
            let value = rect.minY + (rect.height - diameter) / 2 - (button.hasBadge ? floatingColumnBadgeOverhang : 0)
            top = min(top ?? value, value)
        }
        guard let top else {
            return nil
        }
        return self.convert(NSMakePoint(0, top), to: nil)
    }

    var selectionColumnInset: CGFloat {
        return chatInteraction.assistantLayout && chatInteraction.presentation.selectionState != nil ? 44 : 0
    }

    var scrollerRect: NSRect {
        return NSMakeRect(frame.width - scroller.frame.width - selectionColumnInset,  frame.height - inputView.frame.height - 6 - scroller.frame.height, scroller.frame.width, scroller.frame.height)
    }

    func updateFloatingColumn(transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: scroller, frame: scrollerRect)
        if let mentions = mentions {
            transition.updateFrame(view: mentions, frame: mentionsRect)
        }
        if let reactions = reactions {
            transition.updateFrame(view: reactions, frame: reactionsRect)
        }
        if let pollVotes = pollVotes {
            transition.updateFrame(view: pollVotes, frame: pollVotesRect)
        }
        inputView.updateFloatingColumnAnchor(floatingColumnAnchor, transition: transition)
        if screenHost != nil {
            syncScreenChrome(transition: transition)
        }
    }

    var mentionsRect: NSRect {
        if let _ = mentions {
            if scroller.controlIsHidden {
                return scrollerRect.offsetBy(dx: 0, dy: 0)
            } else {
                return scrollerRect.offsetBy(dx: 0, dy: scroller.hasBadge ? -56 : -50)
            }
        }
        return .zero
    }

    var reactionsRect: NSRect {
        if let _ = reactions {
            if let mentions = mentions {
                if scroller.controlIsHidden {
                    return mentionsRect.offsetBy(dx: 0, dy: 0)
                } else {
                    return mentionsRect.offsetBy(dx: 0, dy: mentions.hasBadge ? -56 : -50)
                }
            } else {
                if scroller.controlIsHidden {
                    return scrollerRect.offsetBy(dx: 0, dy: 0)
                } else {
                    return scrollerRect.offsetBy(dx: 0, dy: scroller.hasBadge ? -56 : -50)
                }
            }
        }
        return .zero
    }

    var pollVotesRect: NSRect {
        if let _ = pollVotes {
            if let reactions = reactions {
                return reactionsRect.offsetBy(dx: 0, dy: reactions.hasBadge ? -56 : -50)
            } else if let mentions = mentions {
                return mentionsRect.offsetBy(dx: 0, dy: mentions.hasBadge ? -56 : -50)
            } else {
                if scroller.controlIsHidden {
                    return scrollerRect.offsetBy(dx: 0, dy: 0)
                } else {
                    return scrollerRect.offsetBy(dx: 0, dy: scroller.hasBadge ? -56 : -50)
                }
            }
        }
        return .zero
    }

    func updateTextInputSuggestions(_ files: [TelegramMediaFile], range: NSRange, animated: Bool) {
        if !files.isEmpty {
            let current: InputSwapSuggestionsPanel
            let isNew: Bool
            if let view = self.textInputSuggestionsView {
                current = view
                isNew = false
            } else {
                current = InputSwapSuggestionsPanel(inputView: self.inputView.textView, textContent: self.inputView.textView.scrollView.contentView, relativeView: self, window: chatInteraction.interactionContext.window, context: chatInteraction.interactionContext, highlightRect: { [weak self] range, whole in
                    return self?.inputView.textView.highlight(for: range, whole: whole) ?? .zero
                })
                self.textInputSuggestionsView = current
                isNew = true
            }
            current.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let view = self.textInputSuggestionsView {
            view.close(animated: animated)
            self.textInputSuggestionsView = nil
        }
    }

    func updateMentionsCount(mentionsCount: Int32, reactionsCount: Int32, pollVotesCount: Int32, scrollerCount: Int32, animated: Bool) {
        if mentionsCount > 0 {
            if self.mentions == nil {
                self.mentions = ChatNavigationScroller(.mentions)
                if screenHost == nil, let created = self.mentions {
                    ChatNavigateLoom.attach(created, chatInteraction: chatInteraction)
                }
                self.mentions?.set(handler: { [weak self] _ in
                    self?.chatInteraction.mentionPressed()
                }, for: .Click)
                
                self.mentions?.set(handler: { [weak self] _ in
                    self?.chatInteraction.clearMentions()
                }, for: .LongMouseDown)
                
                if screenHost == nil, let mentions = self.mentions {
                    mentions.frame = mentionsRect
                    mentions.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    addSubview(mentions, positioned: .below, relativeTo: inputView)
                }             
            }
            self.mentions?.updateCount(mentionsCount)
        } else {
            if let mentions = self.mentions {
                self.mentions = nil
                if screenHost == nil {
                    performSubviewRemoval(mentions, animated: true, scale: true)
                }
            }
        }
        if reactionsCount > 0 {
            if self.reactions == nil {
                self.reactions = ChatNavigationScroller(.reactions)
                if screenHost == nil, let created = self.reactions {
                    ChatNavigateLoom.attach(created, chatInteraction: chatInteraction)
                }
                self.reactions?.set(handler: { [weak self] _ in
                    self?.chatInteraction.reactionPressed()
                }, for: .Click)
                
                self.reactions?.set(handler: { [weak self] _ in
                    self?.chatInteraction.clearReactions()
                }, for: .LongMouseDown)
                
                if screenHost == nil, let reactions = self.reactions {
                    reactions.frame = reactionsRect
                    reactions.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    addSubview(reactions, positioned: .below, relativeTo: inputView)
                }
            }
            self.reactions?.updateCount(reactionsCount)
        } else {
            if let reactions = self.reactions {
                self.reactions = nil
                if screenHost == nil {
                    performSubviewRemoval(reactions, animated: true, scale: true)
                }
            }
        }
        if pollVotesCount > 0 {
            if self.pollVotes == nil {
                self.pollVotes = ChatNavigationScroller(.pollVotes)
                if screenHost == nil, let created = self.pollVotes {
                    ChatNavigateLoom.attach(created, chatInteraction: chatInteraction)
                }
                self.pollVotes?.set(handler: { [weak self] _ in
                    self?.chatInteraction.reactionPressed()
                }, for: .Click)

                self.pollVotes?.set(handler: { [weak self] _ in
                    self?.chatInteraction.clearReactions()
                }, for: .LongMouseDown)

                if screenHost == nil, let pollVotes = self.pollVotes {
                    pollVotes.frame = reactionsRect
                    pollVotes.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    addSubview(pollVotes, positioned: .below, relativeTo: inputView)
                }
            }
            self.pollVotes?.updateCount(pollVotesCount)
        } else {
            if let pollVotes = self.pollVotes {
                self.pollVotes = nil
                if screenHost == nil {
                    performSubviewRemoval(pollVotes, animated: true, scale: true)
                }
            }
        }
        scroller.updateCount(scrollerCount)
        if screenHost != nil {
            screenNavCounts = [.scroller: scrollerCount, .mentions: mentionsCount, .reactions: reactionsCount, .pollVotes: pollVotesCount]
            syncScreenChrome(transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
        }
        needsLayout = true
    }

    func applySearchResponder() {
        header.applySearchResponder()
    }

    func forceCancelPendingStars() {
        if let screenOverlays {
            screenOverlays.removeStar(animated: true)
            return
        }
        if let starUndoView = self.starUndoView {
            performSubviewRemoval(starUndoView, animated: true)
            self.starUndoView = nil
        }
    }

    func updateStars(context: any AccountContextProtocol, count: Int32, messageId: MessageId) {
        if let screenOverlays {
            let animated = screenOverlays.updateStars(context: context, messageId: messageId, count: count, width: frame.width, y: ChatHeaderBubblesView.totalHeight + headerHeight + 10, complete: { [weak screenOverlays] in
                screenOverlays?.removeStar(animated: true)
            }, undo: {
                context.engine.messages.cancelPendingSendStarsReaction(id: messageId)
            })
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            pushScreenOverlays(transition)
            self.updateFrame(self.frame, transition: transition)
            return
        }
        let current: ChatStarReactionUndoView
        let animated: Bool
        if let view = self.starUndoView {
            current = view
            animated = true
        } else {
            current = ChatStarReactionUndoView(frame: .zero)
            placeSubview(current, in: .overlay)
            self.starUndoView = current
            animated = false
            
        }
        let size = current.update(context: context, messageId: messageId, count: count, animated: animated, complete: { [weak self] in
            if let starUndoView = self?.starUndoView {
                performSubviewRemoval(starUndoView, animated: true)
                self?.starUndoView = nil
            }
        }, undo: {
            context.engine.messages.cancelPendingSendStarsReaction(id: messageId)
        })
        
        let rect = self.frame.focusX(size, y: ChatHeaderBubblesView.totalHeight + headerHeight + 10)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        transition.updateFrame(view: current, frame: rect)

        if !animated {
            current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            current.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
        }

        self.updateFrame(self.frame, transition: transition)
    }

    func showVideoProccessingTooltip(context: any AccountContextProtocol, source: ChatVideoProcessingTooltip.Source, animated: Bool) {
        if let screenOverlays {
            let animated = screenOverlays.showVideo(context: context, source: source, width: frame.width, y: ChatHeaderBubblesView.totalHeight + headerHeight + 10, backingScale: backingScaleFactor, complete: { [weak screenOverlays] in
                screenOverlays?.removeVideo(animated: true)
            })
            let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
            pushScreenOverlays(transition)
            self.updateFrame(self.frame, transition: transition)
            return
        }
        let current: ChatVideoProcessingTooltip
        let animated: Bool
        if let view = self.videoProccesing {
            current = view
            animated = true
        } else {
            current = ChatVideoProcessingTooltip(frame: .zero)
            placeSubview(current, in: .overlay)
            self.videoProccesing = current
            animated = false
            
        }
        let size = current.update(context: context, source: source, animated: animated, complete: { [weak self] in
            if let videoProccesing = self?.videoProccesing {
                performSubviewRemoval(videoProccesing, animated: true)
                self?.videoProccesing = nil
            }
        })
        
        let rect = self.frame.focusX(size, y: ChatHeaderBubblesView.totalHeight + headerHeight + 10)
        let transition: ContainedViewLayoutTransition = animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate
        transition.updateFrame(view: current, frame: rect)
        
        if !animated {
            current.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            current.layer?.animateScaleSpring(from: 0.1, to: 1, duration: 0.2)
        }
        
        self.updateFrame(self.frame, transition: transition)

    }

    var toasterRect: NSRect {
        guard let view = toasterView else { return .zero }
        let maxWidth = max(80, frame.width - 24)
        let size = view.contentSize(maxWidth: maxWidth)
        let y = ChatHeaderBubblesView.totalHeight + headerHeight
        return frame.focusX(size, y: y)
    }

    func showToaster(text: NSAttributedString, action: (() -> Void)? = nil, timeout: Double, animated: Bool) {
        if let screenOverlays {
            screenOverlays.showToast(text: text, action: action, timeout: timeout, width: frame.width, y: ChatHeaderBubblesView.totalHeight + headerHeight + 8, animated: animated)
            return
        }
        // Tear down any in-flight toaster before installing the new one —
        // `dismissImmediately` only kills the timer, so we also have to
        // remove the view from the hierarchy or it sticks around forever.
        if let existing = self.toasterView {
            self.toasterView = nil
            existing.dismissImmediately()
            performSubviewRemoval(existing, animated: true)
        }

        let view = ChatToasterView(frame: .zero)
        let maxWidth = max(80, frame.width - 24)
        view.update(text: text, maxWidth: maxWidth)
        let size = view.contentSize(maxWidth: maxWidth)
        let y = ChatHeaderBubblesView.totalHeight + headerHeight + 8
        view.frame = frame.focusX(size, y: y)
        self.toasterView = view

        if let action {
            view.set(handler: { [weak self] _ in
                action()
                self?.removeToaster(animated: true)
            }, for: .Click)
        }

        placeSubview(view, in: .overlay, positioned: .above, relativeTo: bubblesView)

        if animated {
            view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
            view.layer?.animateScaleSpring(from: 0.5, to: 1, duration: 0.3)
            view.layer?.animatePosition(from: NSMakePoint(view.frame.minX, view.frame.minY - 12), to: view.frame.origin, duration: 0.25, timingFunction: .spring)
        }

        view.scheduleAutoDismiss(after: timeout) { [weak self] in
            self?.removeToaster(animated: true)
        }
    }

    func showToaster(text: String, action: (() -> Void)? = nil, timeout: Double, animated: Bool) {
        let attributed = NSAttributedString.initialize(string: text, color: presentation.colors.text, font: .normal(.text))
        showToaster(text: attributed, action: action, timeout: timeout, animated: animated)
    }

    func removeToaster(animated: Bool) {
        if let screenOverlays {
            screenOverlays.removeToast(animated: animated)
            return
        }
        guard let view = self.toasterView else { return }
        self.toasterView = nil
        view.dismissImmediately()
        performSubviewRemoval(view, animated: animated)
        if animated {
            view.layer?.animatePosition(from: view.frame.origin, to: NSMakePoint(view.frame.minX, view.frame.minY - 12), duration: 0.2, removeOnCompletion: false)
        }
    }

}

extension ChatControllerView {
    func showDictationEnhance(_ view: ChatDictationEnhanceView) {
        if let current = dictationEnhanceView {
            current.removeFromSuperview()
        }
        dictationEnhanceView = view
        view.updateLocalizationAndTheme(theme: chatTheme ?? theme)
        placeSubview(view, in: .input, positioned: .above, relativeTo: inputView)
        layoutDictationEnhance(transition: .immediate)
        view.animateIn()
    }

    func hideDictationEnhance(_ view: ChatDictationEnhanceView, animated: Bool) {
        if dictationEnhanceView === view {
            dictationEnhanceView = nil
        }
        guard view.superview != nil else { return }
        performSubviewRemoval(view, animated: animated && window != nil, scale: true)
    }

    func layoutDictationEnhance(transition: ContainedViewLayoutTransition) {
        guard let view = dictationEnhanceView else { return }
        let field = inputView.transcriptionFrame(in: self)
        let size = view.frame.size
        let anchor = view.anchor?(self) ?? field.midX
        let x = max(field.minX + 6, min(anchor - size.width / 2, field.maxX - size.width - 6))
        let y = field.minY - size.height - 8
        transition.updateFrame(view: view, frame: NSMakeRect(floorToScreenPixels(backingScaleFactor, x), floorToScreenPixels(backingScaleFactor, y), size.width, size.height))
    }
}

extension ChatControllerView: ChatVoiceTranscriptionHost {
    func animateTranscriptionButton(from origin: ChatDictationButtonOrigin) {
        inputView.sendButton.animateDictationTransition(from: origin)
    }

    func updateTranscriptionLevel(_ level: CGFloat) {
        inputView.sendButton.updateDictationLevel(level)
    }

    var transcriptionTextView: NSTextView {
        return inputView.textView.inputView
    }

    func showTranscriptionView(_ view: ChatVoiceTranscriptionView) {
        hideTranscriptionView(animated: false)
        inputView.setTranscribing(true)
        transcriptionView = view
        view.updateLocalizationAndTheme(theme: chatTheme ?? theme)
        if inputView.document != nil, showTranscriptionLoom(view, context: chatInteraction.interactionContext) { return }
        placeSubview(view, in: .input, positioned: .above, relativeTo: inputView)
        view.frame = inputView.transcriptionFrame(in: self)
        view.updateLayout(size: view.frame.size, transition: .immediate)
    }

    func hideTranscriptionView(animated: Bool) {
        guard transcriptionView != nil || transcriptionLoom != nil else { return }
        let view = transcriptionView
        transcriptionView = nil
        inputView.setTranscribing(false, animated: animated && window != nil)
        if let loom = transcriptionLoom { transcriptionLoom = nil; loom.hide(animated: animated && window != nil); return }
        guard let view else { return }
        if animated, window != nil {
            view.animateOut(completion: { [weak view] in view?.removeFromSuperview() })
        } else {
            view.removeFromSuperview()
        }
    }
}

public class ChatControllerView : View, ChatInputDelegate {

    let history: ChatHistoryViewport
    private(set) var loomHistoryList: ChatLoomHistoryListHost?
    private(set) var screenHost: ChatScreenLoomHost?
    var screenLayout: ChatScreenLoomLayout?
    var screenNavCounts: [ChatScreenChromeHost.Button: Int32] = [:]
    var screenProgressDx: CGFloat = 0
    var screenOverlays: ChatScreenOverlays?
    var screenScrollerFadesIn = false
    private var screenEdges: [ChatScreenEdge] = []
    private var edgesSelecting: Bool?

    public override func addSubview(_ view: NSView, positioned place: NSWindow.OrderingMode, relativeTo otherView: NSView?) {
        if let screenHost, let otherView, let slot = otherView.superview as? ChatScreenSlotView, slot.isDescendant(of: screenHost.view) {
            if view.superview !== slot {
                slot.addSubview(view, positioned: place, relativeTo: otherView)
            }
            return
        }
        super.addSubview(view, positioned: place, relativeTo: otherView)
    }

    var readingSurface: ChatReadingSurface? {
        loomHistoryList.map { ChatLoomReadingSurface(host: $0) }
    }

    var didLeaveWindow: (() -> Void)?

    private var accessibleSubviews: [NSView] {
        if let screenHost {
            let hidden: [NSView] = loomHistoryList.map { [$0.list.view, $0.stickyHeaders.container] } ?? []
            let slotted = screenHost.accessibleSubviews.filter { view in !hidden.contains { $0 === view } }
            return slotted + subviews.filter { $0 !== screenHost.view }
        }
        guard let loomHistoryList else {
            return subviews
        }
        let hidden: [NSView] = [loomHistoryList.list.view, loomHistoryList.stickyHeaders.container]
        return subviews.filter { view in !hidden.contains { $0 === view } }
    }

    public override func accessibilityChildren() -> [Any]? {
        let subviews = self.accessibleSubviews
        guard TGUIKitAccessibility.isEnabled, let index = subviews.firstIndex(where: { $0 === bubblesView }) else {
            if TGUIKitAccessibility.isEnabled, loomHistoryList != nil || screenHost != nil {
                return NSAccessibility.unignoredChildren(from: subviews)
            }
            return super.accessibilityChildren()
        }
        let header = subviews[index...].filter { $0 === bubblesView || $0.frame.midY < frame.height / 2 }
        let rest = subviews.filter { view in !header.contains { $0 === view } }
        let headerElements = NSAccessibility.unignoredChildren(from: header)
        guard let window = bubblesView.window, !bubblesView.isHidden else {
            return headerElements + NSAccessibility.unignoredChildren(from: rest)
        }
        let row = window.convertToScreen(bubblesView.convert(bubblesView.bounds, to: nil))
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
    
    
    var starUndoView: ChatStarReactionUndoView?
    
    var videoProccesing: ChatVideoProcessingTooltip?

    
    weak var navigationView: NSView?
    
    public let inputView:ChatInputView
    let showsInput: Bool

    var actionChipsView: ChatActionChipsView?
    var actionChipsLoom: ChatActionChipsLoom?
    var launchChipFlight: ((ChatTextSendFlightSource) -> Void)?

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            didLeaveWindow?()
        }
    }

    private func updateEmptyObstruction(transition: ContainedViewLayoutTransition) {
        guard let row = history.emptyItem, let item = row as? ChatHistoryEmptyPeerRow else { return }
        let obstruction = actionChipsView != nil ? max(0, history.frame.maxY - actionChipsFrame.minY) : (actionChipsLoom?.obstruction(tableMaxY: history.frame.maxY, in: self) ?? 0)
        guard item.bottomObstruction != obstruction else {
            return
        }
        item.bottomObstruction = obstruction
        if let list = loomHistoryList?.list, let key = list.drawnKey(for: row) { list.republishDrawn(keys: [key]) }
        if let view = history.viewNecessary(at: -1000) {
            view.updateLayout(size: view.frame.size, transition: transition)
        }
    }

    let inputContextHelper:InputContextHelper
    let bubblesView: ChatHeaderBubblesView
    var state:ChatControllerViewState = .visible
    var searchInteractions:ChatSearchInteractions!
    let scroller:ChatNavigationScroller
    var mentions:ChatNavigationScroller?
    var reactions:ChatNavigationScroller?
    var pollVotes:ChatNavigationScroller?
    var progressView:ProgressIndicator?
    let header:ChatHeaderController
    var historyState:ChatHistoryState?
    var scrollerTargetIsHidden: Bool?
    let chatInteraction: ChatInteraction
    
    
    var monoforum_VerticalView: (any ChatMonoforumColumn)?
    var monoforumHorizontalData: ChatHeaderState.MonoforumData?
    var forumSidebarOpen = false {
        didSet {
            bubblesView.isForumSidebarOpen = forumSidebarOpen
        }
    }
    var forumSidebarMode = false
    var onForumSidebarToggle: ((Bool) -> Void)?

    var inputHeightChanged: ((CGFloat) -> Void)? = nil
    var transcriptionView: ChatVoiceTranscriptionView?
    var transcriptionLoom: ChatVoiceTranscriptionLoom?
    var dictationEnhanceLoom: ChatDictationEnhanceLoom?
    var dictationEnhanceView: ChatDictationEnhanceView?
    var chatTheme: TelegramPresentationTheme? {
        didSet {
            if chatTheme != oldValue {
                updateLocalizationAndTheme(theme: chatTheme ?? theme)
            }
        }
    }
    
    var themeSelectorView: NSView?
    
    let floatingPhotosView: FlippableView = FlippableView()
    var isCopyProtectionEnabled = false

    private let gradientMaskView = BackgroundGradientView(frame: NSZeroRect)
    private let inputShadowView = EdgeEffectView()
    private let bubbleShadowView = EdgeEffectView()

    struct EdgeBlur: OptionSet {
        let rawValue: Int
        static let top = EdgeBlur(rawValue: 1 << 0)
        static let bottom = EdgeBlur(rawValue: 1 << 1)
    }

    static let edgeBlur: EdgeBlur = [.top]

    var toasterView: ChatToasterView?

    var gradientContainerSize: (() -> NSSize)?

    var onBoundsChange: (() -> Void)?
    var onContentInsetsChange: (() -> Void)?

    #if DEBUG
    private(set) var debugFollowedClipY: CGFloat?
    #endif

    private func followGradientsToScroll() {
        onBoundsChange?()
        var clip = history.clipBounds
        if loomHistoryList != nil {
            clip.origin = history.documentOffset
        }
        #if DEBUG
        debugFollowedClipY = clip.minY
        #endif
        _ = gradientContainerSize?()
    }
    
    var backgroundMode: TableBackgroundMode?
    var backgroundView: BackgroundView?
    var cachedEdgeColor: NSColor?
    var cachedEdgeColorMode: TableBackgroundMode?

    static func computeEdgeColor(for mode: TableBackgroundMode, theme: TelegramPresentationTheme) -> NSColor {
        
       
        
        switch mode {
        case .plain:
            return theme.colors.chatBackground
        case let .color(color):
            return color
        case let .gradient(colors, _):
            if colors.isEmpty {
                return theme.colors.chatBackground
            }
            return averageColor(colors)
        case let .background(image, _, colors, _, _):
            if let colors, !colors.isEmpty {
                if theme.colors.isDark {
                    return NSColor(0x000000)
                }
                return averageColor(colors.map { $0.withAlphaComponent(1.0) })
            }
            if let sampled = sampleAverageColor(from: image) {
                return sampled
            }
            return theme.colors.chatBackground
        case let .tiled(image):
            if let sampled = sampleAverageColor(from: image) {
                return sampled
            }
            return theme.colors.chatBackground
        }
    }

    
    
    func findItem(by messageId: MessageId) -> HostedRowItem? {
        var found: HostedRowItem? = nil
        self.history.enumerateVisibleItems(with: { item in
            if let item = item as? ChatHistoryMessageRow, item.message?.id == messageId {
                found = item
                return false
            } else {
                return true
            }
        })
        return found
    }
    
    public required init(frame frameRect: NSRect, chatInteraction:ChatInteraction) {
        self.chatInteraction = chatInteraction
        header = ChatHeaderController(chatInteraction)


        scroller = ChatNavigationScroller(.scroller)
        inputContextHelper = InputContextHelper(chatInteraction: chatInteraction)
        let historyFrame = NSMakeRect(0,0,frameRect.width,frameRect.height - 50)
        let loomHost: ChatLoomHistoryListHost?
        do {
            let model = ChatLoomHistoryModel()
            model.container.frame = historyFrame
            #if DEBUG || LOOM_BENCH
            let drawnLab = ChatLoomHistoryListHost.drawnLabOptions(for: chatInteraction)
            loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                               bubbleShape: drawnLab?.shape ?? .direct, textOffset: ChatLoomHistoryListHost.textOffset(for: chatInteraction),
                                               drawnOptions: drawnLab?.rows ?? .init(showsHostedBackdrops: true))
            #else
            loomHost = ChatLoomHistoryListHost(model: model, context: chatInteraction.interactionContext,
                                               bubbleShape: .direct, drawnOptions: .init(showsHostedBackdrops: true))
            #endif
        }
        guard let loomHost else { fatalError("chat history host did not open") }
        history = loomHost.model
        loomHistoryList = loomHost

        bubblesView = ChatHeaderBubblesView(frame: NSMakeRect(0, 0, frameRect.width, ChatHeaderBubblesView.totalHeight), chatInteraction: chatInteraction)

        inputView = ChatInputView(frame: NSMakeRect(0,history.frame.maxY, frameRect.width,50), chatInteraction: chatInteraction)
        showsInput = ChatControllerView.showsInput(in: chatInteraction.mode)
        //inputView.autoresizingMask = [.width]
        super.init(frame: frameRect)
        
        if ChatScreenLoom.isEnabled, let layout = ChatScreenLoomLayout(), let host = ChatScreenLoomHost(context: chatInteraction.interactionContext, frame: frameRect, chatTheme: theme), host.chrome != nil {
            screenHost = host
            screenLayout = layout
            addSubview(host.view)
            host.chrome?.onTap = { [weak self] button in
                self?.pressScreenNav(button, event: .Click)
            }
            host.chrome?.onLongPress = { [weak self] button in
                self?.pressScreenNav(button, event: .LongMouseDown)
            }
            let overlays = ChatScreenOverlays()
            overlays.push = { [weak self] transition in
                self?.pushScreenOverlays(transition)
            }
            overlays.register = { [weak host] name, control in
                host?.chrome?.register(name, control: control)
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
        }

        placeSubview(history.view, in: .history)
        placeSubview(floatingPhotosView, in: .history)
        
        floatingPhotosView.flip = true
        floatingPhotosView.isEventLess = true
        loomHistoryList?.floatingAvatars.pinnedContainer = floatingPhotosView
        
//        floatingPhotosView.backgroundColor = .random
        
        inputShadowView.isEventLess = true
        bubbleShadowView.isEventLess = true
        if screenHost == nil {
            addSubview(inputShadowView)
            addSubview(bubbleShadowView)
        }

        placeSubview(inputView, in: .input)
        placeSubview(bubblesView, in: .header)
        inputView.isHidden = !showsInput
        inputShadowView.isHidden = !showsInput
        header.glassStack = bubblesView.hasGlassStack ? bubblesView : nil
        bubblesView.updateHeaderLayout = { [weak self] transition in
            guard let self else { return }
            self.updateFrame(self.frame, inset: self.currentHeaderInset, transition: transition)
        }
        inputView.delegate = self
        self.autoresizesSubviews = false
        history.view.autoresizingMask = []
        scroller.set(handler:{ [weak chatInteraction] control in
            chatInteraction?.scrollToLatest(false)
        }, for: .Click)
        scroller.forceHide()
        if screenHost == nil {
            ChatNavigateLoom.attach(scroller, chatInteraction: chatInteraction)
        }
        
        if screenHost == nil {
            addSubview(scroller, positioned: .below, relativeTo: inputView)
        }
        
        let context = chatInteraction.interactionContext
        

        searchInteractions = ChatSearchInteractions(jump: { [weak chatInteraction] message in
            chatInteraction?.focusMessageId(nil, .init(messageId: message.id, string: nil), .center(id: 0, innerId: nil, animated: false, focus: .init(focus: true), inset: 0))
        }, results: { [weak chatInteraction] query in
            chatInteraction?.modalSearch(query)
        }, calendarAction: { [weak chatInteraction] date in
            chatInteraction?.jumpToDate(date)
        }, cancel: { [weak chatInteraction] in
            chatInteraction?.update({$0.updatedSearchMode(.init(inSearch: false))})
        }, searchRequest: { [weak chatInteraction] query, fromId, state, tags in
            guard let chatInteraction = chatInteraction else {
                return .never()
            }
            let location: SearchMessagesLocation
            switch chatInteraction.chatLocation {
            case let .peer(peerId):
                location = .peer(peerId: peerId, fromId: fromId, tags: chatInteraction.mode.tagMask, reactions: tags.map { $0.tag.reaction }, threadId: chatInteraction.chatLocation.threadId, minDate: nil, maxDate: nil)
            case let .thread(data):
                location = .peer(peerId: data.peerId, fromId: fromId, tags: nil, reactions: tags.map { $0.tag.reaction }, threadId: data.threadId, minDate: nil, maxDate: nil)
            }
            let floor = chatInteraction.hiddenChatsFloor
            let hiddenChatsContext = HiddenChatsContext.context(for: context.account)
            return context.engine.messages.searchMessages(location: location, query: query, state: state) |> map { result in
                let messages = result.0.messages.filter({ !($0.extendedMedia is TelegramMediaAction) && (floor == nil || hiddenChatsContext.isVisibleWithoutHistory($0, floor: floor!)) })
                return (messages, result.1, floor == nil ? result.0.totalCount : Int32(messages.count))
            }
        })
        
        
        self.layer?.masksToBounds = false

        if let loomHistoryList {
            loomHistoryList.setStickClasses(primary: ChatLoomHistoryDateItem.self, secondary: ChatLoomHistoryTopicItem.self)
            loomHistoryList.list.stickRowsStartHidden = true
            loomHistoryList.model.onScroll = { [weak self] in
                self?.followGradientsToScroll()
            }
            loomHistoryList.model.onItems = { [weak self] _ in
                self?.followGradientsToScroll()
            }
        }

        history.addScroll(listener: TableScrollListener(dispatchWhenVisibleRangeUpdated: false, { [weak self] _ in
            guard let self = self else { return }
            if let state = self.historyState {
                self.updateScroller(state, onlyIfVisibilityChanged: true)
            }
        }))

    }
        

    

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
    
    public required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
    
    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)

        if self.inLiveResize {
            return
        }

    }

    public override func viewDidEndLiveResize() {
        super.viewDidEndLiveResize()
    }

    
    public override func layout() {
        super.layout()
        updateFrame(frame, inset: currentHeaderInset, transition: .immediate)
    }

    var previousHeaderInsets: (stick: CGFloat, content: CGFloat)?

    private struct OpeningHistoryAnchor {
        let id: AnyHashable
        var offsetBelowInset: CGFloat
        var clip: NSRect
        var leadingEdge: CGFloat
    }

    private var openingHistoryAnchor: OpeningHistoryAnchor?

    private func heldOpeningHistoryAnchor() -> OpeningHistoryAnchor? {
        guard let anchor = openingHistoryAnchor else { return nil }
        let clip = history.clipBounds
        let resizedWithoutScrolling = clip.size != anchor.clip.size && abs(clip.minY - anchor.clip.minY) <= 0.5
        guard !history.liveScrolling, !history.isAnimateScrolling,
              let item = history.item(stableId: anchor.id),
              resizedWithoutScrolling || abs(openingHistoryLeadingEdge(of: item) - anchor.leadingEdge) <= 0.5 else {
            openingHistoryAnchor = nil
            return nil
        }
        return anchor
    }

    private func alignOpeningHistoryAnchor(_ anchor: OpeningHistoryAnchor?) {
        guard var anchor, let item = history.item(stableId: anchor.id) else { return }
        openingHistoryAnchor = nil
        let clip = history.clipBounds
        let insets = history.contentInsets
        let offset = insets.top + anchor.offsetBelowInset
        var target = clip
        target.origin.y = history.rectOf(item: item).maxY - clip.height + offset
        if let model = history as? ChatLoomHistoryModel {
            target.origin.y = model.constrain(target.minY)
        }
        if abs(target.minY - clip.minY) > 0.5 {
            history.setClipOrigin(target.origin, cancel: false)
        }
        anchor.clip = history.clipBounds
        anchor.leadingEdge = openingHistoryLeadingEdge(of: item)
        openingHistoryAnchor = anchor
    }

    func mergeOpeningHistory(_ transition: ChatHistoryTransition, position: ChatHistoryOpeningPosition, appearAnimated: Bool) {
        if let model = history as? ChatLoomHistoryModel, model.positionEngine != nil {
            openingHistoryAnchor = nil
            switch position {
            case let .initial(id, restoredOffset):
                model.mergeOpening(transition, appearAnimated: appearAnimated, id: id, offset: restoredOffset ?? model.contentInsets.top)
            case .remainder:
                model.mergeOpening(transition, appearAnimated: appearAnimated, id: 0, offset: 0, remainder: true)
            }
            return
        }
        let anchor: OpeningHistoryAnchor?
        switch position {
        case let .initial(id, restoredOffset):
            let inset = history.contentInsets.top
            anchor = OpeningHistoryAnchor(id: id, offsetBelowInset: restoredOffset.map { $0 - inset } ?? 0, clip: .zero, leadingEdge: 0)
        case .remainder:
            anchor = heldOpeningHistoryAnchor()
        }
        if var anchor, let model = history as? ChatLoomHistoryModel {
            let offset = model.contentInsets.top + anchor.offsetBelowInset
            model.mergeOpening(transition, appearAnimated: appearAnimated, id: anchor.id, offset: offset)
            guard let item = model.item(stableId: anchor.id) else { return }
            anchor.clip = model.clipBounds
            anchor.leadingEdge = anchor.clip.maxY - model.rectOf(item: item).maxY
            openingHistoryAnchor = anchor
        } else {
            history.merge(with: transition, appearAnimated: appearAnimated)
            alignOpeningHistoryAnchor(anchor)
        }
    }

    func clearOpeningHistoryAnchor() {
        openingHistoryAnchor = nil
    }

    func updateHeaderInsets(width: CGFloat, animated: Bool) {
        let height = inlineHeaderFrame(for: width) != nil ? 0 : header.state.height - (bubblesView.inlinePinnedMessageFrame(for: width) == nil ? 0 : header.state.inlinePinnedHeight)
        let bubbleHeight = ChatHeaderBubblesView.totalHeight
        let stick = bubbleHeight + height - header.state.toleranceHeight + (height > 0 ? 10 : 0)
        let content = bubbleHeight + ((chatInteraction.presentation.historyCount ?? 0) > 0 ? height : 0)
        guard previousHeaderInsets?.stick != stick || previousHeaderInsets?.content != content else {
            return
        }
        previousHeaderInsets = (stick, content)
        history.updateStickInset(stick, animated: animated)
        if history.contentInsets.top != content {
            var anchor = heldOpeningHistoryAnchor()
            anchor?.offsetBelowInset -= content - history.contentInsets.top
            history.contentInsets = .init(top: content)
            alignOpeningHistoryAnchor(anchor)
        }
        onContentInsetsChange?()
    }

    var currentHeaderInset: CGFloat = 0

    var navigationOverflow: CGFloat = 0
    private var hasLayout: Bool = false
    private var appliedHeight: CGFloat?

    func applyFrame(_ frame: NSRect, inset: CGFloat, transition: ContainedViewLayoutTransition) {
        let openingAnchor = heldOpeningHistoryAnchor()
        let transition: ContainedViewLayoutTransition = hasLayout ? transition : .immediate
        let previousHeight = appliedHeight
        appliedHeight = frame.height
        hasLayout = true
        currentHeaderInset = inset

        
        let wFrame = window?.frame.size.bounds ?? frame.size.bounds

        let headerInset: NSPoint = NSMakePoint(0, 0)
        

        let bubbleBarHeight: CGFloat = ChatHeaderBubblesView.totalHeight

        bubblesView.hasInlinePinnedMessage = header.state.canDisplayPinnedInline
        let inlinePinnedFrame = bubblesView.inlinePinnedMessageFrame(for: frame.width)
        let inlineFrame = inlineHeaderFrame(for: frame.width)
        let headerHeight = inlineFrame != nil ? 0 : header.state.height - (inlinePinnedFrame == nil ? 0 : header.state.inlinePinnedHeight)
        bubblesView.displaysInlineHeader = inlineFrame != nil
        bubblesView.extendedContentHeight = headerHeight
        bubblesView.compactTitle = headerHeight == 0
        if screenHost != nil {
            screenProgressDx = 0
        }
        let screen = screenFrames(navInputHeight: nil, headerHeight: headerHeight)
        if let screen, let screenHost {
            screenHost.update(screen: NSRect(origin: .zero, size: frame.size), wallpaper: screen.wallpaper, transition: transition)
            screenHost.chrome?.layout(size: frame.size)
        }
        let bubblesFrame = NSMakeRect(headerInset.x, navigationOverflow, frame.width - headerInset.x, bubbleBarHeight)
        transition.updateFrame(view: bubblesView, frame: bubblesFrame)
        bubblesView.updateLayout(size: bubblesFrame.size, transition: transition)

        let edgeBg = edgeEffectColor()
        let bubbleShadowExtra: CGFloat = 24
        let bubbleShadowTopExtend: CGFloat = max(100, inset)
        let bubbleShadowBottom = navigationOverflow + bubbleBarHeight + headerHeight + bubbleShadowExtra
        let shadowX: CGFloat = -self.frame.minX
        let shadowWidth: CGFloat = (superview?.frame.width).map { max($0, self.frame.width) } ?? self.frame.width
        let bubbleShadowRect = screen?.edgeTop ?? NSMakeRect(shadowX, -bubbleShadowTopExtend, shadowWidth, bubbleShadowBottom + bubbleShadowTopExtend)
        let listTopInset = navigationOverflow + bubbleBarHeight + headerHeight
        let bubbleBlur = EdgeEffectView.Blur(rect: screen?.edgeTopBlur ?? NSMakeRect(shadowX, bubbleShadowRect.minY, shadowWidth, listTopInset + 10 - bubbleShadowRect.minY), edgeSize: 80)
        if screenHost != nil {
            screenEdges = [.make(id: "top", color: edgeBg, alpha: 0.6, edge: .bottom, edgeSize: min(60, bubbleShadowRect.height), rect: bubbleShadowRect, blur: ChatControllerView.edgeBlur.contains(.top) && System.blurEnabled ? bubbleBlur : nil, horizontalFade: 0)]
        } else {
            transition.updateFrame(view: bubbleShadowView, frame: bubbleShadowRect)
            bubbleShadowView.update(color: edgeBg, blur: ChatControllerView.edgeBlur.contains(.top) && System.blurEnabled ? bubbleBlur : nil, alpha: 0.6, edge: .bottom, edgeSize: min(60, bubbleShadowRect.height), rect: bubbleShadowRect, transition: transition)
        }


        if header.currentView != nil || header.hasDocumentContent {
            let headerEdge: CGFloat = 12
            var inset: CGFloat = 0
            if let monoforum_VerticalView {
                inset += 12 + monoforum_VerticalView.frame.width
            }
            
            let headerFrame = inlineFrame?.offsetBy(dx: headerInset.x, dy: navigationOverflow) ?? NSMakeRect(inset + headerEdge, bubblesView.frame.maxY, frame.width - inset - headerEdge * 2, headerHeight)
            header.measure(headerFrame.width)

            let headerTransition: ContainedViewLayoutTransition = header.hasLayout ? transition : .immediate
            if let currentView = header.currentView {
                headerTransition.updateFrame(view: currentView, frame: headerFrame)
            }
            header.updateLayout(size: headerFrame.size, containerFrame: headerFrame, inlinePinnedFrame: inlinePinnedFrame.map { $0.offsetBy(dx: 0, dy: navigationOverflow) }, transition: headerTransition)
        }
        
        updateHeaderInsets(width: frame.width, animated: transition.isAnimated)

        let inputHeight = inputView.height(for: frame.width)

        let historyRect = screen?.history ?? tableRect
        if historyRect != history.frame {
            let currentAnchor = openingAnchor == nil ? nil : heldOpeningHistoryAnchor()
            let contentTopBefore = loomHistoryList?.surfaceContentTop
            transition.updateFrame(view: history.view, frame: historyRect)
            if let previousHeight, previousHeight != frame.height, case let .animated(duration, curve) = transition,
               let list = loomHistoryList, let contentTopBefore, let contentTopAfter = list.surfaceContentTop {
                let shift = contentTopBefore - contentTopAfter
                list.slideContent(by: shift, duration: duration, curve: curve)
                ChatLoomHistoryListHost.slide(floatingPhotosView, by: shift, duration: duration, curve: curve)
            }
            if let currentAnchor {
                if history.clipBounds.size != currentAnchor.clip.size {
                    alignOpeningHistoryAnchor(currentAnchor)
                }
            }
        }

        let inputY: CGFloat = themeSelectorView != nil ? frame.height : history.frame.maxY - inputHeight

        let inputRect = screen?.input ?? NSMakeRect(0, inputY, frame.width, max(50, inputHeight))
        transition.updateFrame(view: inputView, frame: inputRect)
        inputView.updateLayout(size: inputRect.size, transition: transition)

        if let view = inputContextHelper.accessoryView {
            let gap: CGFloat = 10
            let textContainer = inputView.textFieldContainer.convert(inputView.textFieldContainer.bounds, to: self)
            transition.updateFrame(view: view, frame: NSMakeRect(textContainer.minX, textContainer.minY - view.frame.height - gap, textContainer.width, view.frame.height))
        }

        let scrollInset = inputHeight - 24 + actionChipsHeight
        history.scrollerInsets = NSEdgeInsets(bottom: scrollInset)
        if let view = actionChipsView {
            transition.updateFrame(view: view, frame: actionChipsFrame)
        }
        layoutActionChipsLoom(transition: transition)
        updateEmptyObstruction(transition: transition)

        layoutTranscriptionLoom(transition: transition)
        if let view = transcriptionView, transcriptionLoom == nil {
            let rect = inputView.transcriptionFrame(in: self)
            transition.updateFrame(view: view, frame: rect)
            view.updateLayout(size: rect.size, transition: transition)
        }
        layoutDictationEnhance(transition: transition)

        
        let inputShadowExtra: CGFloat = 24
        let inputShadowMinY = max(0, inputView.frame.minY - inputShadowExtra)
        let inputShadowHeight: CGFloat = max(wFrame.height + 200, 600)
        let inputShadowRect = screen?.edgeBottom ?? NSMakeRect(shadowX, inputShadowMinY, shadowWidth, inputShadowHeight)

        if screenHost == nil {
            transition.updateFrame(view: inputShadowView, frame: inputShadowRect)
        }
        let inputShadowHorizontalFade: CGFloat = inputShadowRect.width > 0 ? min(0.5, 60 / inputShadowRect.width) : 0
        let inputPillTop = inputRect.maxY - inputHeight
        let inputBlurBottom = max(frame.height, inputPillTop)
        let inputBlurHeight = max(60, inputBlurBottom - (inputPillTop + 4))
        let inputBlur = EdgeEffectView.Blur(rect: screen?.edgeBottomBlur ?? NSMakeRect(shadowX, inputBlurBottom - inputBlurHeight, shadowWidth, inputBlurHeight), edgeSize: 60)
        if let chrome = screenHost?.chrome {
            if showsInput {
                screenEdges.append(.make(id: "bottom", color: edgeBg, alpha: 0.6, edge: .top, edgeSize: 60, rect: inputShadowRect, blur: ChatControllerView.edgeBlur.contains(.bottom) ? inputBlur : nil, horizontalFade: inputShadowHorizontalFade))
            }
            let selecting = chatInteraction.presentation.state == .selecting
            let barChanged = edgesSelecting != nil && edgesSelecting != selecting
            edgesSelecting = selecting
            chrome.update(edges: screenEdges, motion: barChanged ? .immediate : .init(transition))
        } else {
            inputShadowView.update(color: edgeBg, blur: ChatControllerView.edgeBlur.contains(.bottom) ? inputBlur : nil, alpha: 0.6, edge: .top, edgeSize: 60, rect: inputShadowRect, transition: transition, horizontalFade: inputShadowHorizontalFade)
        }
        

        if let backgroundView = backgroundView {
            transition.updateFrame(view: backgroundView, frame: NSMakeRect(shadowX, -(wFrame.height - frame.height), shadowWidth, wFrame.height))
        }
        transition.updateFrame(view: gradientMaskView, frame: history.frame)
        
        if let progressView = progressView {
            transition.updateFrame(view: progressView, frame: progressView.centerFrame().offsetBy(dx: headerInset.x != 0 ? headerInset.x / 2 : 0, dy: -inputView.frame.height/2))
        }
        transition.updateFrame(view: scroller, frame: scrollerRect)
        
        if let mentions = mentions {
            transition.updateFrame(view: mentions, frame: mentionsRect)
        }
        if let reactions = reactions {
            transition.updateFrame(view: reactions, frame: reactionsRect)
        }
        if let pollVotes = pollVotes {
            transition.updateFrame(view: pollVotes, frame: pollVotesRect)
        }
        inputView.updateFloatingColumnAnchor(floatingColumnAnchor, transition: transition)
        transition.updateFrame(view: floatingPhotosView, frame: history.frame)
        if isCopyProtectionEnabled {
            CaptureProtectedMask.update(on: history.view, enabled: true)
            CaptureProtectedMask.update(on: floatingPhotosView, enabled: true)
        }

        if let toasterView = self.toasterView {
            transition.updateFrame(view: toasterView, frame: toasterRect)
        }
        if let screenOverlays {
            let toastMoved = screenOverlays.layoutToast(width: frame.width, y: ChatHeaderBubblesView.totalHeight + headerHeight)
            let starMoved = screenOverlays.layoutStar(width: frame.width, y: navigationOverflow + bubbleBarHeight + headerHeight + 10)
            let videoMoved = screenOverlays.layoutVideo(width: frame.width, y: navigationOverflow + bubbleBarHeight + headerHeight + 10)
            if toastMoved || starMoved || videoMoved {
                pushScreenOverlays(transition)
            }
        }

        

        if let themeSelectorView = self.themeSelectorView {
            transition.updateFrame(view: themeSelectorView, frame: NSMakeRect(0, frame.height - themeSelectorView.frame.height, frame.width, themeSelectorView.frame.height))
        }
        
        if let starUndoView {
            transition.updateFrame(view: starUndoView, frame: starUndoView.centerFrameX(y: navigationOverflow + bubbleBarHeight + headerHeight + 10))
        }

        if let videoProccesing {
            transition.updateFrame(view: videoProccesing, frame: videoProccesing.centerFrameX(y: navigationOverflow + bubbleBarHeight + headerHeight + 10))
        }
        
        if let monoforum_VerticalView {
            let vTop = bubblesView.frame.maxY
            let vBottom = inputView.frame.minY - 10
            let vHeight = max(0, vBottom - vTop)
            transition.updateFrame(view: monoforum_VerticalView, frame: NSMakeRect(12, vTop, monoforum_VerticalView.frame.width, vHeight))
            monoforum_VerticalView.updateLayout(size: monoforum_VerticalView.frame.size, transition: transition)
        }
        
        if let screen {
            pushScreenChrome(screen, transition: transition)
        }

        self.textInputSuggestionsView?.updateRect(transition: transition)
        //self.chatInteraction.updateFrame(frame, transition)
    }

    public override var responder: NSResponder? {
        return inputView.responder
    }
    
    let floatingColumnBadgeOverhang: CGFloat = 6

    
    
    public override func updateLocalizationAndTheme(theme: PresentationTheme) {

        super.updateLocalizationAndTheme(theme: theme)
        
        let chatTheme = self.chatTheme ?? theme as! TelegramPresentationTheme
        transcriptionView?.updateLocalizationAndTheme(theme: chatTheme)
        dictationEnhanceView?.updateLocalizationAndTheme(theme: chatTheme)
        
        if chatTheme.shouldBlurService, !TelegramUtilsHooks.shared.isLite(.blur) {
            progressView?.blurBackground = chatTheme.blurServiceColor
            progressView?.backgroundColor = .clear
        } else {
            progressView?.backgroundColor = chatTheme.chatServiceItemColor
            progressView?.blurBackground = nil
        }
        progressView?.progressColor = chatTheme.chatServiceItemTextColor
        scroller.updateLocalizationAndTheme(theme: chatTheme)
        header.updateLocalizationAndTheme(theme: chatTheme)
        loomHistoryList?.list.updateTheme(chatTheme)
        loomHistoryList?.stickyHeaders.updateColors()

        bubblesView.updateLocalizationAndTheme(theme: chatTheme)
        bubblesView.updatePresentation(chatInteraction.presentation, force: true)
        if let screenHost {
            screenHost.updateTheme(chatTheme)
            syncScreenChrome(transition: .immediate)
        }
    }



}
