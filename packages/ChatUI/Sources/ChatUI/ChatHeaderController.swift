import Cocoa
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Translate
import Postbox
import Localization
import AlertsUI
import AvatarUI
import ChatHistoryModel
import InAppSettings
import LocalAnimations
import InputDataUI
import TelegramContext
import TelegramTheme
import TelegramUtils
import Strings
import MessageUtils
import InlineStickerLayer
import CaptureExclusion



protocol ChatHeaderProtocol {
    func update(with state: ChatHeaderState, animated: Bool)
    func remove(animated: Bool)
    
    func measure(_ width: CGFloat)
    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition)
}

struct EmojiTag : Equatable {
    let emoji: String
    let tag: SavedMessageTags.Tag
    let file: TelegramMediaFile
}


struct ChatHeaderState : Identifiable, Equatable {
    enum Value : Equatable {
        case none
        case search(ChatSearchInteractions, Peer?, String?, [EmojiTag]?, EmojiTag?, ChatLocation)
        case addContact(block: Bool, autoArchived: Bool)
        case requestChat(String, String)
        case shareInfo
        case pinned(ChatPinnedMessage, ChatLiveTranslateContext.State.Result?, doNotChangeTable: Bool)
        case report(autoArchived: Bool, status: PeerEmojiStatus?, invitedBot: PeerStatusSettings.Flags = [])
        case promo(EngineChatList.AdditionalItem.PromoInfo.Content)
        case pendingRequests(Int, [PeerInvitationImportersState.Importer])
        case restartTopic
        case removePaidMessages(Peer, StarsAmount)
        case setBotPhoto
        
        static func ==(lhs:Value, rhs: Value) -> Bool {
            switch lhs {
            case let .pinned(pinnedId, translate, value):
                if case .pinned(pinnedId, translate, value) = rhs {
                    return true
                } else {
                    return false
                }
            case let .report(autoArchived, status, invitedBot):
                if case .report(autoArchived, status, invitedBot) = rhs {
                    return true
                }
                return false
            case let .addContact(block, autoArchive):
                if case .addContact(block, autoArchive) = rhs {
                    return true
                } else {
                    return false
                }
            case let .search(_, _, _, tags, selected, chatLocation):
                if case .search(_, _, _, tags, selected, chatLocation) = rhs {
                    return true
                } else {
                    return false
                }
            default:
                return lhs.stableId == rhs.stableId
            }
        }
        var stableId:Int {
            switch self {
            case .none:
                return 0
            case .search:
                return 1
            case .report:
                return 2
            case .addContact:
                return 3
            case .pinned:
                return 4
            case .promo:
                return 5
            case .shareInfo:
                return 6
            case .pendingRequests:
                return 7
            case .requestChat:
                return 8
            case .restartTopic:
                return 9
            case .removePaidMessages:
                return 10
            case .setBotPhoto:
                return 11
            }
        }

        var isRemovePaidMessages: Bool {
            if case .removePaidMessages = self {
                return true
            }
            return false
        }
    }
    
    struct BotAdMessage : Equatable {
        let header: TextViewLayout
        let text: TextViewLayout
        let dismissLayout: TextViewLayout
        let adHeader: TextViewLayout
        let message: Message
        init(message: Message, chatInteraction: ChatInteraction) {
            self.message = message
            
            let dismissLayout = TextViewLayout(.initialize(string: L.chat.adWhatThis, color: theme.colors.text, font: .normal(.small)), alignment: .center)
            dismissLayout.measure(width: .greatestFiniteMagnitude)

            self.dismissLayout = dismissLayout

            let context = chatInteraction.interactionContext

            adHeader = .init(.initialize(string: L.chat.botAdAd, color: theme.colors.text, font: .medium(.text)))
            adHeader.measure(width: .greatestFiniteMagnitude)
            
            let headerAttr = NSMutableAttributedString()
            
            headerAttr.append(string: message.author?.displayTitle ?? "", color: theme.colors.text, font: .medium(.text))
            
            let headerLayout = TextViewLayout(headerAttr)
            self.header = headerLayout
            
            let entities = message.entities
            
            let attr = ChatMessageEntities.applyMessageEntities(with: [TextEntitiesMessageAttribute(entities: entities)], for: message.text, message: nil, context: context, fontSize: .text, openInfo: chatInteraction.openInfo, textColor: theme.colors.text, linkColor: theme.colors.link, isDark: theme.colors.isDark, bubbled: theme.bubbled, confirm: false).mutableCopy() as! NSMutableAttributedString
            
            InlineStickerItem.apply(to: attr, associatedMedia: message.associatedMedia, entities: entities, isPremium: context.isPremium)
            
            let textLayout = TextViewLayout(attr)
            
            self.text = textLayout

        }
        
        var height: CGFloat {
            var height: CGFloat = 10
            height += adHeader.layoutSize.height + 4
            height += header.layoutSize.height
            height += 4
            height += text.layoutSize.height
            height += 10
            return height
        }
        
        func measure(_ width: CGFloat) {
            self.header.measure(width: width - 40 - 2 - dismissLayout.layoutSize.width - 8)
            self.text.measure(width: width - 40)
        }
    }
    
    struct MonoforumData : Equatable {
        var items: [MonoforumItem]
        var selected: Int64?
    }

    var main: Value
    var pinnedBesideSearch: Value? = nil
    var voiceChat: ChatActiveGroupCallInfo?
    var translate: ChatPresentationInterfaceState.TranslateState?
    var botManager: ChatBotManagerData?
    var botAd: BotAdMessage?
    var monoforumHorizontal: MonoforumData?
    
    var stableId:Int {
        return main.stableId
    }
    
    var primaryClass: AnyClass? {
        ChatHeaderLoomPanels.loomClass(main)
    }
    var secondaryClass: AnyClass {
        return ChatGroupCallLoomView.self
    }
    var thirdClass: AnyClass {
        return ChatTranslateLoomView.self
    }

    var monoforumHeight: CGFloat {
        return monoforumHorizontal != nil ? 40 : 0
    }

    var pinnedValue: Value? {
        if case .pinned = main {
            return main
        }
        return pinnedBesideSearch
    }

    var displaysMainInline: Bool {
        switch main {
        case .pinned, .shareInfo:
            return true
        default:
            return false
        }
    }

    var displaysTranslateInline: Bool {
        return !displaysMainInline && pinnedBesideSearch == nil && translate != nil
    }

    var canDisplayPinnedInline: Bool {
        return displaysMainInline || pinnedBesideSearch != nil || translate != nil
    }

    var inlinePinnedHeight: CGFloat {
        if displaysMainInline {
            return primaryHeight
        }
        if displaysTranslateInline {
            return thirdHeight
        }
        return 0
    }

    var height:CGFloat {
        return monoforumHeight + primaryHeight + secondaryHeight + thirdHeight + fourthHeight
    }

    var primaryHeight:CGFloat {
        var height: CGFloat = 0
        switch main {
        case .none:
            height += 0
        case let .search(_, _, _, emojiTags, _, _):
            height += 40
            if emojiTags != nil {
                height += 35
            }
        case let .report(_, status, _):
            if let _ = status {
                height += 30
            }
            height += 36
        case .addContact:
            height += 36
        case .shareInfo:
            height += 36
        case .pinned:
            height += 40
        case .promo:
            height += 36
        case .pendingRequests:
            height += 36
        case .requestChat:
            height += 36
        case .restartTopic:
            height += 36
        case .removePaidMessages:
            height += 40
        case .setBotPhoto:
            height += 36
        }
        return height
    }

    var canDisplayInline: Bool {
        guard height == primaryHeight else {
            return false
        }
        switch main {
        case .pinned, .restartTopic, .search(_, _, _, nil, _, _):
            return true
        default:
            return false
        }
    }

    var secondaryHeight:CGFloat {
        var height: CGFloat = 0
        if let _ = voiceChat {
            height += 40
        }
        return height
    }
    var thirdHeight:CGFloat {
        var height: CGFloat = 0
        if let _ = translate {
            height += 36
        }
        return height
    }
    var fourthHeight: CGFloat {
        return botAd?.height ?? (botManager != nil ? 40 : 0)
    }
    
    var toleranceHeight: CGFloat {
        return 0
//        switch main {
//        case let .pinned(_, doNotChangeTable):
//            return doNotChangeTable ? height - primaryHeight : height
//        default:
//            return height
//        }
    }
    
    func measure(_ width: CGFloat) {
        self.botAd?.measure(width)
    }
}


class ChatHeaderController {


    private var _headerState:ChatHeaderState = .init(main: .none)
    private let chatInteraction:ChatInteraction

    private(set) var currentView:View?
    private(set) var hasLayout = false
    private var inlinePinnedContainer: View?
    private var besideSearchPinnedView: (View & ChatPinnedHeader)?
    private var besideSearchPinnedInited = false

    private func moveOutOfInlineContainer(_ view: View) {
        guard let currentView else {
            view.removeFromSuperview()
            return
        }
        let frame = view.convert(view.bounds, to: currentView)
        currentView.addSubview(view)
        view.frame = frame
        if let control = view as? Control {
            attachGlass(control, transformView: currentView)
        }
    }

    private func attachGlass(_ control: Control, transformView: NSView?) {
        control.interactiveGlassTransformView = transformView
        control.interactiveGlassView = transformView
        control.additionalGlassEffectView = nil
        control.glassTouchObserver = nil
    }

    private func removeInlinePinnedContainer() {
        besideSearchPinnedView?.removeFromSuperview()
        besideSearchPinnedView = nil
        for view in [primaryView, thirdView] {
            if let view, view.superview === inlinePinnedContainer {
                moveOutOfInlineContainer(view)
            }
        }
        inlinePinnedContainer?.removeFromSuperview()
        inlinePinnedContainer = nil
    }


    weak var glassStack: ChatHeaderBubblesView?
    private var separatorViews: [View] = []
    private(set) var monoforumView: MonoforumHorizontalView?

    private var primaryInited = false
    private var seconderyInited = false
    private var thirdInited = false
    private var fourthInited = false

    private var primaryView: View? {
        didSet {
            if oldValue !== primaryView {
                primaryInited = false
            }
        }
    }
    private var seconderyView : View? {
        didSet {
            if oldValue !== seconderyView {
                seconderyInited = false
            }
        }
    }
    private var thirdView : View? {
        didSet {
            if oldValue !== thirdView {
                thirdInited = false
            }
        }
    }
    private var fourthView : View? {
        didSet {
            if oldValue !== fourthView {
                fourthInited = false
            }
        }
    }

    private let pinnedViews = NSHashTable<View>.weakObjects()
    private var isCopyProtectionEnabled = false

    func updateCopyProtection(_ enabled: Bool) {
        isCopyProtectionEnabled = enabled
        for view in pinnedViews.allObjects {
            (view as? ChatPinnedHeader)?.updateCopyProtection(enabled)
        }
    }

    private func makePinnedView(state: ChatHeaderState, frame: NSRect) -> ChatPinnedLoomView? {
        guard let view = ChatHeaderLoomPanels.makePinned(chatInteraction, state: state, frame: frame) else { return nil }
        view.updateCopyProtection(isCopyProtectionEnabled)
        pinnedViews.add(view)
        adoptPresentation(view)
        return view
    }

    var state:ChatHeaderState {
        return _headerState
    }
    
    func measure(_ width: CGFloat) {
                
        (self.primaryView as? ChatHeaderProtocol)?.measure(width)
        (self.seconderyView as? ChatHeaderProtocol)?.measure(width)
        (self.thirdView as? ChatHeaderProtocol)?.measure(width)
        (self.fourthView as? ChatHeaderProtocol)?.measure(width)
        
    }

    /// Forward the appearance change to the header's glass so its
    /// `forceAppearance.didSet` rebuilds the inner NSGlassEffectView at the
    /// new dark/light boundary. ChatHeaderController isn't an NSView so it
    /// doesn't get `updateLocalizationAndTheme` automatically — the
    /// surrounding `ChatControllerView.updateLocalizationAndTheme` calls
    /// this method explicitly.
    func updateLocalizationAndTheme(theme: PresentationTheme) {
        if document != nil {
            for part in documentParts where part.superview == nil {
                part.updateLocalizationAndTheme(theme: theme)
            }
            if let presentation = theme as? TelegramPresentationTheme {
                documentSearch?.updateTheme(presentation)
            }
        }
        presentation = theme as? TelegramPresentationTheme
    }

    private var presentation: TelegramPresentationTheme?

    private func adoptPresentation(_ views: View?...) {
        for view in views {
            (view as? ChatHeaderLoomPanelView)?.applyPresentation(presentation)
        }
    }

    func updateLayout(size: NSSize, containerFrame: NSRect, inlinePinnedFrame: NSRect? = nil, transition: ContainedViewLayoutTransition) {
        if let document {
            document.batch {
                updateDocumentLayout(size: size, containerFrame: containerFrame, inlinePinnedFrame: inlinePinnedFrame, transition: transition, document: document)
            }
            return
        }
        if let inlinePinnedFrame, state.pinnedBesideSearch != nil, besideSearchPinnedView == nil {
            besideSearchPinnedView = makePinnedView(state: state, frame: NSRect(origin: .zero, size: inlinePinnedFrame.size))
            besideSearchPinnedInited = false
        }
        let inlineView: View?
        if state.pinnedBesideSearch != nil {
            inlineView = besideSearchPinnedView
        } else if state.displaysTranslateInline {
            inlineView = thirdView
        } else {
            inlineView = primaryView
        }
        if let inlinePinnedFrame, let inlineView, let parent = currentView?.superview, glassStack != nil {
            let container: View
            if let existingContainer = inlinePinnedContainer {
                container = existingContainer
            } else {
                container = View(frame: inlinePinnedFrame)
                inlinePinnedContainer = container
                parent.addSubview(container)
            }
            for view in [primaryView, thirdView] {
                if let view, view !== inlineView, view.superview === container {
                    moveOutOfInlineContainer(view)
                }
            }
            if inlineView.superview !== container {
                container.addSubview(inlineView)
            }
            transition.updateFrame(view: container, frame: inlinePinnedFrame)
            if let control = inlineView as? Control {
                attachGlass(control, transformView: container)
            }
            let inited: Bool
            if inlineView === primaryView {
                inited = primaryInited
            } else if inlineView === thirdView {
                inited = thirdInited
            } else {
                inited = besideSearchPinnedInited
            }
            transition.updateFrame(view: inlineView, frame: NSRect(origin: .zero, size: inlinePinnedFrame.size))
            (inlineView as? ChatHeaderProtocol)?.updateLayout(size: inlinePinnedFrame.size, transition: inited ? transition : .immediate)
            if inlineView === primaryView {
                primaryInited = true
            } else if inlineView === thirdView {
                thirdInited = true
            } else {
                besideSearchPinnedInited = true
            }
        } else {
            removeInlinePinnedContainer()
            if let control = primaryView as? Control {
                attachGlass(control, transformView: currentView)
            }
        }
        if let monoforumView {
            transition.updateFrame(view: monoforumView, frame: NSMakeRect(0, 0, size.width, 40))
            monoforumView.updateLayout(size: monoforumView.frame.size, transition: transition)
        }
        var y = state.monoforumHeight
        let layoutSlot: (View?, CGFloat, Bool) -> Bool = { view, height, inited in
            guard let view else { return inited }
            let height = view === self.primaryView && self.state.canDisplayInline && inlinePinnedFrame == nil ? size.height : height
            let layoutTransition: ContainedViewLayoutTransition = inited ? transition : .immediate
            layoutTransition.updateFrame(view: view, frame: NSMakeRect(0, y, size.width, height))
            y += height
            (view as? ChatHeaderProtocol)?.updateLayout(size: NSMakeSize(size.width, height), transition: layoutTransition)
            return true
        }
        seconderyInited = layoutSlot(seconderyView, state.secondaryHeight, seconderyInited)
        if inlinePinnedContainer == nil || primaryView?.superview !== inlinePinnedContainer {
            primaryInited = layoutSlot(primaryView, state.primaryHeight, primaryInited)
        }
        if inlinePinnedContainer == nil || thirdView?.superview !== inlinePinnedContainer {
            thirdInited = layoutSlot(thirdView, state.thirdHeight, thirdInited)
        }
        fourthInited = layoutSlot(fourthView, state.fourthHeight, fourthInited)
        layoutSeparators(size: size, transition: transition)
        hasLayout = true
    }

    private func layoutSeparators(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let current = currentView else { return }
        let ordered: [View] = [self.monoforumView, self.seconderyView, self.primaryView, self.thirdView, self.fourthView].compactMap { $0 }.filter { $0.superview === current }
        let sortedByY = ordered.sorted { $0.frame.minY < $1.frame.minY }
        let neededSeparators = max(0, sortedByY.count - 1)

        let separatorColor = theme.colors.text.withAlphaComponent(0.05)

        while separatorViews.count < neededSeparators {
            let sep = View()
            sep.backgroundColor = separatorColor
            current.addSubview(sep)
            separatorViews.append(sep)
        }
        while separatorViews.count > neededSeparators {
            let sep = separatorViews.removeLast()
            sep.removeFromSuperview()
        }
        for (index, sep) in separatorViews.enumerated() {
            let aboveBar = sortedByY[index]
            let y = aboveBar.frame.maxY
            sep.backgroundColor = separatorColor
            transition.updateFrame(view: sep, frame: NSMakeRect(0, y, size.width, .borderSize))
        }
    }
    
    func updateState(_ state:ChatHeaderState, animated:Bool, for view:View, inset: CGFloat, relativeView: NSView?, mergeGlassOnRemoval: Bool = false) -> Void {
        if let document {
            document.batch {
                updateDocumentState(state, animated: animated, for: view, inset: inset, relativeView: relativeView, document: document)
            }
            return
        }
        if _headerState != state {
            if !state.canDisplayPinnedInline {
                removeInlinePinnedContainer()
            }
            _headerState = state

            if let data = state.monoforumHorizontal {
                let current: MonoforumHorizontalView
                if let existing = self.monoforumView {
                    current = existing
                } else {
                    current = MonoforumHorizontalView(frame: NSMakeRect(0, 0, view.frame.width - inset, 40))
                    self.monoforumView = current
                }
                current.set(items: data.items, selected: data.selected, chatInteraction: chatInteraction, animated: animated)
            } else if let existing = self.monoforumView {
                performSubviewRemoval(existing, animated: animated)
                self.monoforumView = nil
            }
            
            let edge: CGFloat = 12

            if state.pinnedBesideSearch != nil, besideSearchPinnedView == nil, let inlinePinnedContainer, let pinned = primaryView as? View & ChatPinnedHeader, pinned.superview === inlinePinnedContainer {
                besideSearchPinnedView = pinned
                besideSearchPinnedInited = primaryInited
                primaryView = nil
            }
            var reusablePrimary = self.primaryView
            if case .pinned = state.main, let besideSearchPinnedView {
                reusablePrimary = besideSearchPinnedView
                primaryInited = besideSearchPinnedInited
                self.besideSearchPinnedView = nil
            }
            if state.pinnedBesideSearch != nil {
                besideSearchPinnedView?.update(with: state, animated: animated)
            }

            let (primary, secondary, third, fourth) = viewIfNecessary(
                primarySize: NSMakeSize(view.frame.width - inset - edge * 2, state.primaryHeight),
                secondarySize: NSMakeSize(view.frame.width - inset - edge * 2, state.secondaryHeight),
                thirdSize: NSMakeSize(view.frame.width - inset - edge * 2, state.thirdHeight),
                fourthSize: NSMakeSize(view.frame.width - inset - edge * 2, state.fourthHeight),
                animated: animated,
                p_v: reusablePrimary,
                s_v: self.seconderyView,
                t_v: self.thirdView,
                f_v: self.fourthView
            )
            

            let previousPrimary = self.primaryView
            let previousSecondary = self.seconderyView
            let previousThird = self.thirdView
            let previousFourth = self.fourthView

            self.primaryView = primary
            self.seconderyView = secondary
            self.thirdView = third
            self.fourthView = fourth
            


            var removed: [View] = []
            var added: [(view: View, fromPosition: NSPoint, toPosition: NSPoint, aboveView: View?)] = []
            var updated: [(view: View, position: NSPoint, aboveView: View?)] = []

            // Define the views and their respective heights
            var viewInfos: [(name: String, current: View?, previous: View?, height: CGFloat)] = []
            
            viewInfos.append(("secondary", secondary, previousSecondary, state.secondaryHeight))
            viewInfos.append(("primary", primary, previousPrimary, state.primaryHeight))
            viewInfos.append(("third", third, previousThird, state.thirdHeight))

            
            viewInfos.append(("fourth", fourth, previousFourth, state.fourthHeight))

            var cumulativeY: CGFloat = state.monoforumHeight
            var positions: [String: NSPoint] = [:]
            for info in viewInfos {
                positions[info.name] = NSMakePoint(0, cumulativeY)
                if info.current != nil {
                    cumulativeY += info.height
                }
            }

            var cumulativeHeightsBelow: [String: CGFloat] = [:]
            var cumulativeHeightBelow: CGFloat = 0
            for info in viewInfos.reversed() {
                cumulativeHeightsBelow[info.name] = cumulativeHeightBelow
                if info.current != nil {
                    cumulativeHeightBelow += info.height
                }
            }

            var lastView: View? = nil
            for info in viewInfos {
                let (name, currentView, previousView, _) = info
                let toPosition = positions[name]!
                let aboveView = lastView

                // Determine if the view was added, removed, or updated
                if previousView == nil || previousView != currentView {
                    if let previousView = previousView {
                        removed.append(previousView)
                    }
                    if let currentView = currentView {
                        // Adjust the fromPosition based on your animation requirements
                        let fromPositionY = cumulativeHeightsBelow[name]! - state.secondaryHeight - currentView.frame.height
                        let fromPosition = NSMakePoint(0, fromPositionY)
                        added.append((view: currentView, fromPosition: fromPosition, toPosition: toPosition, aboveView: aboveView))
                        lastView = currentView
                    }
                } else if let currentView = currentView {
                    updated.append((view: currentView, position: toPosition, aboveView: aboveView))
                    lastView = currentView
                }
            }

            for view in removed {
                (view as? ChatHeaderProtocol)?.remove(animated: animated)
            }

            if !added.isEmpty || primary != nil || secondary != nil || third != nil || fourth != nil || monoforumView != nil {
                let current: View
                if let v = currentView {
                    current = v
                } else {
                    current = View(frame: NSMakeRect(inset + edge, ChatHeaderBubblesView.totalHeight, view.frame.width - inset - edge * 2, state.height))
                    current.layer?.masksToBounds = false
                    if let relativeView {
                        view.addSubview(current, positioned: .below, relativeTo: relativeView)
                    } else {
                        view.addSubview(current)
                    }
                    self.currentView = current
                    self.hasLayout = false
                }

                for (view, _, aboveView) in updated {
                    if let inlinePinnedContainer, view.superview === inlinePinnedContainer {
                        continue
                    }
                    if let aboveView = aboveView {
                        current.addSubview(view, positioned: .below, relativeTo: aboveView)
                    } else {
                        current.addSubview(view)
                    }
                }

                for view in removed {
                    if animated {
                        view.layer?.animateAlpha(from: 1, to: 0, duration: 0.2, removeOnCompletion: false, completion: { [weak view] _ in
                            view?.removeFromSuperview()
                        })
                    } else {
                        view.removeFromSuperview()
                    }
                }

                for (view, _, toPosition, aboveView) in added {
                    if let inlinePinnedContainer, view.superview === inlinePinnedContainer {
                        continue
                    }
                    if let aboveView = aboveView {
                        current.addSubview(view, positioned: .below, relativeTo: aboveView)
                    } else {
                        current.addSubview(view)
                    }
                    view.setFrameOrigin(toPosition)
                    if animated {
                        view.layer?.animateAlpha(from: 0, to: 1, duration: 0.2)
                    }
                    if let control = view as? Control, glassStack != nil {
                        attachGlass(control, transformView: current)
                    }
                }


                if let monoforumView {
                    if monoforumView.superview !== current {
                        current.addSubview(monoforumView)
                    }
                    monoforumView.setFrameOrigin(NSMakePoint(0, 0))
                    monoforumView.setFrameSize(NSMakeSize(current.frame.width, 40))
                    monoforumView.updateLayout(size: monoforumView.frame.size, transition: animated ? .animated(duration: 0.2, curve: .easeOut) : .immediate)
                }

            } else {
                if let currentView = currentView {
                    self.currentView = nil
                    self.hasLayout = false
                    self.separatorViews.removeAll()
                    performSubviewRemoval(currentView, animated: animated)
                }
            }
        }
        

    }

    func applySearchResponder() {
         documentSearch?.applySearchResponder(true)
    }
    
    private func viewIfNecessary(primarySize: NSSize, secondarySize: NSSize, thirdSize: NSSize, fourthSize: NSSize, animated: Bool, p_v: View?, s_v: View?, t_v: View?, f_v: View?) -> (primary: View?, secondary: View?, third: View?, fourth: View?) {
        
        let primary:View?
        let secondary:View?
        let third: View?
        let fourth: View?

        let primaryRect: NSRect = .init(origin: .zero, size: primarySize)
        let secondaryRect: NSRect = .init(origin: .zero, size: secondarySize)
        let thirdRect: NSRect = .init(origin: .zero, size: thirdSize)
        let fourthRect: NSRect = .init(origin: .zero, size: fourthSize)
        if p_v == nil || p_v?.className != NSStringFromClass(_headerState.primaryClass ?? NSView.self)  {
            switch _headerState.main {
            case .pinned:
                primary = makePinnedView(state: _headerState, frame: primaryRect)
            default:
                primary = ChatHeaderLoomPanels.make(chatInteraction, state: _headerState, frame: primaryRect)
            }
        } else {
            primary = p_v
            (primary as? ChatHeaderProtocol)?.update(with: _headerState, animated: animated)
        }
        
        if let _ = self._headerState.voiceChat {
            if s_v == nil || s_v?.className != NSStringFromClass(_headerState.secondaryClass) {
                if let environment = ChatHeaderLoomPanels.environment(chatInteraction), let view = ChatGroupCallLoomView(chatInteraction, environment: environment, state: _headerState, frame: secondaryRect) {
                    view.update(with: _headerState, animated: false)
                    secondary = view
                } else {
                    secondary = nil
                }
            } else {
                secondary = s_v
                (secondary as? ChatHeaderProtocol)?.update(with: _headerState, animated: animated)
            }
        } else {
            secondary = nil
        }
        
        if let _ = self._headerState.translate {
            if t_v == nil || t_v?.className != NSStringFromClass(_headerState.thirdClass) {
                if let environment = ChatHeaderLoomPanels.environment(chatInteraction), let view = ChatTranslateLoomView(chatInteraction, environment: environment, state: _headerState, frame: thirdRect) {
                    view.update(with: _headerState, animated: false)
                    third = view
                } else {
                    third = nil
                }
            } else {
                third = t_v
                (third as? ChatHeaderProtocol)?.update(with: _headerState, animated: animated)
            }
        } else {
            third = nil
        }
        
        if _headerState.botAd != nil, let existing = f_v as? ChatBotAdLoomView {
            existing.update(with: _headerState, animated: animated)
            fourth = existing
        } else if _headerState.botAd != nil, let environment = ChatHeaderLoomPanels.environment(chatInteraction), let view = ChatBotAdLoomView(chatInteraction, environment: environment, state: _headerState, frame: fourthRect) {
            fourth = view
        } else if _headerState.botAd == nil, _headerState.botManager != nil, let existing = f_v as? ChatBotManagerLoomView {
            existing.update(with: _headerState, animated: animated)
            fourth = existing
        } else if _headerState.botAd == nil, _headerState.botManager != nil, let environment = ChatHeaderLoomPanels.environment(chatInteraction), let view = ChatBotManagerLoomView(chatInteraction, environment: environment, state: _headerState, frame: fourthRect) {
            fourth = view
        } else {
            fourth = nil
        }


        adoptPresentation(primary === p_v ? nil : primary, secondary === s_v ? nil : secondary, third === t_v ? nil : third, fourth === f_v ? nil : fourth)

        if primary?.superview !== inlinePinnedContainer || inlinePinnedContainer == nil {
            primary?.setFrameSize(primarySize)
        }
        secondary?.setFrameSize(secondarySize)
        if third?.superview !== inlinePinnedContainer || inlinePinnedContainer == nil {
            third?.setFrameSize(thirdSize)
        }
        fourth?.setFrameSize(fourthSize)
        
        return (primary: primary, secondary: secondary, third: third, fourth: fourth)
    }
    
    init(_ chatInteraction:ChatInteraction) {
        self.chatInteraction = chatInteraction
    }

    private var document: ChatHeaderDocumentView? {
        glassStack?.headerDocument
    }

    private var documentMonoforum: ChatHeaderMonoforumLoomView?
    private var documentSearch: ChatSearchController?
    var searchController: ChatSearchController? { documentSearch }
    private var documentAnimated = false

    var hasDocumentContent: Bool {
        document != nil && (!documentParts.isEmpty || documentSearch != nil)
    }
    private var documentInlineKey: String?

    private func documentPrimaryClass(_ main: ChatHeaderState.Value) -> AnyClass? {
        if case .search = main {
            return nil
        }
        return ChatHeaderLoomPanels.loomClass(main)
    }

    private func makeDocumentPinned(_ state: ChatHeaderState, frame: NSRect, document: ChatHeaderDocumentView) -> ChatPinnedLoomView? {
        guard let view = ChatHeaderLoomPanels.makePinned(chatInteraction, state: state, frame: frame, document: document) else { return nil }
        view.updateCopyProtection(isCopyProtectionEnabled)
        pinnedViews.add(view)
        return view
    }

    private func makeDocumentPrimary(_ state: ChatHeaderState, frame: NSRect, document: ChatHeaderDocumentView) -> View? {
        switch state.main {
        case .none, .search:
            return nil
        case .pinned:
            return makeDocumentPinned(state, frame: frame, document: document)
        default:
            return ChatHeaderLoomPanels.make(chatInteraction, state: state, frame: frame, document: document)
        }
    }

    private func documentSlot(_ view: View, height: CGFloat) -> ChatHeaderDocumentSlot? {
        guard let kind = ChatHeaderLoomPanels.documentKind(view) else { return nil }
        guard let part = view as? ChatHeaderLoomPanelView, !part.documentKey.isEmpty else { return nil }
        return ChatHeaderDocumentSlot(key: part.documentKey, kind: kind, height: height)
    }

    private static func sameClass(_ view: View?, _ type: AnyClass) -> Bool {
        guard let view else { return false }
        return ObjectIdentifier(Swift.type(of: view)) == ObjectIdentifier(type)
    }

    private func updateDocumentState(_ state: ChatHeaderState, animated: Bool, for view: View, inset: CGFloat, relativeView: NSView?, document: ChatHeaderDocumentView) {
        guard _headerState != state else { return }
        _headerState = state
        documentAnimated = animated
        guard let environment = ChatHeaderLoomPanels.environment(chatInteraction) else { return }
        let edge: CGFloat = 12
        let width = max(0, view.frame.width - inset - edge * 2)
        var removed: [View] = []

        if let data = state.monoforumHorizontal {
            if let current = documentMonoforum {
                current.update(items: data.items, selected: data.selected)
            } else if let current = ChatHeaderMonoforumLoomView(chatInteraction, environment: environment, state: ChatHeaderState(main: .none), frame: NSMakeRect(0, 0, width, 40), document: document) {
                current.update(items: data.items, selected: data.selected)
                documentMonoforum = current
            }
        } else if let current = documentMonoforum {
            removed.append(current)
            documentMonoforum = nil
        }

        if state.pinnedBesideSearch != nil, besideSearchPinnedView == nil, let pinned = primaryView as? ChatPinnedLoomView, !Self.isPinned(state.main) {
            besideSearchPinnedView = pinned
            primaryView = nil
        }
        if Self.isPinned(state.main), !(primaryView is ChatPinnedLoomView), let beside = besideSearchPinnedView {
            if let primaryView {
                removed.append(primaryView)
            }
            primaryView = beside
            besideSearchPinnedView = nil
        }

        if state.pinnedBesideSearch != nil {
            if let beside = besideSearchPinnedView {
                beside.update(with: state, animated: animated)
            } else {
                besideSearchPinnedView = makeDocumentPinned(state, frame: NSMakeRect(0, 0, width, 40), document: document)
            }
        } else if let beside = besideSearchPinnedView {
            removed.append(beside)
            besideSearchPinnedView = nil
        }

        if let primaryType = documentPrimaryClass(state.main) {
            if Self.sameClass(primaryView, primaryType) {
                (primaryView as? ChatHeaderProtocol)?.update(with: state, animated: animated)
            } else {
                if let primaryView {
                    removed.append(primaryView)
                }
                primaryView = makeDocumentPrimary(state, frame: NSMakeRect(0, 0, width, state.primaryHeight), document: document)
            }
        } else if let primaryView {
            removed.append(primaryView)
            self.primaryView = nil
        }

        if state.voiceChat != nil {
            if let current = seconderyView as? ChatGroupCallLoomView {
                current.update(with: state, animated: animated)
            } else {
                if let seconderyView {
                    removed.append(seconderyView)
                }
                let current = ChatGroupCallLoomView(chatInteraction, environment: environment, state: state, frame: NSMakeRect(0, 0, width, state.secondaryHeight), document: document)
                current?.update(with: state, animated: false)
                seconderyView = current
            }
        } else if let seconderyView {
            removed.append(seconderyView)
            self.seconderyView = nil
        }

        if state.translate != nil {
            if let current = thirdView as? ChatTranslateLoomView {
                current.update(with: state, animated: animated)
            } else {
                if let thirdView {
                    removed.append(thirdView)
                }
                let current = ChatTranslateLoomView(chatInteraction, environment: environment, state: state, frame: NSMakeRect(0, 0, width, state.thirdHeight), document: document)
                current?.update(with: state, animated: false)
                thirdView = current
            }
        } else if let thirdView {
            removed.append(thirdView)
            self.thirdView = nil
        }

        let fourthType: ChatHeaderLoomPanelView.Type? = state.botAd != nil ? ChatBotAdLoomView.self : (state.botManager != nil ? ChatBotManagerLoomView.self : nil)
        if let fourthType {
            if Self.sameClass(fourthView, fourthType) {
                (fourthView as? ChatHeaderProtocol)?.update(with: state, animated: animated)
            } else {
                if let fourthView {
                    removed.append(fourthView)
                }
                fourthView = fourthType.init(chatInteraction, environment: environment, state: state, frame: NSMakeRect(0, 0, width, state.fourthHeight), document: document)
            }
        } else if let fourthView {
            removed.append(fourthView)
            self.fourthView = nil
        }

        var searchGone: ChatSearchController?
        if case .search = state.main {
            if let documentSearch {
                documentSearch.update(with: state, animated: animated)
            } else {
                documentSearch = ChatSearchController(chatInteraction, state: state, width: width, document: document)
            }
        } else if let documentSearch {
            searchGone = documentSearch
            self.documentSearch = nil
        }

        let parts = documentParts
        let gone = removed.filter { view in !parts.contains(where: { $0 === view }) }
        if !gone.isEmpty || searchGone != nil || parts.isEmpty && documentSearch == nil {
            document.prepareRemoval(animated: animated)
        }
        for view in gone {
            (view as? ChatHeaderProtocol)?.remove(animated: animated)
        }
        searchGone?.remove(animated: animated)

        if parts.isEmpty && documentSearch == nil {
            hasLayout = false
            documentInlineKey = nil
            document.update(stack: ChatHeaderDocumentStack(animated: animated), inline: ChatHeaderDocumentLayout.inline(nil, frame: nil, motion: .none, animated: animated), inlineFrame: nil)
        }
    }

    private var documentParts: [View] {
        [documentMonoforum, seconderyView, primaryView, thirdView, fourthView, besideSearchPinnedView].compactMap { $0 }
    }

    private static func isPinned(_ main: ChatHeaderState.Value) -> Bool {
        if case .pinned = main {
            return true
        }
        return false
    }

    private func updateDocumentLayout(size: NSSize, containerFrame: NSRect, inlinePinnedFrame: NSRect?, transition: ContainedViewLayoutTransition, document: ChatHeaderDocumentView) {
        let state = self.state
        let origin = document.frame.origin
        let stackFrame = containerFrame.offsetBy(dx: -origin.x, dy: -origin.y)
        let inlineFrame = inlinePinnedFrame.map { $0.offsetBy(dx: -origin.x, dy: -origin.y) }
        let inlineView: View?
        if inlinePinnedFrame == nil {
            inlineView = nil
        } else if state.pinnedBesideSearch != nil {
            inlineView = besideSearchPinnedView
        } else if state.displaysTranslateInline {
            inlineView = thirdView
        } else if state.displaysMainInline {
            inlineView = primaryView
        } else {
            inlineView = nil
        }

        var entries: [(view: View, slot: ChatHeaderDocumentSlot)] = []
        let append: (View?, CGFloat) -> Void = { view, height in
            guard let view, view !== inlineView, let slot = self.documentSlot(view, height: height) else { return }
            entries.append((view, slot))
        }
        append(documentMonoforum, state.monoforumHeight)
        append(seconderyView, state.secondaryHeight)
        let primaryHeight = state.canDisplayInline && inlinePinnedFrame == nil ? size.height : state.primaryHeight
        append(primaryView, primaryHeight)
        var searchSlot: ChatHeaderDocumentSlot?
        if let documentSearch, !documentSearch.documentRowKey.isEmpty {
            searchSlot = ChatHeaderDocumentSlot(key: documentSearch.documentRowKey, kind: "search", tags: documentSearch.documentTagsKey, height: primaryHeight)
        }
        append(thirdView, state.thirdHeight)
        append(fourthView, state.fourthHeight)

        var slots = entries.map { $0.slot }
        if let searchSlot {
            let index = slots.firstIndex(where: { $0.kind == "translate" || $0.kind == "botad" || $0.kind == "botmanager" }) ?? slots.count
            slots.insert(searchSlot, at: index)
            documentSearch?.updateLayout(size: NSMakeSize(size.width, primaryHeight), transition: transition)
        }
        let placed = ChatHeaderDocumentLayout.positions(slots, top: state.monoforumHeight)
        for entry in entries {
            guard let position = placed.first(where: { $0.slot.key == entry.slot.key }) else { continue }
            let frame = NSMakeRect(0, position.y, size.width, position.slot.height)
            entry.view.frame = frame
            (entry.view as? ChatHeaderProtocol)?.updateLayout(size: frame.size, transition: transition)
        }

        var inlineSlot: ChatHeaderDocumentSlot?
        if let inlineView, let inlineFrame {
            inlineSlot = documentSlot(inlineView, height: inlineFrame.height)
            inlineView.frame = NSRect(origin: NSMakePoint(inlineFrame.minX - stackFrame.minX, inlineFrame.minY - stackFrame.minY), size: inlineFrame.size)
            (inlineView as? ChatHeaderProtocol)?.updateLayout(size: inlineFrame.size, transition: transition)
        }
        var movedIntoStack: String?
        let inlineEntering = inlineSlot.map { $0.key != documentInlineKey && !document.stackKeys().contains($0.key) } ?? false
        if let previous = documentInlineKey, inlineSlot?.key != previous, slots.contains(where: { $0.key == previous }) {
            document.prepareInlineExit(animated: false)
            movedIntoStack = previous
        }
        if let key = inlineSlot?.key, key != documentInlineKey, document.stackKeys().contains(key) {
            document.prepareStackExit(animated: false)
        }
        documentInlineKey = inlineSlot?.key

        let motion = ChatHeaderStackLoom.motion(transition)
        let stack = ChatHeaderDocumentStack(slots, frame: size.height > 0 ? stackFrame : nil, motion: motion, animated: documentAnimated, immediateSlot: movedIntoStack)
        let inline = ChatHeaderDocumentLayout.inline(inlineSlot, frame: inlineSlot == nil ? nil : inlineFrame, motion: motion, animated: documentAnimated, entering: inlineEntering)
        document.update(stack: stack, inline: ChatHeaderDocumentLayout.keeping(inline, previous: document.lastInline), inlineFrame: inlineSlot == nil ? nil : inlineFrame, preserveStackMotion: true)
        hasLayout = true
    }
}

struct ChatSearchInteractions {
    let jump:(Message)->Void
    let results:(String)->Void
    let calendarAction:(Date)->Void
    let cancel:()->Void
    let searchRequest:(String, PeerId?, SearchMessagesState?, [EmojiTag]) -> Signal<([Message], SearchMessagesState?, Int32), NoError>
}

class ChatSponsoredModel: ChatAccessoryModel {
    

    init(context: any AccountContextProtocol, title: String, text: String) {
        super.init(context: context)
        update(title: title, text: text)
    }
    
    func update(title: String, text: String) {
        //strings().chatProxySponsoredCapTitle
        self.header = .init(.initialize(string: title, color: theme.colors.link, font: .medium(.text)), maximumNumberOfLines: 1)
        self.message = .init(.initialize(string: text, color: theme.colors.text, font: .normal(.text)), maximumNumberOfLines: 1)
        nodeReady.set(.single(true))
        self.setNeedDisplay()
    }
}

extension EngineChatList.AdditionalItem.PromoInfo.Content {
    var title: String {
        switch self {
        case .proxy:
            return L.chat.proxySponsoredCapTitle
        case .psa:
            return L.psa.chatTitle
        }
    }
    var text: String {
        switch self {
        case .proxy:
            return L.chat.proxySponsoredCapDesc
        case let .psa(type, _):
            return localizedPsa("psa.chat.text", type: type)
        }
    }
    var learnMore: String? {
        switch self {
        case .proxy:
            return nil
        case let .psa(type, _):
            let localized = localizedPsa("psa.chat.alert.learnmore", type: type)
            return localized != localized ? localized : nil
        }
    }
}
