import AppAnalytics
import Cocoa
import ImageIO
import ImageDecodeXPC
import TGUIKit
import TelegramCore
import TGModernGrowingTextView
import SwiftSignalKit
import Postbox
import InputView
import ColorPalette
import TelegramMedia
import TelegramMediaResources
import ImageCanvasUI
import InAppSettings
import Localization
import TelegramTheme
import TelegramContext
import TelegramUtils
import TelegramMediaUtils
import MessageUtils
import GeneralRows
import InputTextView
import AlertsUI
import LocalAnimations
import FilePanels
import ArchiveUtils
import AvatarEditorUI
import ChatHistoryModel
import ChatUI
import ShortPeerRow
import Strings
import InlineStickerLayer
import InputDataUI

fileprivate struct PreviewSendingState : Hashable {
    enum State : Int32 {
        case media = 0
        case file = 1
        case archive = 3
    }

    var analyticsMode: AnalyticsMediaJourney.Spec.MediaMode {
        switch state {
        case .media: return .media
        case .file: return .file
        case .archive: return .archive
        }
    }
    enum Sort : Int32 {
        case down
        case up
    }
    let state:State
    let isCollage: Bool
    let isSpoiler: Bool
    let sort: Sort
    let payAmount: Int64?
    
    func hash(into hasher: inout Hasher) {
        hasher.combine(state)
        hasher.combine(isCollage)
        hasher.combine(isSpoiler)
        if let payAmount {
            hasher.combine(payAmount)
        }
    }
    
    var sortValue: Sort {
        if state != .media {
            return .down
        } else {
            return self.sort
        }
    }
    
    func withUpdatedState(_ state: State) -> PreviewSendingState {
        return .init(state: state, isCollage: self.isCollage, isSpoiler: self.isSpoiler, sort: self.sort, payAmount: self.payAmount)
    }
    func withUpdatedIsCollage(_ isCollage: Bool) -> PreviewSendingState {
        return .init(state: self.state, isCollage: isCollage, isSpoiler: self.isSpoiler, sort: self.sort, payAmount: self.payAmount)
    }
    func withUpdatedIsSpoiler(_ isSpoiler: Bool) -> PreviewSendingState {
        return .init(state: self.state, isCollage: self.isCollage, isSpoiler: isSpoiler, sort: self.sort, payAmount: self.payAmount)
    }
    func withUpdatedSort(_ sort: Sort) -> PreviewSendingState {
        return .init(state: self.state, isCollage: self.isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: self.payAmount)
    }
    func withUpdatedPayAmount(_ payAmount: Int64?) -> PreviewSendingState {
        return .init(state: self.state, isCollage: self.isCollage, isSpoiler: isSpoiler, sort: sort, payAmount: payAmount)
    }
}



private final class PreviewContextState : Equatable {
    let inputQueryResult: ChatPresentationInputQueryResult?
    init(inputQueryResult: ChatPresentationInputQueryResult? = nil) {
        self.inputQueryResult = inputQueryResult
    }
    func updatedInputQueryResult(_ f: (ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?) -> PreviewContextState {
        return PreviewContextState(inputQueryResult: f(self.inputQueryResult))
    }
}

private func ==(lhs: PreviewContextState, rhs: PreviewContextState) -> Bool {
    return lhs.inputQueryResult == rhs.inputQueryResult
}

private final class PreviewContextInteraction : InterfaceObserver {
    private(set) var state: PreviewContextState = PreviewContextState()
    
    func update(animated:Bool = true, _ f:(PreviewContextState)->PreviewContextState) -> Void {
        let oldValue = self.state
        self.state = f(state)
        if oldValue != state {
            notifyObservers(value: state, oldValue:oldValue, animated: animated)
        }
    }
}


fileprivate class PreviewSenderView : Control {
    fileprivate let tableView:TableView = TableView(frame: NSZeroRect)
    fileprivate let textView:UITextView
    fileprivate let sendButton = ImageButton()
    fileprivate let emojiButton = ImageButton()
    private var renderCancelButton: ImageButton?
    fileprivate let actionsContainerView: View = View()
    fileprivate let headerView: View = View()
    fileprivate let draggingView = DraggingView(frame: NSZeroRect)
    fileprivate let closeButton = ImageButton()
    fileprivate let actions = ImageButton()
    
    fileprivate var starsSendActionView: StarsSendActionView?

    fileprivate let titleView = TextView()

    fileprivate let textContainerView: View = View()
    fileprivate let inputBox: View = View()
    fileprivate var glassTextEffect: LiquidGlassView?
    fileprivate let forHelperView: View = View()
    fileprivate weak var controller: PreviewSenderController?
    fileprivate var messageEffect: InputMessageEffectView?
    fileprivate var stateValueInteractiveUpdate: ((PreviewSendingState)->Void)?
    
    fileprivate var canCollage: Bool = false
    fileprivate var canSpoiler: Bool = false
    fileprivate var options:[PreviewOptions] = []
    fileprivate var totalCount: Int = 0
    fileprivate var slowMode: SlowMode? = nil
    
    private var _state: PreviewSendingState = PreviewSendingState(state: .file, isCollage: FastSettings.isNeedCollage, isSpoiler: false, sort: .down, payAmount: nil)
    
    var state: PreviewSendingState {
        set {
            _state = newValue
        }
        get {
            return self._state
        }
    }
    
    fileprivate func updateWithSlowMode(_ slowMode: SlowMode?, urlsCount: Int) {
        self.slowMode = slowMode
    }
    
    
    
    private let disposable = MetaDisposable()
    private let theme: TelegramPresentationTheme
    
    required init(frame frameRect: NSRect, theme: TelegramPresentationTheme) {
        self.theme = theme
        self.textView = UITextView(frame: NSMakeRect(0, 0, 280, 34))
        super.init(frame: frameRect)
        
        tableView.getBackgroundColor = {
            .clear
        }
        
        textContainerView.layer?.masksToBounds = false
        
        backgroundColor = theme.colors.background
        
        closeButton.scaleOnClick = true
        
        closeButton.set(image: theme.icons.glass_close, for: .Normal)
        closeButton.setGlassEffect(size: NSMakeSize(36, 36))
        closeButton.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        closeButton.setAccessibilityLabel(strings().voiceOverCommonClose)
        
        titleView.userInteractionEnabled = false
        titleView.isSelectable = false
        
        actions.isSelected = false
        actions.scaleOnClick = true 
        actions.set(image: TelegramThemeHooks.shared.image(.iconChatActionsActive).precomposed(theme.colors.text), for: .Normal)
        actions.setGlassEffect(size: NSMakeSize(36, 36))
        actions.sizeToFit(.zero, NSMakeSize(36, 36), thatFit: true)
        actions.setAccessibilityLabel(strings().voiceOverCommonMore)
        actions.autohighlight = false
        actions.scaleOnClick = true
        
        tableView.getBackgroundColor = {
            .clear
        }
        
        
        let updateValue:((PreviewSendingState)->PreviewSendingState)->Void = { [weak self] f in
            guard let `self` = self else {
                return
            }
            self.stateValueInteractiveUpdate?(f(self.state))
        }
        
      
        closeButton.set(handler: { [weak self] _ in
            self?.controller?.close()
        }, for: .Click)
        
        headerView.layer?.masksToBounds = false
        
        headerView.addSubview(closeButton)
        headerView.addSubview(titleView)
        headerView.addSubview(actions)

        sendButton.autohighlight = false
        sendButton.scaleOnClick = true
        sendButton.set(image: theme.icons.send_message_large, for: .Normal)
        sendButton.set(background: theme.colors.accent, for: .Normal)
        sendButton.set(background: theme.colors.accent.withAlphaComponent(0.8), for: .Highlight)
        sendButton.sizeToFit(.zero, ChatInputSendButton.fieldSize, thatFit: true)
        sendButton.layer?.cornerRadius = ChatInputSendButton.fieldSize.height / 2
        sendButton.setAccessibilityLabel(strings().voiceOverMessageContextSend)

        emojiButton.highlightHovered = true
        emojiButton.canHighlight = false
        emojiButton.set(image: theme.icons.chatEntertainment, for: .Normal)
        emojiButton.setFrameSize(40, 40)
        emojiButton.setAccessibilityLabel(strings().voiceOverCommonEmoji)

        actionsContainerView.addSubview(sendButton)

        actionsContainerView.layer?.masksToBounds = false

        actionsContainerView.setFrameSize(sendButton.frame.width, 40)
        sendButton.centerY(x: 0)

        backgroundColor = theme.colors.background

        inputBox.layer?.masksToBounds = true
        inputBox.layer?.cornerRadius = 20

        let glass = LiquidGlassView(frame: .zero, cornerRadius: 20, hasShadow: true, hasBorder: true)
        glassTextEffect = glass
        inputBox.backgroundColor = .clear


        textView.interactions.max_height = 180
        textView.interactions.min_height = 40

        emojiButton.set(handler: { [weak self] control in
            self?.controller?.showEmoji(for: control)
        }, for: .Hover)

        sendButton.set(handler: { [weak self] _ in
            self?.controller?.send(false, via: .sendControl)
        }, for: .SingleClick)


        textView.setFrameSize(NSMakeSize(280, 34))


        if let glass = glassTextEffect {
            textContainerView.addSubview(glass)
        }
        textContainerView.addSubview(inputBox)
        inputBox.addSubview(textView)
        inputBox.addSubview(emojiButton)
        inputBox.addSubview(actionsContainerView)

        addSubview(tableView)
        addSubview(headerView)
        addSubview(forHelperView)
        addSubview(textContainerView)
        

        
        addSubview(draggingView)
        
        draggingView.isEventLess = true
        
        
        actions.contextMenu = { [weak self] in
            guard let self else {
                return nil
            }
            
            let canCollage = self.canCollage
            let canSpoiler = self.canSpoiler
            let totalCount = self.totalCount
            let newValue = self.state
                            
            let menu = ContextMenu()
            
            if options.contains(.media) {
                menu.addItem(ContextMenuItem(strings().previewSenderSendAsMedia, handler: {
                    if self.state.state != .media {
                        self.controller?.analyticsMediaJourney?.step(.selectMedia)
                    }
                    updateValue {
                        $0.withUpdatedState(.media)
                    }
                }, itemImage: newValue.state == .media ? MenuAnimation.menu_check_selected.value : nil))
            }
           
            menu.addItem(ContextMenuItem(strings().previewSenderSendAsFile, handler: {
                if self.state.state != .file {
                    self.controller?.analyticsMediaJourney?.step(.selectFile)
                }
                updateValue {
                    $0.withUpdatedState(.file)
                }
            }, itemImage: newValue.state == .file ? MenuAnimation.menu_check_selected.value : nil))
            if totalCount > 1 {
                menu.addItem(ContextMenuItem(strings().previewSenderArchive, handler: {
                    if self.state.state != .archive {
                        self.controller?.analyticsMediaJourney?.step(.selectArchive)
                    }
                    updateValue {
                        $0.withUpdatedState(.archive)
                    }
                }, itemImage: newValue.state == .archive ? MenuAnimation.menu_check_selected.value : nil))
            }
            if canCollage, totalCount > 1 {
                menu.addItem(ContextSeparatorItem())

                menu.addItem(ContextMenuItem(strings().previewSenderGrouped, handler: {
                    if !self.state.isCollage {
                        self.controller?.analyticsMediaJourney?.step(.selectGrouped)
                    }
                    updateValue {
                        $0.withUpdatedIsCollage(true)
                    }
                    FastSettings.isNeedCollage = true
                }, itemImage: newValue.isCollage ? MenuAnimation.menu_check_selected.value : nil))
                menu.addItem(ContextMenuItem(strings().previewSenderUngrouped, handler: {
                    if self.state.isCollage {
                        self.controller?.analyticsMediaJourney?.step(.selectUngrouped)
                    }
                    updateValue {
                        $0.withUpdatedIsCollage(false)
                    }
                    FastSettings.isNeedCollage = false
                }, itemImage: !newValue.isCollage ? MenuAnimation.menu_check_selected.value : nil))
            }
            if canSpoiler || state.state == .media {
                menu.addItem(ContextSeparatorItem())
            }
            
            
            if totalCount == 1, newValue.state == .media {
                if let medias = self.controller?.getMedias(), let media = medias.first as? TelegramMediaFile, let url = self.controller?.urls.first {
                    if media.isVideo {
                        
                        enum Action {
                            case upload
                            case change
                            case remove
                            var string: String {
                                switch self {
                                case .upload:
                                    return strings().previewSenderUploadVideoCover
                                case .change:
                                    return strings().previewSenderChangeVideoCover
                                case .remove:
                                    return strings().previewSenderRemoveVideoCover
                                }
                            }
                        }
                        
                        let action: Action
                        if media.videoCover == nil {
                            action = .upload
                        } else {
                            action = .change
                        }
                        
                        menu.addItem(ContextMenuItem(action.string, handler: { [weak self] in
                            self?.controller?.editVideoCover(for: url, media: media)
                        }, itemImage: MenuAnimation.menu_shared_media.value))
                        
                        if media.videoCover != nil {
                            menu.addItem(ContextMenuItem(Action.remove.string, handler: { [weak self] in
                                self?.controller?.removeVideoCover(for: url)
                            }, itemImage: MenuAnimation.menu_delete.value))
                        }
                    }
                }
            }

            if canSpoiler {
                menu.addItem(ContextMenuItem(!newValue.isSpoiler ? strings().previewSenderSpoilerTooltipEnable : strings().previewSenderSpoilerTooltipDisable, handler: {
                    self.controller?.analyticsMediaJourney?.step(.toggleSpoiler)
                    updateValue {
                        $0.withUpdatedIsSpoiler(!$0.isSpoiler)
                    }
                }, itemImage: MenuAnimation.menu_send_spoiler.value))
            }
            if state.state == .media, let peer = self.controller?.chatInteraction.peer {
                menu.addItem(ContextMenuItem(newValue.sortValue == .down ? strings().previewSenderMoveTextUp : strings().previewSenderMoveTextDown, handler: {
                    updateValue {
                        $0.withUpdatedSort($0.sort == .down ? .up : .down)
                    }
                }, itemImage: newValue.sortValue == .up ?  MenuAnimation.menu_sort_down.value : MenuAnimation.menu_sort_up.value))
                
                let cachedData = self.controller?.chatInteraction.presentation.cachedData as? CachedChannelData
                
                if peer.isChannel, cachedData?.flags.contains(.paidMediaAllowed) == true {
                    menu.addItem(ContextMenuItem(newValue.payAmount != nil ? strings().previewSenderRemovePaid : strings().previewSenderMakePaid, handler: { [weak self] in
                        self?.controller?.togglePaidContent()
                    }, itemImage: MenuAnimation.menu_paid.value))
                }
            }
            
            if state.state == .media {
                menu.addItem(ContextSeparatorItem())
                menu.addItem(ContextMenuItem(strings().generalSettingsSendLargePhotos, handler: { [weak self] in
                    FastSettings.sendLargePhotos(!FastSettings.sendLargePhotos)
                    if let window = self?.window as? Window {
                        showModalText(for: window, text: FastSettings.sendLargePhotos ? strings().generalSettingsSendLargePhotosTooltipEnabled : strings().generalSettingsSendLargePhotosTooltipDisabled)
                    }
                }, state: FastSettings.sendLargePhotos ? .on : nil, itemImage: MenuAnimation.menu_hd.value))
            }
            
            
            return menu
        }
        
        layout()
    }
    
    private var textInputSuggestionsView: InputSwapSuggestionsPanel?
    
    func updateTextInputSuggestions(_ files: [TelegramMediaFile], chatInteraction: ChatInteraction, range: NSRange, animated: Bool) {
        
        let context = chatInteraction.interactionContext
        
        if !files.isEmpty {
            let current: InputSwapSuggestionsPanel
            let isNew: Bool
            if let view = self.textInputSuggestionsView {
                current = view
                isNew = false
            } else {
                current = InputSwapSuggestionsPanel(inputView: self.textView, textContent: self.textView.scrollView.contentView, relativeView: self, window: context.window, context: context, presentation: self.theme, highlightRect: { [weak self] range, whole in
                    return self?.textView.highlight(for: range, whole: whole) ?? .zero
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
    
    deinit {
        disposable.dispose()
    }
    
    func textViewSize() -> (NSSize, CGFloat) {
        return inputTextViewSize(textView, width: textWidth)
    }

    func mediaSendFlightSource() -> ChatMediaSendFlightSource? {
        var rect: NSRect?
        tableView.enumerateVisibleViews(with: { rowView in
            for subview in rowView.subviews where subview is ChatMediaContentView && !subview.isHidden {
                let frame = self.tableView.convert(subview.bounds, from: subview)
                rect = rect.map { $0.union(frame) } ?? frame
            }
        })
        guard let rect else {
            return nil
        }
        return ChatMediaSendFlightSource(view: tableView, rect: rect.intersection(tableView.bounds), sourceLayer: tableView.layer)
    }
    
    var additionHeight: CGFloat {
        return max(40, textViewSize().0.height) + headerView.frame.height + 10
    }
    
    func updateHeight(_ height: CGFloat, _ animated: Bool) {
        
        let transition: ContainedViewLayoutTransition
        if animated {
            transition = .animated(duration: 0.2, curve: .easeOut)
        } else {
            transition = .immediate
        }
        
        self.updateLayout(size: NSMakeSize(self.frame.width, height), transition: transition)
    }
    
    func applyOptions(_ options:[PreviewOptions], count: Int, canCollage: Bool, canSpoiler: Bool) {
        
        self.canCollage = canCollage
        self.canSpoiler = canSpoiler
        self.options = options
        self.totalCount = count
        
        let title: String
        if self.state.state == .file {
            title = strings().peerMediaTitleSearchFilesOther(count)
        } else if self.state.state == .archive {
            title = strings().previewSenderTitleArchive
        } else {
            title = strings().peerMediaTitleSearchMediaOther(count)
        }
        
        let layout = TextViewLayout(.initialize(string: title, color: theme.colors.text, font: .medium(.text)))
        self.titleView.update(layout)
        
        if let controller, let sendPaidMessages = controller.chatInteraction.presentation.sendPaidMessageStars {
            let messagesCount = count
            let current: StarsSendActionView
            if let view = self.starsSendActionView {
                current = view
            } else {
                current = StarsSendActionView(frame: .zero)
                actionsContainerView.addSubview(current)
                self.starsSendActionView = current
            }
            current.update(price: sendPaidMessages.value * Int64(messagesCount), context: controller.chatInteraction.interactionContext, animated: false)
            
            current.setSingle(handler: { [weak self] _ in
                self?.sendButton.send(event: .SingleClick)
            }, for: .Click)
        } else if let view = starsSendActionView {
            performSubviewRemoval(view, animated: false, scale: true)
            self.starsSendActionView = nil
        }
        
        sendButton.isHidden = starsSendActionView != nil

        needsLayout = true
    }
    
    func updateRenderCancel(_ cancel: (() -> Void)?) {
        if let cancel {
            let current: ImageButton
            if let view = renderCancelButton {
                current = view
            } else {
                current = ImageButton()
                current.autohighlight = false
                current.scaleOnClick = true
                current.set(image: theme.icons.chatInlineDismiss, for: .Normal)
                current.frame = emojiButton.frame
                current.setAccessibilityLabel(strings().voiceOverCommonCancel)
                inputBox.addSubview(current)
                renderCancelButton = current
            }
            current.removeAllHandlers()
            current.set(handler: { _ in
                cancel()
            }, for: .Click)
            emojiButton.isHidden = true
        } else if let view = renderCancelButton {
            performSubviewRemoval(view, animated: true, scale: true)
            renderCancelButton = nil
            emojiButton.isHidden = false
        }
    }

    private static let fieldEdge: CGFloat = 8
    private static let textInsetX: CGFloat = 12

    private var fieldActionsWidth: CGFloat {
        let send = starsSendActionView ?? sendButton
        return ChatInputSendButton.fieldInset + send.frame.width + ChatInputSendButton.fieldTextGap + emojiButton.frame.width
    }

    var textWidth: CGFloat {
        return frame.width - PreviewSenderView.fieldEdge * 2 - PreviewSenderView.textInsetX - fieldActionsWidth
    }

    func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        let send = starsSendActionView ?? sendButton
        actionsContainerView.setFrameSize(send.frame.width, 40)
        send.centerY(x: 0)

        transition.updateFrame(view: headerView, frame: CGRect(origin: .zero, size: NSMakeSize(size.width, 50)))

        titleView.resize(size.width - closeButton.frame.width - actions.frame.width - 40)

        transition.updateFrame(view: titleView, frame: titleView.centerFrame())

        let bottomInset: CGFloat = 5

        let (textSize, textHeight) = textViewSize()
        let containerHeight = textSize.height

        let containerWidth = max(0, size.width - PreviewSenderView.fieldEdge * 2)
        let textContainerRect = NSMakeRect(PreviewSenderView.fieldEdge, size.height - containerHeight - bottomInset * 2, containerWidth, containerHeight)
        transition.updateFrame(view: textContainerView, frame: textContainerRect)

        let inputBoxFrame = NSMakeRect(0, 0, textContainerRect.width, textContainerRect.height)
        transition.updateFrame(view: inputBox, frame: inputBoxFrame)

        if let glass = glassTextEffect {
            transition.updateFrame(view: glass, frame: inputBoxFrame)
            glass.updateLayout(size: inputBoxFrame.size, transition: transition)
        }

        let actionsFrame = NSMakeRect(inputBoxFrame.width - ChatInputSendButton.fieldInset - actionsContainerView.frame.width, inputBoxFrame.height - actionsContainerView.frame.height, actionsContainerView.frame.width, actionsContainerView.frame.height)
        transition.updateFrame(view: actionsContainerView, frame: actionsFrame)

        let emojiFrame = NSMakeRect(actionsFrame.minX - ChatInputSendButton.fieldTextGap - emojiButton.frame.width, inputBoxFrame.height - emojiButton.frame.height, emojiButton.frame.width, emojiButton.frame.height)
        transition.updateFrame(view: emojiButton, frame: emojiFrame)
        if let renderCancelButton {
            transition.updateFrame(view: renderCancelButton, frame: emojiFrame)
        }

        let textInsetX = PreviewSenderView.textInsetX
        let textBoxWidth = max(0, emojiFrame.minX - textInsetX)
        let textBoxHeight = min(textHeight, inputBoxFrame.height)
        let textY = max(0, floor((inputBoxFrame.height - textBoxHeight) / 2))
        let textBoxFrame = NSMakeRect(textInsetX, textY, textBoxWidth, textBoxHeight)
        transition.updateFrame(view: textView, frame: textBoxFrame)
        textView.updateLayout(size: textBoxFrame.size, textHeight: textHeight, transition: transition)

        
        
        let height = size.height - additionHeight
        
        let listHeight = tableView.listHeight
        
        let tableRect: NSRect
        
        tableRect = NSMakeRect(0, headerView.frame.maxY - 6, frame.width, min(height, listHeight))
        
        transition.updateFrame(view: tableView, frame: tableRect)
        transition.updateFrame(view: draggingView, frame: size.bounds)
        
        transition.updateFrame(view: closeButton, frame: closeButton.centerFrameY(x: 10))
        
        transition.updateFrame(view: actions, frame: closeButton.centerFrameY(x: size.width - actions.frame.width - 10))
        
        
        transition.updateFrame(view: forHelperView, frame: textContainerView.frame)
        
        self.textInputSuggestionsView?.updateRect(transition: transition)
        
        if let messageEffect {
            transition.updateFrame(view: messageEffect, frame: CGRect(origin: NSMakePoint(textContainerView.frame.width - messageEffect.frame.width - 10, textContainerView.frame.height - messageEffect.frame.height - 5), size: messageEffect.frame.size))
        }
        

    }
    
    override func layout() {
        super.layout()
        self.updateLayout(size: self.frame.size, transition: .immediate)
    }
    
    
    func updateMessageEffect(_ messageEffect: ChatInterfaceMessageEffect?, interactions: ChatInteraction, animated: Bool) {
        let context = interactions.interactionContext
        if let messageEffect {
            if self.messageEffect?.view.animateLayer.fileId != messageEffect.effect.effectSticker.fileId.id {
                if let view = self.messageEffect {
                    performSubviewRemoval(view, animated: animated)
                }
                let current = InputMessageEffectView(account: interactions.interactionContext.account, file: messageEffect.effect.effectSticker._parse(), size: NSMakeSize(16, 16))
                current.userInteractionEnabled = true
                current.setFrameOrigin(NSMakePoint(textContainerView.frame.width - current.frame.width - 10, textContainerView.frame.height - current.frame.height - 5))
                
                let showMenu:(Control)->Void = { [weak interactions] control in
                    if let event = Control.currentInteractionEvent, let interactions = interactions {
                        let sendMenu = interactions.sendMessageMenu(true) |> deliverOnMainQueue
                        _ = sendMenu.startStandalone(next: { menu in
                            if let menu {
                                AppMenu.show(menu: menu, event: event, for: control)
                            }
                        })
                    }
                }

                current.set(handler: { control in
                    showMenu(control)
                }, for: .Down)
                
                current.set(handler: { control in
                    showMenu(control)
                }, for: .LongMouseDown)
                
 
                self.messageEffect = current
                textContainerView.addSubview(current)
                
                if let fromRect = messageEffect.fromRect {
                    let layer = InlineStickerItemLayer(account: context.account, inlinePacksContext: context.inlinePacksContext, emoji: .init(fileId: messageEffect.effect.effectSticker.fileId.id, file: messageEffect.effect.effectSticker._parse(), emoji: ""), size: current.frame.size)
                    
                    let toRect = current.convert(current.frame.size.bounds, to: nil)
                    
                    let from = fromRect.origin.offsetBy(dx: fromRect.width / 2, dy: fromRect.height / 2)
                    let to = toRect.origin.offsetBy(dx: toRect.width / 2, dy: toRect.height / 2)
                    
                    let completed: (Bool)->Void = { [weak self] _ in
                        DispatchQueue.main.async {
                            if let container = self?.messageEffect {
                                NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .default)
                                container.isHidden = false
                            }
                        }
                    }
                    current.isHidden = true
                    parabollicReactionAnimation(layer, fromPoint: from, toPoint: to, window: context.window, completion: completed)
                    
                    DispatchQueue.main.async {
                        interactions.update {
                            $0.updatedInterfaceState {
                                $0.withRemovedEffectRect()
                            }
                        }
                    }
                    
                    let messageEffect = messageEffect.effect
                    let file = messageEffect.effectSticker._parse()
                    let signal: Signal<(LottieAnimation, String)?, NoError>
                    
                    let animationSize = NSMakeSize(200, 200)
                                        
                    if let animation = messageEffect.effectAnimation?._parse() {
                        signal = context.account.postbox.mediaBox.resourceData(animation.resource) |> filter { $0.complete } |> take(1) |> map { data in
                            if data.complete, let data = data.read() {
                                return (LottieAnimation(compressed: data, key: .init(key: .bundle("_prem_effect_\(animation.fileId.id)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd), animation.stickerText ?? "")
                            } else {
                                return nil
                            }
                        }
                    } else {
                        if let effect = messageEffect.effectSticker._parse().premiumEffect {
                            signal = context.account.postbox.mediaBox.resourceData(effect.resource) |> filter { $0.complete } |> take(1) |> map { data in
                                if data.complete, let data = data.read() {
                                    return (LottieAnimation(compressed: data, key: .init(key: .bundle("_prem_effect_\(file.fileId.id)"), size: animationSize, backingScale: Int(System.backingScale), mirror: false), cachePurpose: .temporaryLZ4(.effect), playPolicy: .onceEnd), file.stickerText ?? "")
                                } else {
                                    return nil
                                }
                            }
                        } else {
                            signal = .single(nil)
                        }
                    }
                    _ = (signal |> deliverOnMainQueue).startStandalone(next: { value in
                        
                        if let animation = value?.0 {
                            let player = LottiePlayerView(frame: NSMakeRect(toRect.minX - animationSize.width / 2 - 50, toRect.minY - animationSize.height / 2 + 30, animationSize.width, animationSize.height))

                            animation.triggerOn = (LottiePlayerTriggerFrame.last, { [weak player] in
                                player?.removeFromSuperview()
                            }, {})
                            player.set(animation)
                            context.window.contentView?.addSubview(player)
                        }
                    })
                }
            }
        } else if let view = self.messageEffect {
            performSubviewRemoval(view, animated: animated)
            self.messageEffect = nil
        }
    }

    
    
    
    override func accessibilityChildren() -> [Any]? {
        guard TGUIKitAccessibility.isEnabled else {
            return super.accessibilityChildren()
        }
        return NSAccessibility.unignoredChildren(from: [headerView] + subviews.filter { $0 !== headerView })
    }

    required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }
}

private final class SenderPreviewArguments {
    let context: any AccountContextProtocol
    let theme: TelegramPresentationTheme
    let edit:(URL)->Void
    let paint: (URL)->Void
    let delete:(URL)->Void
    let reorder:(URL, URL) -> Void
    init(context: any AccountContextProtocol, theme: TelegramPresentationTheme, edit: @escaping(URL)->Void, paint: @escaping(URL)->Void, delete: @escaping(URL)->Void, reorder: @escaping(URL, URL) -> Void) {
        self.context = context
        self.theme = theme
        self.edit = edit
        self.paint = paint
        self.delete = delete
        self.reorder = reorder
    }
}

private struct PreviewState : Equatable {
    let urls:[URL]
    let medias:[Media]
    let currentState: PreviewSendingState
    let editedData: [URL : EditedImageData]
    let renderingPreviews: [URL : CGImage]
    init(urls: [URL], medias: [Media], currentState: PreviewSendingState, editedData: [URL : EditedImageData], renderingPreviews: [URL : CGImage] = [:]) {
        self.urls = urls
        self.medias = medias
        self.currentState = currentState
        self.editedData = editedData
        self.renderingPreviews = renderingPreviews
    }
    
    func withUpdatedEditedData(_ f:([URL : EditedImageData]) -> [URL : EditedImageData]) -> PreviewState {
        return PreviewState(urls: self.urls, medias: self.medias, currentState: self.currentState, editedData: f(self.editedData), renderingPreviews: self.renderingPreviews)
    }
    func withUpdatedRenderingPreviews(_ f:([URL : CGImage]) -> [URL : CGImage]) -> PreviewState {
        return PreviewState(urls: self.urls, medias: self.medias, currentState: self.currentState, editedData: self.editedData, renderingPreviews: f(self.renderingPreviews))
    }
    func apply(transition: UpdateTransition<Media>, urls:[URL], state: PreviewSendingState) -> PreviewState {
        var medias:[Media] = self.medias
        for rdx in transition.deleted.reversed() {
            medias.remove(at: rdx)
        }
        for (idx, media) in transition.inserted {
            medias.insert(media, at: idx)
        }
        for (idx, item) in transition.updated {
            medias[idx] = item
        }
        
        return PreviewState(urls: urls, medias: medias, currentState: state, editedData: self.editedData, renderingPreviews: self.renderingPreviews)
    }
}
private func == (lhs: PreviewState, rhs: PreviewState) -> Bool {
    if lhs.medias.count != rhs.medias.count {
        return false
    } else {
        for i in 0 ..< lhs.medias.count {
            if !lhs.medias[i].isEqual(to: rhs.medias[i]) {
                return false
            }
        }
    }
    return lhs.urls == rhs.urls && lhs.currentState == rhs.currentState && lhs.editedData == rhs.editedData && lhs.renderingPreviews == rhs.renderingPreviews
}


private enum PreviewEntryId : Hashable {
    static func == (lhs: PreviewEntryId, rhs: PreviewEntryId) -> Bool {
        switch lhs {
        case let .media(lhsMedia):
            if case let .media(rhsMedia) = rhs {
                if lhsMedia.isEqual(to: rhsMedia) {
                    return true
                }
                if let lhsId = lhsMedia.id, let rhsId = rhsMedia.id {
                    let successors = previewPlaceholderSuccessors.with { $0 }
                    return successors[lhsId] == rhsId || successors[rhsId] == lhsId
                }
                return false
            } else {
                return false
            }
        case let .mediaGroup(index):
            if case .mediaGroup(index) = rhs {
                return true
            } else {
                return false
            }
        case let .section(index):
            if case .section(index) = rhs {
                return true
            } else {
                return false
            }
        case .archive:
            if case .archive = rhs {
                return true
            } else {
                return false
            }
        }
    }
    
    func hash(into hasher: inout Hasher) {
        
    }
    
    case media(Media)
    case mediaGroup(Int)
    case archive
    case section(Int)
}

private enum PreviewEntry : Comparable, Identifiable {
    case section(Int)
    case media(index: Int, sectionId: Int, url: URL, media: Media, isSpoiler: Bool, payAmount: Int64?, renderingPreview: CGImage?)
    case mediaGroup(index: Int, sectionId: Int, urls: [URL], messages: [Message], isSpoiler: Bool, payAmount: Int64?, renderingPreviews: [URL : CGImage])
    case archive(index: Int, sectionId: Int, urls: [URL], media: Media)
    var stableId: PreviewEntryId {
        switch self {
        case let .section(sectionId):
            return .section(sectionId)
        case let .media(_, _, _, media, _, _, _):
            return .media(media)
        case let .mediaGroup(index, _, _, _, _, _, _):
            return .mediaGroup(index)
        case .archive:
            return .archive
        }
    }
    
    var index: Int {
        switch self {
        case let .section(sectionId):
            return (sectionId + 1) * 1000 - sectionId
        case let .media(index, sectionId, _, _, _, _, _):
            return (sectionId * 1000) + index
        case let .mediaGroup(index, sectionId, _, _, _, _, _):
            return (sectionId * 1000) + index
        case let .archive(index, sectionId, _, _):
            return (sectionId * 1000) + index
        }
    }
    
    func item(arguments: SenderPreviewArguments, state: PreviewState, initialSize: NSSize) -> TableRowItem {
        switch self {
        case .section:
            return GeneralRowItem(initialSize, height: 20, stableId: stableId)
        case let .media(_, _, url, media, isSpoiler, payAmount, renderingPreview):
            return MediaPreviewRowItem(initialSize, media: media, context: arguments.context, theme: arguments.theme, editedData: state.editedData[url], isSpoiler: isSpoiler, payAmount: payAmount, renderingPreview: renderingPreview, edit: {
                arguments.edit(url)
            }, paint: {
                arguments.paint(url)
            }, delete: {
                arguments.delete(url)
            })
        case let .archive(_, _, _, media):
            return MediaPreviewRowItem(initialSize, media: media, context: arguments.context, theme: arguments.theme, editedData: nil, isSpoiler: false, payAmount: nil, edit: {
              //  arguments.edit(url)
            }, delete: {
              // arguments.delete(url)
            })
        case let .mediaGroup(_, _, urls, messages, isSpoiler, payAmount, renderingPreviews):
            return MediaGroupPreviewRowItem(initialSize, messages: messages, urls: urls, editedData: state.editedData, renderingPreviews: renderingPreviews, isSpoiler: isSpoiler, payAmount: payAmount, edit: { url in
                arguments.edit(url)
            }, paint: { url in
                arguments.paint(url)
            }, delete: { url in
                arguments.delete(url)
            }, context: arguments.context, reorder: { from, to in
                arguments.reorder(from, to)
            })
        }
    }
    
}
private func == (lhs: PreviewEntry, rhs: PreviewEntry) -> Bool {
    switch lhs {
    case let .media(index, sectionId, url, lhsMedia, spoiler, payAmount, renderingPreview):
        if case .media(index, sectionId, url, let rhsMedia, spoiler, payAmount, renderingPreview) = rhs {
            return lhsMedia.isEqual(to: rhsMedia)
        } else {
            return false
        }
    case let .archive(index, sectionId, urls, lhsMedia):
        if case .archive(index, sectionId, urls, let rhsMedia) = rhs {
            return lhsMedia.isEqual(to: rhsMedia)
        } else {
            return false
        }
    case let .mediaGroup(index, sectionId, url, lhsMessages, spoiler, payAmount, renderingPreviews):
        if case .mediaGroup(index, sectionId, url, let rhsMessages, spoiler, payAmount, renderingPreviews) = rhs {
            if lhsMessages.count != rhsMessages.count {
                return false
            } else {
                for i in 0 ..< lhsMessages.count {
                    if !isEqualMessages(lhsMessages[i], rhsMessages[i]) {
                        return false
                    }
                }
                return true
            }
        } else {
            return false
        }
    case let .section(section):
        if case .section(section) = rhs {
            return true
        } else {
            return false
        }
    }
}
private func < (lhs: PreviewEntry, rhs: PreviewEntry) -> Bool {
    return lhs.index < rhs.index
}

private func previewMediaEntries( _ state: PreviewState) -> [PreviewEntry] {
    
    var entries: [PreviewEntry] = []
    var index: Int = 0
    
    let sectionId: Int = 0
    
    switch state.currentState.state {
    case .archive:
        assert(state.medias.count == 1)
        entries.append(.archive(index: index, sectionId: sectionId, urls: state.urls, media: state.medias[0]))
    case .media:
        if state.currentState.isCollage {
            var messages: [Message] = []
            for (i, media) in state.medias.enumerated() {
                messages.append(Message(media, stableId: UInt32(i), messageId: MessageId(peerId: PeerId(0), namespace: 0, id: MessageId.Id(i))))
            }
            let collages = messages.chunks(10)
            for collage in collages {
                let urls = collage.map { state.urls[Int($0.id.id)] }
                entries.append(.mediaGroup(index: index, sectionId: sectionId, urls: urls, messages: collage, isSpoiler: state.currentState.isSpoiler, payAmount: state.currentState.payAmount, renderingPreviews: state.renderingPreviews))
                index += 1
            }
        } else {
            for (i, media) in state.medias.enumerated() {
                entries.append(.media(index: index, sectionId: sectionId, url: state.urls[i], media: media, isSpoiler: state.currentState.isSpoiler, payAmount: state.currentState.payAmount, renderingPreview: state.renderingPreviews[state.urls[i]]))
                index += 1
            }
        }
    case .file:
        for (i, media) in state.medias.enumerated() {
            entries.append(.media(index: index, sectionId: sectionId, url: state.urls[i], media: media, isSpoiler: false, payAmount: state.currentState.payAmount, renderingPreview: nil))
            index += 1
        }
    }
    
    return entries
}


fileprivate func prepareTransition(left:[AppearanceWrapperEntry<PreviewEntry>], right: [AppearanceWrapperEntry<PreviewEntry>], state: PreviewState, arguments: SenderPreviewArguments, animated: Bool, initialSize:NSSize) -> TableUpdateTransition {
    let (removed, inserted, updated) = proccessEntriesWithoutReverse(left, right: right) { entry -> TableRowItem in
        return entry.entry.item(arguments: arguments, state: state, initialSize: initialSize)
    }
    return TableUpdateTransition(deleted: removed, inserted: inserted, updated: updated, animated: animated, grouping: true)
}

private enum PreviewMediaId : Hashable {
    case container(MediaSenderContainer)

    func hash(into hasher: inout Hasher) {
        
    }
    
}

private final class PreviewMedia : Comparable, Identifiable {
    
    static func < (lhs: PreviewMedia, rhs: PreviewMedia) -> Bool {
        return lhs.index < rhs.index
    }
    static func == (lhs: PreviewMedia, rhs: PreviewMedia) -> Bool {
        return lhs.container == rhs.container && lhs.isCollage == rhs.isCollage && lhs.customPreview == rhs.customPreview
    }
    let container: MediaSenderContainer
    let index: Int
    let isCollage: Bool
    private(set) var media: Media?
    let customPreview: String?
    init(container: MediaSenderContainer, index: Int, media: Media?, isCollage: Bool, customPreview: String?) {
        self.container = container
        self.index = index
        self.media = media
        self.isCollage = isCollage
        self.customPreview = customPreview
    }
    

    
    var stableId: PreviewMediaId {
        return .container(container)
    }
    
    func generateMedia(account: Account, isSecretRelated: Bool, isCollage: Bool, customPreview: String?, runQueue: Queue? = resourcesQueue) -> Media {
        
//        if let media = self.media {
//            return media
//        }
        
        let semaphore = DispatchSemaphore(value: 0)
        var generated: Media!
        
        if let container = container as? ArchiverSenderContainer {
            for url in container.files {
                try? FileManager.default.copyItem(atPath: url.path, toPath: container.path + "/" + url.path.nsstring.lastPathComponent)
            }
        }
        
        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: runQueue).start(next: { media, path in
            generated = media
            semaphore.signal()
        })
        semaphore.wait()
        
        self.media = generated
        
        return generated
    }
    
    func prepareFinalMedia(account: Account, isSecretRelated: Bool, isCollage: Bool, customPreview: String?, randomId: Int64) -> Media {
        var generated: Media!
        _ = Sender.generateMedia(for: container, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: customPreview, runQueue: nil, preferredRandomId: randomId).start(next: { media, _ in
            generated = media
        })
        return generated
    }
    
    func makePlaceholder(resource: TelegramMediaResource) -> (Media, Int64)? {
        if container.isFile || container is ArchiverSenderContainer || container is VoiceSenderContainer || container is VideoMessageSenderContainer {
            return nil
        }
        let url = URL(fileURLWithPath: container.path)
        guard previewPlaceholderExtensions.contains(url.pathExtension.lowercased()) else {
            return nil
        }
        let mimeType = MIMEType(container.path)
        guard mimeType.hasPrefix("image/"), !mimeType.hasPrefix("image/webp"), !mimeType.hasSuffix("gif") else {
            return nil
        }
        guard let source = remoteImageSourceCreateWithURL(url as CFURL, nil), remoteImageSourceGetCount(source) == 1, let properties = remoteImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any], let pixelWidth = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let pixelHeight = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, pixelWidth > 0, pixelHeight > 0 else {
            return nil
        }
        let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue ?? 1
        guard orientation >= 1 && orientation <= 8 else {
            return nil
        }
        let dimension = FastSettings.photoDimension
        var size = orientation >= 5 ? CGSize(width: pixelHeight, height: pixelWidth) : CGSize(width: pixelWidth, height: pixelHeight)
        let longest = max(size.width, size.height)
        if longest > dimension {
            size = CGSize(width: max(1, (size.width * dimension / longest).rounded()), height: max(1, (size.height * dimension / longest).rounded()))
        }
        guard size.width / 10 < size.height - 2, size.height >= 42 else {
            return nil
        }
        var randomId: Int64 = 0
        arc4random_buf(&randomId, 8)
        var placeholderId: Int64 = 0
        arc4random_buf(&placeholderId, 8)
        let placeholder = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: placeholderId), representations: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(size), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [])
        return (placeholder, randomId)
    }
}

private let previewPlaceholderExtensions: Set<String> = ["jpg", "jpeg", "jpe", "jfif", "png", "heic", "heif"]
private let previewPlaceholderResources = Atomic<[UInt32: LocalFileReferenceMediaResource]>(value: [:])
private let previewPlaceholderSuccessors = Atomic<[MediaId: MediaId]>(value: [:])

private func schedulePreviewPreparedMedias(_ apply: @escaping () -> Void, attempt: Int = 0) {
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: {
        if NSEvent.pressedMouseButtons != 0 && attempt < 40 {
            schedulePreviewPreparedMedias(apply, attempt: attempt + 1)
        } else {
            prepareQueue.async(apply)
        }
    })
}

private func isPreviewPlaceholder(_ media: Media) -> Bool {
    guard let image = media as? TelegramMediaImage, image.representations.count == 1, let resource = image.representations.first?.resource as? LocalFileReferenceMediaResource else {
        return false
    }
    return previewPlaceholderResources.with { resources in
        return resources.values.contains(where: { $0.randomId == resource.randomId && $0.localFilePath == resource.localFilePath })
    }
}

private func writePreviewPlaceholderImage(color: NSColor, path: String) -> Bool {
    guard let image = generateImage(NSMakeSize(8, 8), contextGenerator: { size, ctx in
        ctx.setFillColor(color.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))
    }, opaque: true, scale: 1.0) else {
        return false
    }
    guard let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: path) as CFURL, "public.png" as CFString, 1, nil) else {
        return false
    }
    CGImageDestinationAddImage(destination, image, nil)
    return CGImageDestinationFinalize(destination)
}

private func previewPlaceholderResource(color: NSColor) -> TelegramMediaResource? {
    let key = color.argb
    let path = NSTemporaryDirectory() + "tg_preview_placeholder_\(key).png"
    if let current = previewPlaceholderResources.with({ $0[key] }) {
        if !FileManager.default.fileExists(atPath: path) {
            _ = writePreviewPlaceholderImage(color: color, path: path)
        }
        return current
    }
    guard writePreviewPlaceholderImage(color: color, path: path) else {
        return nil
    }
    var randomId: Int64 = 0
    arc4random_buf(&randomId, 8)
    let resource = LocalFileReferenceMediaResource(localFilePath: path, randomId: randomId, isUniquelyReferencedTemporaryFile: false)
    return previewPlaceholderResources.modify { current in
        var current = current
        if current[key] == nil {
            current[key] = resource
        }
        return current
    }[key]
}

private struct PreviewMediaPreparation {
    let item: PreviewMedia
    let placeholder: Media
    let randomId: Int64
    let isCollage: Bool
}


func canEditPreviewVideo(_ media: Media) -> Bool {
    guard let file = media as? TelegramMediaFile, file.isVideo, !file.isInstantVideo else {
        return false
    }
    return file.resource is LocalFileVideoMediaResource
}

private func previewMedias(containers:[MediaSenderContainer], savedState: [PreviewMedia]?, isCollage: Bool, previews: [String: String]) -> [PreviewMedia] {
    var index: Int = 0
    var result:[PreviewMedia] = []
    for container in containers {
        let found = savedState?.first(where: {$0.stableId == .container(container)})
        result.append(PreviewMedia(container: container, index: index, media: found?.media, isCollage: isCollage, customPreview: previews[container.path]))
        index += 1
    }
    return result
}


private func prepareMedias(left: [PreviewMedia], right: [PreviewMedia], isSecretRelated: Bool, isCollage: Bool, account: Account, placeholderResource: TelegramMediaResource?) -> (UpdateTransition<Media>, [PreviewMediaPreparation]) {
    let (removed, insertedItems, updatedItems) = proccessEntriesWithoutReverse(left, right: right, { item in
        return item
    })
    let leftIds = Set(left.map { $0.stableId })
    var pending: [PreviewMedia] = []
    var pendingIds = Set<PreviewMediaId>()
    var placeholders: [PreviewMediaId: Media] = [:]
    var preparations: [PreviewMediaPreparation] = []
    for (_, item) in insertedItems + updatedItems {
        if pendingIds.insert(item.stableId).inserted {
            if let placeholderResource = placeholderResource, !leftIds.contains(item.stableId), let (placeholder, randomId) = item.makePlaceholder(resource: placeholderResource) {
                placeholders[item.stableId] = placeholder
                preparations.append(PreviewMediaPreparation(item: item, placeholder: placeholder, randomId: randomId, isCollage: isCollage))
            } else {
                pending.append(item)
            }
        }
    }
    var generated = generatePreviewMedias(pending, account: account, isSecretRelated: isSecretRelated, isCollage: isCollage)
    for (id, placeholder) in placeholders {
        generated[id] = placeholder
    }
    let inserted = insertedItems.map { ($0.0, generated[$0.1.stableId]!) }
    let updated = updatedItems.map { ($0.0, generated[$0.1.stableId]!) }
    return (UpdateTransition(deleted: removed, inserted: inserted, updated: updated), preparations)
}

private let previewMediaQueues = (0 ..< min(4, max(1, ProcessInfo.processInfo.activeProcessorCount / 2))).map {
    DispatchQueue(label: "PreviewSender.media.\($0)", qos: .userInitiated)
}

private func generatePreviewMedias(_ items: [PreviewMedia], account: Account, isSecretRelated: Bool, isCollage: Bool) -> [PreviewMediaId: Media] {
    let concurrency = previewMediaQueues.count
    if items.count < 2 || concurrency < 2 || items.contains(where: { $0.container is ArchiverSenderContainer }) {
        var result: [PreviewMediaId: Media] = [:]
        for item in items {
            result[item.stableId] = item.generateMedia(account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: item.customPreview)
        }
        return result
    }
    let lock = NSLock()
    var result: [PreviewMediaId: Media] = [:]
    let limiter = DispatchSemaphore(value: concurrency)
    let group = DispatchGroup()
    for (index, item) in items.enumerated() {
        limiter.wait()
        group.enter()
        previewMediaQueues[index % concurrency].async {
            let media = item.generateMedia(account: account, isSecretRelated: isSecretRelated, isCollage: isCollage, customPreview: item.customPreview, runQueue: nil)
            lock.lock()
            result[item.stableId] = media
            lock.unlock()
            limiter.signal()
            group.leave()
        }
    }
    group.wait()
    return result
}

private struct UrlAndState : Equatable {
    let urls:[URL]
    let state: PreviewSendingState
    let previews: [String : String]
    init(_ urls:[URL], _ state: PreviewSendingState, previews: [String : String]) {
        self.urls = urls
        self.state = state
        self.previews = previews
    }
}


public class PreviewSenderController: ModalViewController, Notifable {
    private var mediaJourney: AnalyticsMediaJourney?
    public var analyticsMediaJourney: AnalyticsMediaJourney? {
        get {
            mediaJourney?.restrict(to: analyticsContext ?? Analytics.shared.unresolvedContext())
            return mediaJourney
        }
        set {
            if mediaJourney !== newValue { mediaJourney?.discard() }
            newValue?.restrict(to: analyticsContext ?? Analytics.shared.unresolvedContext())
            mediaJourney = newValue
        }
    }

    public override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        analyticsMediaJourney?.previewShown()
    }
   
    private let pendingActions = PreviewSenderPendingActions()

    private func capturePendingAction() -> () -> Bool {
        let previewAction = pendingActions.capture()
        let chatAction = chatInteraction.captureDeferredSendAction()
        return { previewAction() && chatAction.takeIfCurrent() }
    }

    private var sendSourceValidation: (() -> Bool)?

    public func bindSendSourceValidation(_ isCurrent: @escaping () -> Bool) -> Bool {
        guard sendSourceValidation == nil, !pendingActions.isClosed, !sent else { return false }
        sendSourceValidation = isCurrent
        return true
    }

    private func validateSendSource() -> Bool {
        guard sendSourceValidation?() != false else {
            sendSourceValidation = { false }
            analyticsMediaJourney?.discard()
            return false
        }
        return true
    }

    private func startRenderingEdit(cancel: @escaping () -> Void) {
        isRenderingEdit = true
        renderCancelDisposable.set((Signal<Void, NoError>.single(Void()) |> delay(2.0, queue: .mainQueue())).start(next: { [weak self] in
            self?.genericView.updateRenderCancel(cancel)
        }))
    }

    private func finishRenderingEdit(applied: Bool) {
        guard isRenderingEdit else { return }
        isRenderingEdit = false
        renderCancelDisposable.set(nil)
        genericView.updateRenderCancel(nil)
        if applied {
            flushPendingRenderSend()
        } else if pendingRenderSend != nil {
            pendingRenderSend = nil
            genericView.sendButton.alphaValue = 1.0
            genericView.sendButton.shake(beep: false)
        }
    }

    private func flushPendingRenderSend() {
        guard !isRenderingEdit, let pending = pendingRenderSend, getMediaUrls() == urls, !getMedias().contains(where: isPreviewPlaceholder) else { return }
        pendingRenderSend = nil
        genericView.sendButton.alphaValue = 1.0
        pending()
    }

    private func capturePendingSendAction() -> () -> Bool {
        let pendingAction = capturePendingAction()
        return { [weak self] in
            guard let self, self.validateSendSource() else { return false }
            return pendingAction()
        }
    }

    private var lockInteractiveChanges: Bool = false
    private var _urls:[URL] = []
    private var senderOptionsCache: (key: [String], value: [PreviewOptions])?
    private let senderOptionsDisposable = MetaDisposable()
    private var senderOptionsPending = false
    
    private func senderOptionsKey(_ urls: [URL]) -> [String] {
        return urls.map { url -> String in
            var info = stat()
            guard stat(url.path, &info) == 0 else {
                return "\(url.path)|missing"
            }
            return "\(url.path)|\(info.st_ino)|\(info.st_size)|\(info.st_mtimespec.tv_sec).\(info.st_mtimespec.tv_nsec)|\(info.st_ctimespec.tv_sec).\(info.st_ctimespec.tv_nsec)"
        }
    }

    private func cachedSenderOptions(_ urls: [URL]) -> [PreviewOptions] {
        guard let cached = senderOptionsCache, cached.key == senderOptionsKey(urls) else { return [.file] }
        return cached.value
    }

    private func prepareSenderOptions(_ urls: [URL], completion: @escaping ([PreviewOptions]) -> Void) {
        let key = senderOptionsKey(urls)
        if let cached = senderOptionsCache, cached.key == key {
            senderOptionsDisposable.set(nil)
            senderOptionsPending = false
            completion(cached.value)
            return
        }
        senderOptionsPending = true
        genericView.sendButton.isEnabled = false
        let options: Signal<[PreviewOptions], NoError> = Signal { subscriber in
            subscriber.putNext(takeSenderOptions(for: urls))
            subscriber.putCompletion()
            return EmptyDisposable
        } |> runOn(prepareQueue) |> deliverOnMainQueue
        senderOptionsDisposable.set(options.start(next: { [weak self] value in
            guard let self, !self.pendingActions.isClosed, !self.sent, self.urls == urls else { return }
            guard self.senderOptionsKey(urls) == key else {
                self.prepareSenderOptions(urls, completion: completion)
                return
            }
            self.senderOptionsCache = (key: key, value: value)
            self.senderOptionsPending = false
            self.genericView.sendButton.isEnabled = !self.getMedias().contains(where: isPreviewPlaceholder)
            completion(value)
        }))
    }
    
    var getMedias:()->[Media] = { return [] }
    private var getMediaUrls: () -> [URL] = { return [] }
    var updateCustomPreview:(String, String?)->Void = { _, _ in }

    fileprivate var previews: [String: String] = [:] {
        didSet {
            if previews != oldValue { pendingActions.invalidate() }
            self.urlsAndStateValue.set(UrlAndState(_urls, self.genericView.state, previews: self.previews))
        }
    }
    
    fileprivate var urls:[URL] {
        set {
            let uniqueUrls = newValue.uniqueElements
            if _urls != uniqueUrls { pendingActions.invalidate() }
            _urls = uniqueUrls
            attachmentEdits.update(_urls)
            prepareSenderOptions(uniqueUrls) { [weak self] options in
                guard let self else { return }
                var canCollage: Bool = canCollagesFromUrl(self.urls)
                if self.genericView.state.state == .media {
                    canCollage = canCollage && options == [.media]
                }
                if !lockInteractiveChanges {
                    if self.genericView.state.isCollage, !canCollage {
                        self.genericView.state = self.genericView.state.withUpdatedIsCollage(false)
                    }
                }
                self.genericView.updateWithSlowMode(chatInteraction.presentation.slowMode, urlsCount: self.urls.count)
                self.urlsAndStateValue.set(UrlAndState(self.urls, self.genericView.state, previews: self.previews))
            }
        }
        get {
            return _urls
        }
    }
    
    fileprivate let urlsAndStateValue:ValuePromise<UrlAndState> = ValuePromise(ignoreRepeated: true)
    
    
    private let context:any AccountContextProtocol
    let chatInteraction:ChatInteraction
    private let disposable = MetaDisposable()
    private let emoji: PreviewSenderEmojiesController
    private var cachedMedia:[PreviewSendingState: (media: [Media], items: [TableRowItem])] = [:]
    private var sent: Bool = false
    private let pasteDisposable = MetaDisposable()
    private let richTextImportDisposable = ChatDocumentPasteCoordinator()
    private let pasteActions = PreviewSenderPendingActions()
    
    private let inputSwapDisposable = MetaDisposable()
    private var temporaryInputState: ChatTextInputState?
    private var initialCaptionState = ChatTextInputState()
    private var contextQueryState: (ChatPresentationInputQuery?, Disposable)?
    private let inputContextHelper: InputContextHelper
    private let inputInteraction:PreviewContextInteraction = PreviewContextInteraction()
    private let contextChatInteraction: ChatInteraction
    private let editorDisposable = MetaDisposable()
    private var isRenderingEdit = false
    private var pendingRenderSend: (() -> Void)?
    fileprivate var agentCaptionBypass = false
    fileprivate var agentCaption: (token: Int, disposable: MetaDisposable, glow: ChatAgentGlow?)?
    fileprivate var agentCaptionToken = 0
    private let renderCancelDisposable = MetaDisposable()
    private let attachmentEdits = PreviewSenderAttachmentEdits()
    private let archiverStatusesDisposable = MetaDisposable()
    private var archiveStatuses: [ArchiveSource : ArchiveStatus] = [:]
    private var genericView:PreviewSenderView {
        return self.view as! PreviewSenderView
    }
    
    public override var responderPriority: HandlerPriority {
        return .modal
    }
    
    private var sendCurrentMedia:((Bool, ChatInteraction.Schedule?, Bool?, AnalyticsMediaJourney.Spec.SubmitVia)->Void)? = nil
    private let placeholderSuccessorIds = Atomic<[MediaId: MediaId]>(value: [:])
    private let mediaPreparationQueues: [OperationQueue] = previewMediaQueues.map { worker in
        let queue = OperationQueue()
        queue.maxConcurrentOperationCount = 1
        queue.qualityOfService = .userInitiated
        queue.underlyingQueue = worker
        return queue
    }
    private var runEditor:((URL, Bool)->Void)? = nil
    private var editedVideos: [URL: EditedVideoData] = [:]
    private var insertAdditionUrls:(([URL], AnalyticsMediaJourney.Spec.Step) -> Void)? = nil
    
    private let animated: Atomic<Bool> = Atomic(value: false)

    private func updateSize(_ width: CGFloat, animated: Bool) {
        
        if let contentSize = context.window.contentView?.frame.size {
            
            var listHeight = genericView.tableView.listHeight
            if let inputQuery = inputInteraction.state.inputQueryResult {
                switch inputQuery {
                case let .emoji(emoji, _, _):
                    if !emoji.isEmpty {
                        listHeight = listHeight > 0 ? max(40, listHeight) : 0
                    }
                default:
                    //listHeight = listHeight > 0 ? max(150, listHeight) : 0
                    break
                }
            }
            
            let height = listHeight + genericView.additionHeight

            
            self.modal?.resize(with: NSMakeSize(width, min(contentSize.height - 70, height)), animated: animated)
            
        }
    }
  
    public override var dynamicSize: Bool {
        return true
    }
    
    public override func draggingItems(for pasteboard: NSPasteboard) -> [DragItem] {
        
        guard !pendingActions.isClosed, !sent else { return [] }
        let dropAction = chatInteraction.captureDeferredSendAction()
        if let types = pasteboard.types, types.contains(.kFilenames) {
            let list = pasteboard.propertyList(forType: .kFilenames) as? [String]
            if let list = list {
                return [DragItem(title: strings().previewDraggingAddItemsOther(list.count), desc: "", handler: { [weak self] in
                    guard let self, !self.pendingActions.isClosed, !self.sent, dropAction.takeIfCurrent() else { return }
                    self.insertAdditionUrls?(list.map({URL(fileURLWithPath: $0)}), .addDrop)
                    
                })]
            }
        }
        return []
    }
    
    public override func returnKeyAction() -> KeyHandlerResult {
        if let currentEvent = NSApp.currentEvent {
            let hasMarkedText = genericView.textView.inputView.hasMarkedText()
            if FastSettings.checkSendingAbility(for: currentEvent), didSetReady, !hasMarkedText {
                send(false, via: currentEvent.modifierFlags.contains(.command) ? .cmdEnter : .enter)
                return .invoked
            }
        }
        return .invokeNext
    }
    
    public override func close(animationType: ModalAnimationCloseBehaviour = .common) {
        guard !pendingActions.isClosed, !sent else { return }
        
        let currentCaptionState = self.genericView.textView.inputTextState.textInputState().withUpdatedRange(0..<0)
        if self.initialCaptionState != currentCaptionState {
            analyticsMediaJourney?.step(.openConfirmation)
            let childAction = PreviewSenderChildAction(context: analyticsContext ?? Analytics.shared.unresolvedContext(), isCurrent: capturePendingAction())
            verifyAlert_button(for: context.window, header: strings().mediaSenderDiscardChangesHeader, information: strings().mediaSenderDiscardChangesText, ok: strings().mediaSenderDiscardChangesOK, successHandler: { [weak self] _ in
                childAction.resolve { self?.closeModal() }
            }, cancelHandler: { [weak self] in
                childAction.resolve { self?.analyticsMediaJourney?.step(.cancelConfirmation) }
            }, onDeinit: {
                childAction.dismissed()
            })
        } else {
            self.closeModal()
        }
    }
    
    fileprivate func closeModal() {
        guard !pendingActions.isClosed else { return }
        pendingActions.close()
        if !sent {
            analyticsMediaJourney?.cancel()
        }
        // A send transforms the preview into a message, so it must NOT morph back onto the attach button
        // (that reads as a cancel); only an actual cancel/discard morphs back.
        super.close(animationType: self.sent ? .noMorph : .common)
    }
    
    func send(_ silent: Bool, atDate: ChatInteraction.Schedule? = nil, asSpoiler: Bool? = nil, via: AnalyticsMediaJourney.Spec.SubmitVia = .unknown) {
        guard !pendingActions.isClosed, !sent else { return }
        guard validateSendSource() else {
            self.genericView.sendButton.shake(beep: false)
            return
        }
        if isRenderingEdit || getMediaUrls() != urls {
            pendingRenderSend = { [weak self] in
                self?.send(silent, atDate: atDate, asSpoiler: asSpoiler)
            }
            genericView.sendButton.alphaValue = 0.5
            return
        }
        if beginAgentCaption(resend: { [weak self] in
            self?.send(silent, atDate: atDate, asSpoiler: asSpoiler, via: via)
        }) {
            return
        }
        pendingActions.invalidate()
        analyticsMediaJourney?.retrySubmissionIfBlocked()
        if self.getMedias().contains(where: isPreviewPlaceholder) {
            analyticsMediaJourney?.submissionBlocked(.preparation)
            self.genericView.sendButton.shake(beep: false)
            return
        }
        
        let text = self.genericView.textView.string().trimmed
        let context = self.context
        if context.isPremium {
            if text.length > context.premiumLimits.caption_length_limit_premium {
                analyticsMediaJourney?.submissionBlocked(.captionLimit)
                let childAction = PreviewSenderChildAction(context: analyticsContext ?? Analytics.shared.unresolvedContext(), isCurrent: capturePendingAction())
                alert(for: chatInteraction.interactionContext.window, info: strings().chatInputErrorMessageTooLongOther(text.length - Int(context.premiumLimits.caption_length_limit_premium)), completion: {
                    childAction.resolve {}
                }, onDeinit: {
                    childAction.dismissed()
                })
                return
            }
        } else {
            if text.length > context.premiumLimits.caption_length_limit_default {
                analyticsMediaJourney?.submissionBlocked(.captionLimit)
                let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
                let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
                verifyAlert_button(for: context.window, information: strings().chatInputErrorMessageTooLongOther(text.length - Int(context.premiumLimits.caption_length_limit_default)), ok: strings().alertOK, cancel: "", option: strings().premiumGetPremiumDouble, successHandler: { result in
                    childAction.resolve {
                        switch result {
                        case .thrid:
                            FeatureNavigationHooks.shared.showPremiumLimitObserved(context, .caption(text.length), analyticsContext: analyticsContext)
                        default:
                            break
                        }
                    }
                }, cancelHandler: {
                    childAction.resolve {}
                }, onDeinit: {
                    childAction.dismissed()
                })
                return
            }
        }
        
        switch chatInteraction.mode {
        case .scheduled:
            if let peer = chatInteraction.peer {
                let scheduleAction = capturePendingAction()
                analyticsMediaJourney?.step(.openSchedule)
                let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
                FeatureNavigationHooks.shared.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
                    guard scheduleAction() else { return }
                    self?.sendCurrentMedia?(silent, .init(date: date, repeatPeriod: repeatPeriod), asSpoiler, via)
                }, cancelled: { [weak self] in
                    guard scheduleAction() else { return }
                    self?.analyticsMediaJourney?.step(.cancelSchedule)
                }, dismissed: { [journey = self.analyticsMediaJourney] in
                    guard scheduleAction() else { return }
                    journey?.discard()
                })
            }
        case .history, .thread, .customChatContents:
            sendCurrentMedia?(silent, atDate, asSpoiler, via)
        case .pinned:
            break
        case .customLink:
            break
        case .preview:
            break
        }
    }
    
    
    public override func measure(size: NSSize) {
        self.modal?.resize(with:NSMakeSize(genericView.frame.width, min(size.height - 70, genericView.tableView.listHeight + genericView.additionHeight)), animated: false)
    }
    
    public override var handleAllEvents: Bool {
        return true
    }
    
    private var inputPlaceholder: String {
        var placeholder: String = strings().previewSenderCommentPlaceholder
        if self.genericView.tableView.count == 1 {
            if let item = self.genericView.tableView.firstItem {
                if let item = item as? MediaPreviewRowItem {
                    if item.media.canHaveCaption {
                        placeholder = strings().previewSenderCaptionPlaceholder
                    }
                } else if item is MediaGroupPreviewRowItem {
                    placeholder = strings().previewSenderCaptionPlaceholder
                }
            }
        }
        
        return placeholder
    }
    
    private func set(_ state: Updated_ChatTextInputState) {
        self.contextChatInteraction.update({
            $0.withUpdatedEffectiveInputState(state.textInputState())
        })
    }
    
    private func inputDidUpdateLayout(animated: Bool) {
        updateSize(frame.width, animated: animated)

    }
    
    public override var hasBorder: Bool {
        return false
    }
    
    public override func viewDidLoad() {
        super.viewDidLoad()
        
        let context = self.context
        let initialSize = self.atomicSize
        let theme = self.presentation ?? theme
        
        let myPeerColor = chatInteraction.interactionContext.myPeer?.namePeerColor
        let colors: PeerNameColors.Colors
        if let myPeerColor = myPeerColor {
            colors = chatInteraction.interactionContext.peerNameColors.get(myPeerColor)
        } else {
            colors = .init(main: theme.colors.accent)
        }
        self.genericView.textView.inputTheme = theme.inputTheme.withUpdatedQuote(colors)            .withUpdatedPlaceholderColor(theme.colors.darkGrayText)
        
        
        let showMenu:(Control)->Void = { [weak self] control in
            if let event = Control.currentInteractionEvent, let interactions = self?.contextChatInteraction {
                let sendMenu = interactions.sendMessageMenu(false) |> deliverOnMainQueue
                _ = sendMenu.startStandalone(next: { menu in
                    if let menu {
                        AppMenu.show(menu: menu, event: event, for: control)
                    }
                })
            }
        }

        genericView.sendButton.set(handler: { control in
            showMenu(control)
        }, for: .RightDown)
        
        genericView.sendButton.set(handler: { control in
            showMenu(control)
        }, for: .LongMouseDown)
        
        contextChatInteraction.sendMessageMenu = { [weak self] fromEffect in
            guard let self else {
                return .single(nil)
            }
            let presentation = self.chatInteraction.presentation
            let chatInteraction = self.chatInteraction
            let peerId = chatInteraction.peerId
            
            guard let peer = presentation.peer else {
                return .single(nil)
            }
            
            let context = context
            if let slowMode = presentation.slowMode, slowMode.hasLocked {
                return .single(nil)
            }
            if presentation.state != .normal {
                return .single(nil)
            }
            var items:[ContextMenuItem] = []
            
            if peer.id != context.account.peerId, !fromEffect {
                items.append(ContextMenuItem(strings().chatSendWithoutSound, handler: { [weak self] in
                    self?.send(true, via: .sendMenu)
                }, itemImage: MenuAnimation.menu_mute.value))
            }
            switch chatInteraction.mode {
            case .history, .thread:
                if fromEffect {
                    items.append(ContextMenuItem(strings().modalRemove, handler: { [weak self] in
                        self?.contextChatInteraction.update {
                            $0.updatedInterfaceState {
                                $0.withUpdatedMessageEffect(nil)
                            }
                        }
                    }, itemMode: .destruct, itemImage: MenuAnimation.menu_clear_history.value))
                } else {
                    if !peer.isSecretChat {
                        let text = peer.id == context.peerId ? strings().chatSendSetReminder : strings().chatSendScheduledMessage
                        items.append(ContextMenuItem(text, handler: { [weak self] in
                            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                            let scheduleAction = self.capturePendingAction()
                            self.analyticsMediaJourney?.step(.openSchedule)
                            let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
                            FeatureNavigationHooks.shared.selectDateObserved(context, context.window, nil, nil, .schedule(peer.id), analyticsContext: analyticsContext, selectedAt: { [weak self] date, repeatPeriod in
                                guard scheduleAction() else { return }
                                self?.send(false, atDate: .init(date: date, repeatPeriod: repeatPeriod), via: .sendMenu)
                            }, cancelled: { [weak self] in
                                guard scheduleAction() else { return }
                                self?.analyticsMediaJourney?.step(.cancelSchedule)
                            }, dismissed: { [journey = self.analyticsMediaJourney] in
                                guard scheduleAction() else { return }
                                journey?.discard()
                            })
                        }, itemImage: MenuAnimation.menu_schedule_message.value))
                        
                        if peer.id != context.peerId, presentation.canScheduleWhenOnline {
                            items.append(ContextMenuItem(strings().chatSendSendWhenOnline, handler: { [weak self] in
                                self?.send(false, atDate: .init(date: scheduleWhenOnlineDate, repeatPeriod: nil), via: .sendMenu)
                            }, itemImage: MenuAnimation.menu_online.value))
                        }
                        
                        items.append(ContextMenuItem(strings().previewSenderSendAsSpoiler, handler: { [weak self] in
                            self?.send(false, asSpoiler: true, via: .sendMenu)
                        }, itemImage: MenuAnimation.menu_send_spoiler.value))
                        
                        
                    }
                }
                
                
            default:
                break
            }
                                    
            let reactions:Signal<[AvailableMessageEffects.MessageEffect], NoError> = context.diceCache.availableMessageEffects |> map { view in
                return view?.messageEffects ?? []
            } |> deliverOnMainQueue |> take(1)
                        
            return reactions |> map { [weak self] reactions in
                let openPremium = self?.makeEffectPremiumAction()
                
                let width = ContextAddReactionsListView.width(for: reactions.count, maxCount: 7, allowToAll: true)
                let aboveText: String = strings().chatContextMessageEffectAdd
                
                let w_width = width + 20
                let color = theme.colors.darkGrayText.withAlphaComponent(0.8)
                let link = theme.colors.link.withAlphaComponent(0.8)
                let attributed = parseMarkdownIntoAttributedString(aboveText, attributes: .init(body: .init(font: .normal(.text), textColor: color), bold: .init(font: .medium(.text), textColor: color), link: .init(font: .normal(.text), textColor: link), linkAttribute: { link in
                    return (NSAttributedString.Key.link.rawValue, LinkHooks.shared.callbackLink("", { _ in
                        openPremium?()
                    }))
                })).detectBold(with: .medium(.text))
                let aboveLayout = TextViewLayout(attributed, maximumNumberOfLines: 2, alignment: .center)
                aboveLayout.measure(width: w_width - 24)
                aboveLayout.interactions = LinkHooks.shared.globalLinkExecutor()
                
                let rect = NSMakeRect(0, 0, w_width, 40 + 20 + aboveLayout.layoutSize.height + 4)
                
                let panel = MenuPanelWindow(contentRect: rect, styleMask: [.fullSizeContentView], backing: .buffered, defer: false)
                panel._canBecomeMain = false
                panel._canBecomeKey = false
                panel.level = .popUpMenu
                panel.backgroundColor = .clear
                panel.isOpaque = false
                panel.hasShadow = false
                

                let reveal:((ContextAddReactionsListView & StickerFramesCollector)->Void)?
                
                
                let current = self?.contextChatInteraction.presentation.interfaceState.messageEffect
                
                var selectedItems: [PreviewSenderEmojiSelectedItem] = []
                
                if let effect = current {
                    selectedItems.append(.init(source: .custom(effect.effect.effectSticker.fileId.id), type: .transparent))
                }
                
                let update:(Int64, NSRect?)->Void = { fileId, fromRect in
                    let effect = reactions.first(where: {
                        $0.effectSticker.fileId.id == fileId
                    })
                    let current = self?.contextChatInteraction.presentation.interfaceState.messageEffect
                    let value: ChatInterfaceMessageEffect?
                    if let effect, current?.effect != effect {
                        value = ChatInterfaceMessageEffect(effect: effect, fromRect: fromRect)
                    } else {
                        value = nil
                    }
                    self?.contextChatInteraction.update {
                        $0.updatedInterfaceState {
                            $0.withUpdatedMessageEffect(value)
                        }
                    }
                }
                
                reveal = { view in
                    PreviewSenderUIHooks.shared.showMessageEffectsWindow(context, peerId, selectedItems, { sticker, fromRect in
                        update(sticker.file.fileId.id, fromRect)
                    }, view)
                }
                
                let available: [ContextReaction] = Array(reactions.map { value in
                    return .custom(value: .custom(value.effectSticker.fileId.id), fileId: value.effectSticker.fileId.id, value.effectSticker._parse(), isSelected: current?.effect.effectSticker.fileId.id == value.effectSticker.fileId.id)
                }.prefix(7))
                
                let view = ContextAddReactionsListView(frame: rect, context: context, list: available, add: { value, checkPrem, fromRect in
                    switch value {
                    case let .custom(fileId):
                        update(fileId, fromRect)
                    default:
                        break
                    }
                }, radiusLayer: nil, revealReactions: reveal, aboveText: aboveLayout)
                
                
                panel.contentView?.addSubview(view)
                panel.contentView?.wantsLayer = true
                view.autoresizingMask = [.width, .height]
                
                let menu = ContextMenu(bottomAnchor: true)
                if peer.isUser, peer.id != context.peerId {
                    menu.topWindow = panel
                }
                
                for item in items {
                    menu.addItem(item)
                }
                return menu
            }
        }

        
        
        
        self.genericView.textView.interactions.inputDidUpdate = { [weak self] state in
            guard let `self` = self else {
                return
            }
            self.set(state)
            self.inputDidUpdateLayout(animated: true)
        }
        
        self.genericView.textView.interactions.processEnter = { [weak self] event in
            return self?.processEnter(event) ?? true
        }
        self.genericView.textView.interactions.processPaste = { [weak self] pasteboard in
            return self?.processPaste(pasteboard) ?? false
        }
        self.genericView.textView.interactions.processAttriburedCopy = { attributedString in
            return LinkHooks.shared.globalLinkExecutor().copyAttributedString(attributedString)
        }
        
        genericView.emojiButton.isHidden = false

        
        self.genericView.textView.context = context
        self.genericView.textView.isSecretChat = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat || chatInteraction.presentation.peer?.isSecretChat == true
        self.genericView.textView.analyticsContextProvider = { [weak self] in
            guard let self else { return Analytics.shared.unresolvedContext() }
            return self.chatInteraction.captureAnalyticsContext(inherited: self.analyticsContext ?? Analytics.shared.unresolvedContext())
        }
        genericView.draggingView.controller = self
        genericView.controller = self
        inputInteraction.add(observer: self)
        
        self.genericView.textView.placeholder = self.inputPlaceholder
        
        
        if let attributedString = attributedString {
            genericView.textView.set(.init(attributedText: stateAttributedStringForText(attributedString), selectionRange: attributedString.length ..< attributedString.length))
        } else {
            let input = chatInteraction.presentation.interfaceState.inputState
            let messageEffect = chatInteraction.presentation.interfaceState.messageEffect
            
            self.temporaryInputState = input
            
            self.contextChatInteraction.update {
                $0.updatedInterfaceState {
                    $0.withUpdatedMessageEffect(messageEffect)
                }
            }
            
            genericView.textView.set(input)
            self.genericView.updateMessageEffect(messageEffect, interactions: contextChatInteraction, animated: false)
            
            chatInteraction.update({
                $0.updatedInterfaceState({
                    $0.withUpdatedInputState(ChatTextInputState()).withUpdatedMessageEffect(nil)
                })
            })
        }
        
        self.initialCaptionState = self.genericView.textView.inputTextState.textInputState().withUpdatedRange(0..<0)

        PreviewSenderUIHooks.shared.updateEmojies(emoji, chatInteraction.peerId, { [weak self] emoji, fromRect in
            _ = self?.contextChatInteraction.appendText(.initialize(string: emoji))
            _ = self?.window?.makeFirstResponder(self?.genericView.textView.inputView)
        }, { [weak self] sticker, _, _, _, fromRect in
            let text = (sticker.file._parse().customEmojiText ?? sticker.file._parse().stickerText ?? clown).fixed
            _ = self?.contextChatInteraction.appendText(.makeAnimated(sticker.file._parse(), text: text))
            _ = self?.window?.makeFirstResponder(self?.genericView.textView.inputView)
        }, contextChatInteraction)
        
        let actionsDisposable = DisposableSet()
        self.disposable.set(actionsDisposable)

        if let appFile = self.appFile {
            let item = MediaPreviewRowItem(initialSize.with { $0 }, media: appFile, context: context, theme: theme, isSpoiler: false, payAmount: nil)
            _ = genericView.tableView.insert(item: item, at: 0, redraw: true, animation: .none)
            genericView.tableView.reloadHeight()
            genericView.applyOptions([], count: 1, canCollage: false, canSpoiler: false)
            genericView.actions.isHidden = true

            self.sendCurrentMedia = { [weak self] silent, atDate, _, _ in
                guard let self, !self.pendingActions.isClosed, !self.sent, !self.senderOptionsPending, self.validateSendSource() else { return }
                let inputState = self.genericView.textView.interactions.presentation
                var input = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
                if input.attributes.isEmpty {
                    input = ChatTextInputState(inputText: input.inputText.trimmed)
                }
                let caption: ChatTextInputState? = input.inputText.isEmpty ? nil : input
                self.sent = true
                self.pendingActions.invalidate()
                if atDate == nil, let source = self.genericView.mediaSendFlightSource() {
                    self.chatInteraction.mediaSendFlight?.launch(source)
                }
                self.chatInteraction.sendAppFile(appFile, silent, nil, false, nil, caption, atDate)
                self.emoji.popover?.hide()
                self.closeModal()
            }

            self.updateSize(320, animated: false)
            self.readyOnce()
            return
        }

        let initialState = PreviewState(urls: [], medias: [], currentState: .init(state: .media, isCollage: true, isSpoiler: false, sort: .down, payAmount: nil), editedData: [:])
        
        let statePromise:ValuePromise<PreviewState> = ValuePromise(ignoreRepeated: true)
        let stateValue = Atomic(value: initialState)
        let updateState: ((PreviewState) -> PreviewState) -> Void = { f in
            statePromise.set(stateValue.modify (f))
        }
        
        self.getMedias = {
            return stateValue.with { $0.medias }
        }
        self.getMediaUrls = {
            return stateValue.with { $0.urls }
        }
        
        self.updateCustomPreview = { [weak self] path, preview in
            if let preview {
                self?.previews[path] = preview
            } else {
                self?.previews.removeValue(forKey: path)
            }
        }
        
        let removeTransitionAnimation: Atomic<Bool> = Atomic(value: false)
        
        let arguments = SenderPreviewArguments(context: context, theme: presentation ?? theme, edit: { [weak self] url in
            self?.runEditor?(url, false)
        }, paint: { [weak self] url in
            self?.runEditor?(url, true)
        }, delete: { [weak self] url in
            guard let `self` = self else { return }
            self.lockInteractiveChanges = true
            let previousCount = self.urls.count
            self.urls.removeAll(where: {$0 == url})
            if previousCount != self.urls.count {
                self.analyticsMediaJourney?.step(.removeMedia)
                self.analyticsMediaJourney?.selected(count: self.urls.count, mode: self.genericView.state.analyticsMode)
            }
            if self.editedVideos.removeValue(forKey: url) != nil {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
            self.lockInteractiveChanges = false
        }, reorder: { [weak self] from, to in
            guard let `self` = self, let fromIndex = self.urls.firstIndex(of: from), let toIndex = self.urls.firstIndex(of: to) else { return }
            _ = removeTransitionAnimation.swap(true)
            self.lockInteractiveChanges = true
            let previous = self.urls
            self.urls.move(at: fromIndex, to: toIndex)
            if previous != self.urls {
                self.analyticsMediaJourney?.step(.reorderMedia)
            }
            self.lockInteractiveChanges = false
        })
        
        let archiveRandomId = arc4random()
        
        let isSecretRelated = chatInteraction.peerId.namespace == Namespaces.Peer.SecretChat
       
        
        let previousMedias:Atomic<[PreviewMedia]> = Atomic(value: [])
        let savedStateMedias:Atomic<[PreviewSendingState : [PreviewMedia]]> = Atomic(value: [:])

        let urlSignal = self.urlsAndStateValue.get() |> deliverOnPrepareQueue
        
        let placeholderResource = previewPlaceholderResource(color: (self.presentation ?? theme).colors.grayBackground)
        let mediaPreparationQueues = self.mediaPreparationQueues
        let placeholderSuccessorIds = self.placeholderSuccessorIds
        
        let preparedMedias = Atomic<[(Media, Media)]>(value: [])
        let applyPreparedMedias: () -> Void = {
            let prepared = preparedMedias.swap([])
            if prepared.isEmpty {
                return
            }
            updateState { state in
                var medias = state.medias
                var changed = false
                for (placeholder, media) in prepared {
                    if let index = medias.firstIndex(where: { $0 === placeholder }) {
                        medias[index] = media
                        changed = true
                    }
                }
                if !changed {
                    return state
                }
                return PreviewState(urls: state.urls, medias: medias, currentState: state.currentState, editedData: state.editedData, renderingPreviews: state.renderingPreviews)
            }
        }

        let startPreparations: ([PreviewMediaPreparation]) -> Void = { preparations in
            for (index, preparation) in preparations.enumerated() {
                if let placeholderId = preparation.placeholder.id {
                    _ = placeholderSuccessorIds.modify { current in
                        var current = current
                        current[placeholderId] = MediaId(namespace: Namespaces.Media.LocalImage, id: preparation.randomId)
                        return current
                    }
                    _ = previewPlaceholderSuccessors.modify { current in
                        var current = current
                        current[placeholderId] = MediaId(namespace: Namespaces.Media.LocalImage, id: preparation.randomId)
                        return current
                    }
                }
                mediaPreparationQueues[index % mediaPreparationQueues.count].addOperation {
                    let isDisplayed = stateValue.with { state in
                        return state.medias.contains(where: { $0 === preparation.placeholder })
                    }
                    if isDisplayed {
                        let media = preparation.item.prepareFinalMedia(account: context.account, isSecretRelated: isSecretRelated, isCollage: preparation.isCollage, customPreview: preparation.item.customPreview, randomId: preparation.randomId)
                        let isFirst = preparedMedias.modify { current in
                            var current = current
                            current.append((preparation.placeholder, media))
                            return current
                        }.count == 1
                        if isFirst {
                            schedulePreviewPreparedMedias(applyPreparedMedias)
                        }
                    }
                }
            }
        }
        
        let urlsTransition: Signal<(UpdateTransition<Media>, [URL], PreviewSendingState, [PreviewMedia], [PreviewMediaPreparation]), NoError> = urlSignal |> map { urlsAndState -> ([PreviewMedia], [URL], PreviewSendingState) in
            
            let urls = urlsAndState.urls
            let state = urlsAndState.state
            
            var containers = urls.compactMap { url -> MediaSenderContainer? in
                switch state.state {
                case .media:
                    return MediaSenderContainer(path: url.path, isFile: false)
                case .file:
                    return MediaSenderContainer(path: url.path, isFile: true)
                case .archive:
                    return nil
                }
            }
            
            if state.state == .archive {
                let dir = NSTemporaryDirectory() + "tg_temp_archive_\(archiveRandomId)"
                try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true, attributes: nil)
                containers.append(ArchiverSenderContainer(path: dir, files: urls))
            }
            
            return (previewMedias(containers: containers, savedState: savedStateMedias.with { $0[state]}, isCollage: state.isCollage, previews: urlsAndState.previews), urls, state)
        } |> map { previews, urls, state in
            let (transition, preparations) = prepareMedias(left: previousMedias.swap(previews), right: previews, isSecretRelated: isSecretRelated, isCollage: state.isCollage, account: context.account, placeholderResource: placeholderResource)
            return (transition, urls, state, previews, preparations)
        }

        actionsDisposable.add(urlsTransition.start(next: { transition, urls, state, previews, preparations in
            updateState {
                $0.apply(transition: transition, urls: urls, state: state)
            }
            _ = savedStateMedias.modify { current in
                var current = current
                current[state] = previews
                return current
            }
            startPreparations(preparations)
        }))
    
        
        let previousEntries:Atomic<[AppearanceWrapperEntry<PreviewEntry>]> = Atomic(value: [])
        
        let itemsTransition: Signal<TableUpdateTransition, NoError> = combineLatest(queue: prepareQueue, statePromise.get() |> map { state -> ([PreviewEntry], PreviewState) in
            return (previewMediaEntries(state), state)
        }, appearanceSignal) |> map { datas, appearance in
            let entries = datas.0.map { AppearanceWrapperEntry(entry: $0, appearance: appearance) }
            return prepareTransition(left: previousEntries.swap(entries), right: entries, state: datas.1, arguments: arguments, animated: !removeTransitionAnimation.swap(false), initialSize: initialSize.with { $0 })
        } |> deliverOnMainQueue
        
        let first: Atomic<Bool> = Atomic(value: false)
        let scrollAfterTransition: Atomic<Bool> = Atomic(value: false)
        
        let isSecretChat = chatInteraction.presentation.peer?.isSecretChat == true
        
        actionsDisposable.add(itemsTransition.start(next: { [weak self] transition in
            guard let `self` = self else {return}
            
            let state = stateValue.with { $0.currentState }
            let medias = stateValue.with { $0.medias }

            
            let sources:[ArchiveSource] = medias.filter { media in
                if let media = media as? TelegramMediaFile {
                    return media.resource is LocalFileArchiveMediaResource
                } else {
                    return false
                }
            }.map { ($0 as! TelegramMediaFile).resource as! LocalFileArchiveMediaResource}.map {.resource($0)}
            
            self.archiverStatusesDisposable.set(combineLatest(sources.map {archiver.archive($0)}).start(next: { [weak self] statuses in
                guard let `self` = self else {return}
                self.archiveStatuses.removeAll()
                for i in 0 ..< sources.count {
                    self.archiveStatuses[sources[i]] = statuses[i]
                }
            }))
            
            self.genericView.state = state
            let isPreparing = self.senderOptionsPending || medias.contains(where: isPreviewPlaceholder)
            self.genericView.sendButton.isEnabled = !isPreparing
            self.genericView.sendButton.alphaValue = isPreparing || self.pendingRenderSend != nil ? 0.5 : 1.0
            if !isPreparing {
                self.flushPendingRenderSend()
            }
            
            let options = self.cachedSenderOptions(self.urls)
            var canCollage = canCollagesFromUrl(self.urls)
            switch state.state {
            case .media:
                canCollage = canCollage && options == [.media]
            case .archive:
                canCollage = false
            default:
                break
            }
            
            let canSpoiler: Bool
            canSpoiler = options.contains(.media) && state.state == .media && !isSecretChat && state.payAmount == nil

            
            self.genericView.applyOptions(options, count: self.urls.count, canCollage: canCollage, canSpoiler: canSpoiler)
   
            
            
            CATransaction.begin()
            self.genericView.tableView.merge(with: transition)
            self.genericView.tableView.reloadHeight()
            CATransaction.commit()
            
            self.genericView.textView.placeholder = self.inputPlaceholder
            
            

            if medias.isEmpty {
                self.closeModal()
                if self.chatInteraction.presentation.effectiveInput.inputText.isEmpty {
                    let input = self.genericView.textView.interactions.presentation.textInputState()
                    self.chatInteraction.update({$0.withUpdatedEffectiveInputState(input)})
                }
            } else {
                let oldSize = self.genericView.frame.size
                self.updateSize(320, animated: first.swap(!self.genericView.tableView.isEmpty))
                if scrollAfterTransition.swap(false), self.genericView.frame.size == oldSize {
                    self.genericView.tableView.scroll(to: .down(true))
                }
            }
            self.readyOnce()
            

            if self.genericView.tableView.count > 1 {
                self.genericView.tableView.resortController = TableResortController(resortRange: NSMakeRange(0, self.genericView.tableView.count), startTimeout: 0.0, start: { _ in }, resort: { _ in }, complete: { [weak self] from, to in
                    guard let self, self.urls.indices.contains(from), self.urls.indices.contains(to) else { return }
                    arguments.reorder(self.urls[from], self.urls[to])
                })
            } else {
                self.genericView.tableView.resortController = nil
            }
            
        }))
        
        
        self.prepareSenderOptions(self.urls) { [weak self] options in
            guard let self else { return }
            var canCollage: Bool = canCollagesFromUrl(self.urls)
            let mediaState:PreviewSendingState.State = self.asMedia && options == [.media] ? .media : .file
            switch mediaState {
            case .media:
                canCollage = canCollage && options == [.media]
            case .archive:
                canCollage = false
            default:
                break
            }
            var state: PreviewSendingState = .init(state: mediaState, isCollage: canCollage, isSpoiler: false, sort: .down, payAmount: nil)
            if let _ = self.chatInteraction.presentation.slowMode {
                if state.state != .archive && self.urls.count > 1, !state.isCollage {
                    state = .init(state: .archive, isCollage: false, isSpoiler: false, sort: .down, payAmount: nil)
                }
            }

            self.genericView.state = state
            self.urlsAndStateValue.set(UrlAndState(self.urls, state, previews: self.previews))
            self.genericView.updateWithSlowMode(chatInteraction.presentation.slowMode, urlsCount: self.urls.count)

        }
        
        self.genericView.textView.placeholder = self.inputPlaceholder
        
        self.genericView.stateValueInteractiveUpdate = { [weak self] state in
            guard let `self` = self else { return }
            var state = state
            var canCollage = canCollagesFromUrl(self.urls)
            let options = self.cachedSenderOptions(self.urls)
            switch state.state {
            case .media:
                canCollage = canCollage && options == [.media]
            case .archive:
                canCollage = false
            default:
                break
            }
            if !canCollage && state.isCollage {
                state = state.withUpdatedIsCollage(false)
            }
            self.genericView.tableView.scroll(to: .up(true))
            self.pendingActions.invalidate()
            self.urlsAndStateValue.set(UrlAndState(self.urls, state, previews: self.previews))
        }
        
        self.sendCurrentMedia = { [weak self] silent, atDate, asSpoiler, via in
            guard let self, !self.pendingActions.isClosed, !self.sent, !self.senderOptionsPending, self.validateSendSource() else { return }
            
            if stateValue.with({ $0.medias.contains(where: isPreviewPlaceholder) }) {
                self.analyticsMediaJourney?.submissionBlocked(.preparation)
                self.genericView.sendButton.shake(beep: false)
                return
            }
            
            let slowMode = self.chatInteraction.presentation.slowMode
            let inputState = self.genericView.textView.interactions.presentation
            let state = stateValue.with { $0.currentState }
            let medias = stateValue.with { $0.medias }
            let canHaveCaption = medias.count == 1 ? medias[0].canHaveCaption : state.isCollage && !medias.isEmpty

            if let slowMode = slowMode, slowMode.hasLocked {
                self.analyticsMediaJourney?.submissionBlocked(.slowMode)
                self.genericView.textView.shake()
            } else if (!canHaveCaption || medias.count > 10) && slowMode != nil && inputState.inputText.length > 0 {
                self.analyticsMediaJourney?.submissionBlocked(.slowMode)
                tooltip(for: self.genericView.sendButton, text: strings().slowModeMultipleError)
                self.genericView.textView.selectAll()
                self.genericView.textView.shake()
            } else {
                let peer = self.chatInteraction.peer
                if medias.contains(where: isPreviewPlaceholder) {
                    self.analyticsMediaJourney?.submissionBlocked(.preparation)
                    return
                }
                var permissions:[(String, Int)] = []
                for i in 0 ..< medias.count {
                    if let media = medias[i] as? TelegramMediaFile, let resource = media.resource as? LocalFileArchiveMediaResource {
                        if let status = self.archiveStatuses[.resource(resource)] {
                            switch status {
                            case .waiting, .fail, .none:
                                self.analyticsMediaJourney?.submissionBlocked(.preparation)
                                self.genericView.tableView.optionalItem(at: i)?.view?.shakeView()
                                return
                            default:
                                break
                            }
                        } else {
                            self.analyticsMediaJourney?.submissionBlocked(.preparation)
                            self.genericView.tableView.optionalItem(at: i)?.view?.shakeView()
                            return
                        }
                    }
                    if let string = checkMediaPermission(medias[i], for: peer) {
                        permissions.append((string, i))
                    }
                }
                
                var input:ChatTextInputState = inputState.textInputState().subInputState(from: NSMakeRange(0, inputState.inputText.length))
                
                if input.attributes.isEmpty {
                    input = ChatTextInputState(inputText: input.inputText.trimmed)
                }
                var additionalMessage: ChatTextInputState? = nil
                
                if !canHaveCaption && !state.isCollage && !medias.isEmpty && !input.inputText.isEmpty {
                    additionalMessage = input
                    input = ChatTextInputState()
                }
                if additionalMessage != nil, let text = permissionText(from: peer, for: .banSendText, cachedData: chatInteraction.presentation.cachedData) {
                    permissions.insert((text, -1), at: 0)
                }
                
                for (_, i) in permissions {
                    if i != -1 {
                        self.genericView.tableView.optionalItem(at: i)?.view?.shakeView()
                    } else {
                        self.genericView.textView.shake(beep: true)
                    }
                }
                
                if let first = permissions.first {
                    if let totalBoostNeed = chatInteraction.presentation.totalBoostNeed {
                        if totalBoostNeed > 0 {
                            self.analyticsMediaJourney?.submissionBlocked(.permission)
                            let childAction = PreviewSenderChildAction(context: self.analyticsContext ?? Analytics.shared.unresolvedContext(), isCurrent: self.capturePendingAction())
                            verifyAlert(for: context.window, information: strings().boostGroupChatInputSendMedia, ok: strings().boostGroupChatInputBoost, successHandler: { [weak self] _ in
                                childAction.resolve { self?.chatInteraction.boostToUnrestrict(.unblockText(totalBoostNeed)) }
                            }, cancelHandler: {
                                childAction.resolve {}
                            }, onDeinit: {
                                childAction.dismissed()
                            })
                            return
                        }
                    } else {
                        self.analyticsMediaJourney?.submissionBlocked(.permission)
                        showModalText(for: context.window, text: first.0)
                        return
                    }
                }
                
              
                
                let amount = state.payAmount
                
                let makeMedia:([Media], Bool)->[Media] = { media, collage in
                    if let amount {
                        if collage {
                            return [TelegramMediaPaidContent(amount: amount, extendedMedia: media.map { .full(media: $0) })]
                        } else {
                            return media.map {
                                return TelegramMediaPaidContent(amount: amount, extendedMedia: [.full(media: $0)])
                            }
                        }
                    } else {
                        return media
                    }
                }
                
                let effect = self.contextChatInteraction.presentation.messageEffect
                
                let submissionAction = self.capturePendingSendAction()
                let submissionContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
                let invoke:()->Void = { [weak self] in
                    guard let self, !self.pendingActions.isClosed, !self.sent, self.window != nil, submissionAction() else {
                        return
                    }
                    
                    
                    self.sent = true
                    self.pendingActions.invalidate()
                    let batchCount = state.isCollage && medias.count > 1 ? medias.chunks(10).count : 1
                    self.analyticsMediaJourney?.selected(count: self.urls.count, mode: state.analyticsMode)
                    let submission = self.analyticsMediaJourney?.beginSubmission(parts: batchCount + 1, via: via, scheduled: atDate != nil, silent: silent)
                    self.chatInteraction.sendMessageObserved(silent, atDate, effect, submission: submission, part: 0)
                    if atDate == nil, let source = self.genericView.mediaSendFlightSource() {
                        self.chatInteraction.mediaSendFlight?.launch(source)
                    }
                    if state.isCollage && medias.count > 1 {
                        let collages = medias.chunks(10)
                        let captionCollage = (medias.firstIndex(where: { $0.isInteractiveMedia }) ?? medias.count - 1) / 10
                        for (index, collage) in collages.enumerated() {
                            guard self.validateSendSource() else {
                                submission?.discard()
                                self.closeModal()
                                return
                            }
                            let caption = index == captionCollage || state.payAmount != nil ? input : ChatTextInputState()
                            self.chatInteraction.sendMediasObserved(makeMedia(collage, true), caption, state.isCollage && state.payAmount == nil, additionalMessage, silent, atDate, asSpoiler ?? state.isSpoiler, effect, state.sortValue == .up, submission: submission, part: index + 1)
                            additionalMessage = nil
                        }
                    } else {
                        guard self.validateSendSource() else {
                            submission?.discard()
                            self.closeModal()
                            return
                        }
                        self.chatInteraction.sendMediasObserved(makeMedia(medias, false), input, false, additionalMessage, silent, atDate, asSpoiler ?? state.isSpoiler, effect, state.sortValue == .up, submission: submission, part: 1)
                    }
                    
                    self.emoji.popover?.hide()
                    self.closeModal()
                }
                
                let presentation = self.chatInteraction.presentation
                
                let messagesCount = medias.count + (additionalMessage.map(chatPaidMessageTextCount) ?? 0)
                
                if messagesCount > 0, let payStars = presentation.sendPaidMessageStars, let peer = presentation.peer {
                    let starsPrice = Int(payStars.value * Int64(messagesCount))
                    let amount = strings().starListItemCountOther(starsPrice)
                    
                    if chatPaidMessageNeedsConfirmation(self.chatInteraction) {
                        
                        let messageCountText = strings().chatPayStarsConfirmMediasOther(messagesCount)
                        
                        self.analyticsMediaJourney?.step(.openConfirmation)
                        verifyChatSendPayment(for: chatInteraction.interactionContext.window, header: strings().chatPayStarsConfirmTitle, information: strings().chatPayStarsConfirmText(peer.displayTitle, strings().starListItemCountOther(Int(payStars.value)), amount, messageCountText), ok: strings().chatPayStarsConfirmPayMediaOther(messagesCount), option: strings().chatPayStarsConfirmCheckbox, analyticsContext: submissionContext, successHandler: { [weak self] result in
                            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                            guard chatPaidMessagePriceIsCurrent(self.chatInteraction, payStars) else { return }
                            if chatPaidMessageBalanceCovers(self.chatInteraction, starsPrice) {
                                chatPaidMessageRememberChoice(self.chatInteraction, peerId: peer.id, price: payStars, result: result)
                                invoke()
                            } else {
                                guard submissionAction() else { return }
                                FeatureNavigationHooks.shared.showStarsPurchaseWithContext(context, context.window, .stars, nil, Int64(starsPrice), submissionContext)
                            }
                        }, cancelHandler: { [weak self] in
                            guard submissionAction() else { return }
                            self?.analyticsMediaJourney?.step(.cancelConfirmation)
                        }, dismissed: { [journey = self.analyticsMediaJourney] in
                            if submissionAction() { journey?.discard() }
                        })
                    } else {
                        if chatPaidMessageBalanceCovers(self.chatInteraction, starsPrice) {
                            invoke()
                        } else {
                            guard submissionAction() else { return }
                            FeatureNavigationHooks.shared.showStarsPurchaseWithContext(context, context.window, .stars, nil, Int64(starsPrice), submissionContext)
                        }
                    }
                } else {
                    invoke()
                }

            }
            
            
        }
        
        self.runEditor = { [weak self] url, paint in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
            guard !self.isRenderingEdit else {
                NSSound.beep()
                return
            }
            
            let editedData = stateValue.with { $0.editedData }

            if MIMEType(url.path).hasPrefix("video/"), editedData[url] == nil {
                self.runVideoEditor(url)
                return
            }
            
            guard let edit = self.attachmentEdits.begin(for: url, urls: self.urls) else { return }
            self.editorDisposable.set(nil)
            let chatAction = self.chatInteraction.captureDeferredSendAction()
            let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
            let data = editedData[url] ?? EditedImageData(originalUrl: url)
            let decoded: Signal<CGImage?, NoError> = Signal { subscriber in
                subscriber.putNext(isolatedEditorImage(contentsOf: data.originalUrl))
                subscriber.putCompletion()
                return EmptyDisposable
            } |> runOn(resourcesQueue) |> deliverOnMainQueue
            self.editorDisposable.set(decoded.start(next: { [weak self] image in
                guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive else { return }
                guard let image else {
                    edit.discard()
                    return
                }
                let presentation = analyticsContext.beginPresentation()
                defer { presentation.end() }
            
                if paint {
                    let editor = EditImageCanvasController(image: image, actions: data.paintings, entities: data.entities, context: context, updatedImage: { _, _ in }, closeHandler: {}, alone: true)
                    editor.exportImage = { [weak self] updatedPaintings, updatedEntities, isCurrent, completion in
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.commit(), edit.startRendering() else {
                            completion(false)
                            return EmptyDisposable
                        }
                        var editedData = data
                        editedData.paintings = updatedPaintings
                        editedData.entities = updatedEntities
                        var applied = false
                        var finished = false
                        let new = EditedImageData.generateNewUrl(data: editedData, selectedRect: CGRect(origin: .zero, size: image.size), selectedImageSize: image.size, allowsAnimation: true) |> deliverOnMainQueue |> afterDisposed { [weak self] in
                            Queue.mainQueue().justDispatch {
                                finished = true
                                updateState { $0.withUpdatedRenderingPreviews { previews in
                                    var previews = previews
                                    previews.removeValue(forKey: url)
                                    return previews
                                }}
                                self?.finishRenderingEdit(applied: applied)
                            }
                        }
                        let subscription = DisposableSet()
                        self.editorDisposable.set(subscription)
                        self.startRenderingEdit(cancel: { [weak self] in
                            self?.pendingRenderSend = nil
                            self?.editorDisposable.set(nil)
                            if edit.retryEditing() {
                                completion(false)
                            }
                        })
                        if editedData.hasAnimatedStickers {
                            let preview: Signal<CGImage, NoError> = Signal { subscriber in
                                subscriber.putNext(editedData.makeImage(image, interface: false))
                                subscriber.putCompletion()
                                return EmptyDisposable
                            } |> runOn(resourcesQueue) |> deliverOnMainQueue
                            subscription.add(preview.start(next: { preview in
                                guard !finished else { return }
                                updateState { $0.withUpdatedRenderingPreviews { previews in
                                    var previews = previews
                                    previews[url] = preview
                                    return previews
                                }}
                            }))
                        }
                        subscription.add(analyticsContext.preservingPresentation(new).start(next: { [weak self] result in
                            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                            guard case let .success(new) = result, isCurrent() else {
                                if edit.retryEditing() {
                                    completion(false)
                                }
                                return
                            }
                            guard edit.apply(), chatAction.takeIfCurrent() else { return }
                            applied = true
                            if let index = self.urls.firstIndex(of: url) {
                                updateState { $0.withUpdatedEditedData { data in
                                    var data = data
                                    data[new] = editedData
                                    if editedData.hasntData {
                                        data.removeValue(forKey: new)
                                    }
                                    return data
                                }}
                                self.urls[index] = new
                                self.analyticsMediaJourney?.step(.applyEditor)
                                context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: context.peerId, data: [:])
                            }
                            completion(true)
                        }))
                        return subscription
                    }
                    editor.analyticsContext = analyticsContext
                    editor.onCancelled = { [weak self] in
                        guard edit.isActive else { return }
                        edit.discard()
                        guard chatAction.takeIfCurrent() else { return }
                        self?.analyticsMediaJourney?.step(.cancelEditor)
                    }
                    self.analyticsMediaJourney?.step(.openEditor)
                    showModal(with: editor, for: context.window, animationType: .scaleCenter)

                } else {
                    guard let editor = EditImageModalController(data.originalUrl, context: context, defaultData: data, canCutOut: self.canSendStickers, allowsAnimation: true, decodedImage: image) else { return }
                    editor.analyticsContext = analyticsContext
                    editor.onCancelled = { [weak self] in
                        guard edit.cancel(), chatAction.takeIfCurrent() else { return }
                        self?.analyticsMediaJourney?.step(.cancelEditor)
                    }
                    let subscription = MetaDisposable()
                    self.editorDisposable.set(subscription)
                    self.analyticsMediaJourney?.step(.openEditor)
                    showModal(with: editor, for: context.window, animationType: .scaleCenter)
                    subscription.set(analyticsContext.preservingPresentation(editor.result |> deliverOnMainQueue).start(next: { [weak self] new, editedData in
                        guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent() else { return }
                        if let index = self.urls.firstIndex(of: url) {
                            updateState { $0.withUpdatedEditedData { data in
                                var data = data
                                if let editedData = editedData {
                                    data[new] = editedData
                                } else {
                                    data.removeValue(forKey: new)
                                }
                                return data
                            }}
                            self.urls[index] = new
                            self.analyticsMediaJourney?.step(.applyEditor)
                            context.engine.accountData.addAppLogEvent(time: Date().timeIntervalSince1970, type: AppLogEvents.imageEditor.rawValue, peerId: context.peerId, data: [:])
                        }
                    }))
                }
            }))
        }
        
        self.insertAdditionUrls = { [weak self] list, route in
            guard let self, !self.pendingActions.isClosed, !self.sent else { return }
            let previous = self.urls
            _ = scrollAfterTransition.swap(true)
            self.urls.append(contentsOf: list)
            if previous == self.urls {
                _ = scrollAfterTransition.swap(false)
                if !list.isEmpty {
                    switch route {
                    case .addPaste:
                        self.analyticsMediaJourney?.step(.addPasteUnchanged)
                    case .addDrop:
                        self.analyticsMediaJourney?.step(.addDropUnchanged)
                    default:
                        break
                    }
                }
                NSSound.beep()
            } else {
                self.analyticsMediaJourney?.step(route)
                self.analyticsMediaJourney?.selected(count: self.urls.count, mode: self.genericView.state.analyticsMode)
            }
        }

        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            
            let state = stateValue.with { $0.currentState }
            let medias = stateValue.with { $0.medias }
            
            if state.state == .media, medias.count == 1, let media = medias.first, media is TelegramMediaImage || canEditPreviewVideo(media) {
                self.runEditor?(self.urls[0], false)
            }
            return .invoked
        }, with: self, for: .E, priority: .high, modifierFlags: [.command])
        
        
        context.window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .LeftArrow, priority: .modal)
        
        context.window.set(handler: { _ -> KeyHandlerResult in
            return .invokeNext
        }, with: self, for: .RightArrow, priority: .modal)
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if self?.inputInteraction.state.inputQueryResult != nil {
                return .rejected
            }
            return .invokeNext
        }, with: self, for: .UpArrow, priority: .modal)
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if self?.inputInteraction.state.inputQueryResult != nil {
                return .rejected
            }
            return .invokeNext
        }, with: self, for: .DownArrow, priority: .modal)
        
        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let strongSelf = self, strongSelf.context.window.firstResponder != strongSelf.genericView.textView.inputView {
                _ = strongSelf.context.window.makeFirstResponder(strongSelf.genericView.textView.inputView)
                return .invoked
            }
        return .invoked
        }, with: self, for: .Tab, priority: .modal)
        
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.bold))
            return .invoked
        }, with: self, for: .B, priority: .modal, modifierFlags: [.command])
        
        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.underline))
            return .invoked
        }, with: self, for: .U, priority: .modal, modifierFlags: [.shift, .command])
        
        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.spoiler))
            return .invoked
        }, with: self, for: .P, priority: .modal, modifierFlags: [.shift, .command])
        
        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.strikethrough))
            return .invoked
        }, with: self, for: .X, priority: .modal, modifierFlags: [.shift, .command])
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            self.genericView.textView.inputApplyTransform(.url)
            return .invoked
        }, with: self, for: .U, priority: .modal, modifierFlags: [.command])
        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.italic))
            return .invoked
        }, with: self, for: .I, priority: .modal, modifierFlags: [.command])
        
        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.quote))
            return .invoked
        }, with: self, for: .I, priority: .high, modifierFlags: [.shift, .command])

        
        context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.textView.inputApplyTransform(.attribute(TextInputAttributes.monospace))
            return .invoked
        }, with: self, for: .K, priority: .modal, modifierFlags: [.command, .shift])
        
        
        context.window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            
            if !self.genericView.tableView.isEmpty, let view = self.genericView.tableView.item(at: 0).view as? MediaGroupPreviewRowView {
                if view.draggingIndex != nil {
                    view.mouseUp(with: event)
                    return .invoked
                }
            }
            return .rejected
        }, with: self, for: .leftMouseUp, priority: .high)
        

        
        context.window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let `self` = self else { return .rejected }
            if !self.genericView.tableView.isEmpty, let view = self.genericView.tableView.item(at: 0).view  {
                view.pressureChange(with: event)
            }
            return .invoked
        }, with: self, for: .pressure, priority: .high)
        
        context.window.set(mouseHandler: { [weak self] event -> KeyHandlerResult in
            guard let `self` = self else {return .rejected}
            
            self.genericView.tableView.enumerateViews(with: { view -> Bool in
                view.updateMouse(animated: true)
                return true
            })
            
            return .invokeNext
        }, with: self, for: .mouseMoved, priority: .high)
        
        genericView.tableView.needUpdateVisibleAfterScroll = true
    }
    
    fileprivate func editVideoCover(for url: URL, media: TelegramMediaFile) {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            NSSound.beep()
            return
        }
        guard let edit = attachmentEdits.begin(for: url, urls: urls) else { return }
        editorDisposable.set(nil)
        let selectionAction = capturePendingAction()
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        let context = self.context
        analyticsMediaJourney?.step(.openCoverPicker)
        filePanel(with: photoExts, allowMultiple: false, for: context.window, analyticsContext: analyticsContext, cancelled: { [weak self] in
            guard selectionAction(), edit.cancel() else { return }
            self?.analyticsMediaJourney?.step(.cancelCoverPicker)
        }, completion: { [weak self] files in
            guard let self, !self.pendingActions.isClosed, !self.sent, selectionAction(), edit.isActive else { return }
            guard let files else {
                edit.discard()
                return
            }
            guard let first = files.first else {
                edit.discard()
                self.analyticsMediaJourney?.blocked(.emptySelection)
                return
            }
            let presentation = analyticsContext.beginPresentation()
            defer { presentation.end() }
            let settings: EditControllerSettings
            if let size = media.dimensions?.size {
                settings = .disableSizes(dimensions: SelectionRectDimensions.bestDimension(for: size), circle: false)
            } else {
                settings = .plain
            }
            let resultAction = self.chatInteraction.captureDeferredSendAction()
            EditImageModalController.load(URL(fileURLWithPath: first), context: context, settings: settings) { [weak self] editor in
                guard let self, !self.pendingActions.isClosed, !self.sent, edit.isActive, resultAction.isAvailable, self.urls.contains(url) else {
                    edit.discard()
                    return
                }
                guard let editor else {
                    edit.discard()
                    self.analyticsMediaJourney?.blocked(.preparation)
                    return
                }
                editor.analyticsContext = analyticsContext
                editor.onCancelled = { [weak self] in
                    guard edit.cancel(), resultAction.takeIfCurrent() else { return }
                    self?.analyticsMediaJourney?.step(.cancelEditor)
                }
                let subscription = MetaDisposable()
                self.editorDisposable.set(subscription)
                self.analyticsMediaJourney?.step(.openEditor)
                showModal(with: editor, for: context.window, animationType: .scaleCenter)
                subscription.set(analyticsContext.preservingPresentation(editor.result |> take(1) |> deliverOnMainQueue).start(next: { [weak self] new, _ in
                    guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), resultAction.takeIfCurrent(), self.urls.contains(url) else { return }
                    let previous = self.previews[url.path]
                    self.updateCustomPreview(url.path, new.path)
                    if previous != self.previews[url.path] {
                        self.analyticsMediaJourney?.step(.applyCover)
                    }
                }, completed: {
                    edit.discard()
                }))
            }
        })
    }

    fileprivate func removeVideoCover(for url: URL) {
        guard !pendingActions.isClosed, !sent else { return }
        guard !isRenderingEdit else {
            NSSound.beep()
            return
        }
        guard let edit = attachmentEdits.begin(for: url, urls: urls), edit.apply() else { return }
        editorDisposable.set(nil)
        let previous = previews[url.path]
        updateCustomPreview(url.path, nil)
        if previous != previews[url.path] {
            analyticsMediaJourney?.step(.removeCover)
        }
    }

    private func runVideoEditor(_ url: URL) {
        guard !pendingActions.isClosed, !sent, let edit = attachmentEdits.begin(for: url, urls: urls) else { return }
        editorDisposable.set(nil)
        let chatAction = chatInteraction.captureDeferredSendAction()
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = self.context
        let editor = EditVideoController(context: context, url: url, edited: editedVideos[url], completion: { [weak self] new, data in
            guard let self, !self.pendingActions.isClosed, !self.sent, edit.apply(), chatAction.takeIfCurrent(), let index = self.urls.firstIndex(of: url) else {
                return
            }
            if new != url, self.editedVideos[url] != nil {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
            self.editedVideos.removeValue(forKey: url)
            if let data = data {
                self.editedVideos[new] = data
            }
            if new != url, let preview = self.previews[url.path] {
                var previews = self.previews
                previews.removeValue(forKey: url.path)
                previews[new.path] = preview
                self.previews = previews
            }
            self.urls[index] = new
            self.analyticsMediaJourney?.step(.applyEditor)
        })
        editor.analyticsContext = analyticsContext
        editor.onCancelled = { [weak self] in
            guard edit.cancel(), chatAction.takeIfCurrent() else { return }
            self?.analyticsMediaJourney?.step(.cancelEditor)
        }
        self.analyticsMediaJourney?.step(.openEditor)
        showModal(with: editor, for: context.window, animationType: .scaleCenter)
    }
    
    private var canSendStickers: Bool {
        guard let peer = chatInteraction.peer else {
            return false
        }
        let sticker = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 0), partialReference: nil, resource: LocalFileMediaResource(fileId: 0), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "image/webp", size: nil, attributes: [.Sticker(displayText: "", packReference: nil, maskData: nil)], alternativeRepresentations: [])
        return peer.canSendMessage(chatInteraction.mode.isThreadMode, media: sticker, threadData: chatInteraction.presentation.threadInfo, cachedData: chatInteraction.presentation.cachedData)
    }
    
    public func runDrawer() {
        self.runEditor?(self.urls[0], false)
    }
    
    private func makeEffectPremiumAction() -> () -> Void {
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        let journey = analyticsMediaJourney
        let isCurrent = capturePendingAction()
        return { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent, isCurrent() else { return }
            journey?.step(.openEffectPremium)
            FeatureNavigationHooks.shared.showPremiumBoardingObserved(self.context, self.context.window, .messageEffects, false, nil, analyticsContext: analyticsContext)
        }
    }

    func togglePaidContent() {
        guard !pendingActions.isClosed, !sent else { return }
        if self.genericView.state.payAmount == nil {
            let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
            let childAction = PreviewSenderChildAction(context: analyticsContext, isCurrent: capturePendingAction())
            analyticsMediaJourney?.step(.openPrice)
            let controller = MediaPaidSetterController(context: context, callback: { [weak self] amount in
                childAction.resolve {
                    guard let self, !self.pendingActions.isClosed, !self.sent, amount > 0 else { return }
                    let previous = self.genericView.state.payAmount
                    let state = self.genericView.state.withUpdatedPayAmount(amount).withUpdatedIsSpoiler(false)
                    self.genericView.stateValueInteractiveUpdate?(state)
                    if previous != amount, self.genericView.state.payAmount == amount {
                        self.analyticsMediaJourney?.step(.applyPrice)
                    }
                }
            }, cancelled: { [weak self] in
                childAction.resolve {
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    self.analyticsMediaJourney?.step(.cancelPrice)
                }
            }, dismissed: {
                childAction.dismissed()
            })
            controller.analyticsContext = analyticsContext
            controller.current.analyticsContext = analyticsContext
            let onDeinit = controller.onDeinit
            controller.onDeinit = {
                onDeinit?()
                childAction.dismissed()
            }
            showModal(with: controller, for: context.window)
        } else {
            pendingActions.invalidate()
            let state = self.genericView.state.withUpdatedPayAmount(nil).withUpdatedIsSpoiler(false)
            self.genericView.stateValueInteractiveUpdate?(state)
            if self.genericView.state.payAmount == nil {
                analyticsMediaJourney?.step(.removePrice)
            }
        }
    }
    
    deinit {
        agentCaption?.disposable.dispose()
        inputInteraction.remove(observer: self)
        disposable.dispose()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        editorDisposable.dispose()
        senderOptionsDisposable.dispose()
        archiverStatusesDisposable.dispose()
        inputSwapDisposable.dispose()
        contextQueryState?.1.dispose()
        mediaPreparationQueues.forEach { $0.cancelAllOperations() }
        if !sent {
            for url in editedVideos.keys {
                PendingVideoRenders.shared.cancel(path: url.path)
            }
        }
        let placeholderIds = Array(placeholderSuccessorIds.with { $0 }.keys)
        _ = previewPlaceholderSuccessors.modify { current in
            var current = current
            for id in placeholderIds {
                current.removeValue(forKey: id)
            }
            return current
        }
    }
    
    public override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        closeAllPopovers(for: mainWindow)
    }
    
    public override func viewWillDisappear(_ animated: Bool) {
        pendingActions.close()
        pasteActions.close()
        pasteDisposable.dispose()
        richTextImportDisposable.dispose()
        attachmentEdits.close()
        editorDisposable.dispose()
        senderOptionsDisposable.dispose()
        if !sent { analyticsMediaJourney?.discard() }
        super.viewWillDisappear(animated)
        if !sent {
            chatInteraction.update({
                $0.updatedInterfaceState({ state in
                    var state = state
                    if let temp = temporaryInputState {
                        state = state.withUpdatedInputState(temp)
                    }
                    state = state.withUpdatedMessageEffect(self.contextChatInteraction.presentation.interfaceState.messageEffect)
                    return state
                })
            })
        }
        if !sent {
            for (_, cached) in cachedMedia {
                for media in cached.media {
                    if let media = media as? TelegramMediaFile, let resource = media.resource as? LocalFileArchiveMediaResource {
                        archiver.remove(.resource(resource))
                    }
                }
            }
        }
        window?.removeAllHandlers(for: self)
    }
    
    public override func becomeFirstResponder() -> Bool? {
        return true
    }
    public override func firstResponder() -> NSResponder? {
        return genericView.textView.inputView
    }
    
    private let asMedia: Bool
    private let attributedString: NSAttributedString?
    private let presentation: TelegramPresentationTheme?
    private let appFile: TelegramMediaFile?

    public init(appFile: TelegramMediaFile, chatInteraction: ChatInteraction, presentation: TelegramPresentationTheme? = nil, analyticsContext: AnalyticsContext? = nil) {
        let analyticsContext = chatInteraction.captureAnalyticsContext(inherited: analyticsContext ?? chatInteraction.captureAnalyticsContext())
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        self.presentation = presentation
        self._urls = []
        self.attributedString = nil
        self.appFile = appFile
        let context = chatInteraction.interactionContext
        self.asMedia = true
        self.context = context
        self.emoji = PreviewSenderUIHooks.shared.makeEmojies(context, presentation ?? theme)
        self.contextChatInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: context)
        inputContextHelper = InputContextHelper(chatInteraction: contextChatInteraction)
        self.chatInteraction = chatInteraction
        super.init(frame: NSMakeRect(0, 0, 320, 300))
        self.analyticsContext = analyticsContext
        self.contextChatInteraction.inheritedAnalyticsContext = analyticsContext
        self.emoji.analyticsContext = analyticsContext
        bar = .init(height: 0)

        contextChatInteraction.movePeerToInput = { [weak self] peer in
            if let strongSelf = self {
                let textInputState = strongSelf.genericView.textView.inputTextState.textInputState()
                strongSelf.contextChatInteraction.update({$0.withUpdatedEffectiveInputState(textInputState)})
                if let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) {
                    let inputText = textInputState.inputText
                    let name: String = peer.addressName ?? peer.compactDisplayTitle
                    let distance = inputText.distance(from: range.lowerBound, to: range.upperBound)
                    let replacementText = name + " "
                    let atLength = peer.addressName != nil ? 0 : 1
                    let range = strongSelf.contextChatInteraction.appendText(replacementText, selectedRange: textInputState.selectionRange.lowerBound - distance - atLength ..< textInputState.selectionRange.upperBound)
                    if peer.addressName == nil {
                        let state = strongSelf.contextChatInteraction.presentation.effectiveInput
                        var attributes = state.attributes
                        attributes.append(.uid(range.lowerBound ..< range.upperBound - 1, peer.id.id._internalGetInt64Value()))
                        let updatedState = ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
                        strongSelf.contextChatInteraction.update({$0.withUpdatedEffectiveInputState(updatedState)})
                    }
                }
            }
        }
        self.contextChatInteraction.add(observer: self)
        self.chatInteraction.add(observer: self)
    }

    public init(urls:[URL], chatInteraction:ChatInteraction, asMedia:Bool = true, attributedString: NSAttributedString? = nil, presentation: TelegramPresentationTheme? = nil, analyticsContext: AnalyticsContext? = nil) {
        let analyticsContext = chatInteraction.captureAnalyticsContext(inherited: analyticsContext ?? chatInteraction.captureAnalyticsContext())
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        self.presentation = presentation
        let filtred = urls.filter { url in
            return FileManager.default.fileExists(atPath: url.path)
        }.uniqueElements

        self._urls = filtred

        self.attributedString = attributedString
        self.appFile = nil
        let context = chatInteraction.interactionContext
        self.asMedia = asMedia
        self.context = context
        self.emoji = PreviewSenderUIHooks.shared.makeEmojies(context, presentation ?? theme)



        self.contextChatInteraction = ChatInteraction(chatLocation: chatInteraction.chatLocation, context: context)

        inputContextHelper = InputContextHelper(chatInteraction: contextChatInteraction)
        self.chatInteraction = chatInteraction
        super.init(frame:NSMakeRect(0, 0, 320, 300))
        self.analyticsContext = analyticsContext
        self.contextChatInteraction.inheritedAnalyticsContext = analyticsContext
        self.emoji.analyticsContext = analyticsContext
        bar = .init(height: 0)
        

        contextChatInteraction.movePeerToInput = { [weak self] peer in
            if let strongSelf = self {
                let textInputState = strongSelf.genericView.textView.inputTextState.textInputState()
                
                strongSelf.contextChatInteraction.update({$0.withUpdatedEffectiveInputState(textInputState)})
                if let (range, _, _) = textInputStateContextQueryRangeAndType(textInputState, includeContext: false) {
                    let inputText = textInputState.inputText
                    
                    let name:String = peer.addressName ?? peer.compactDisplayTitle

                    let distance = inputText.distance(from: range.lowerBound, to: range.upperBound)
                    let replacementText = name + " "
                    
                    let atLength = peer.addressName != nil ? 0 : 1
                    
                    let range = strongSelf.contextChatInteraction.appendText(replacementText, selectedRange: textInputState.selectionRange.lowerBound - distance - atLength ..< textInputState.selectionRange.upperBound)
                    
                    if peer.addressName == nil {
                        let state = strongSelf.contextChatInteraction.presentation.effectiveInput
                        var attributes = state.attributes
                        attributes.append(.uid(range.lowerBound ..< range.upperBound - 1, peer.id.id._internalGetInt64Value()))
                        let updatedState = ChatTextInputState(inputText: state.inputText, selectionRange: state.selectionRange, attributes: attributes)
                        strongSelf.contextChatInteraction.update({$0.withUpdatedEffectiveInputState(updatedState)})
                    }
                }
            }
        }
        
        self.contextChatInteraction.add(observer: self)
        self.chatInteraction.add(observer: self)
    }
    
    func showEmoji(for control: Control) {
        showPopover(for: control, with: emoji)
    }

    
    func processEnter(_ event: NSEvent) -> Bool {
        if FastSettings.checkSendingAbility(for: event) {
            return true
        }
        return false
    }
    
    
    public func isEqual(to other: Notifable) -> Bool {
        return false
    }
    
    public func notify(with value: Any, oldValue: Any, animated: Bool) {
        if let value = value as? PreviewContextState, let oldValue = oldValue as? PreviewContextState {
            if value.inputQueryResult != oldValue.inputQueryResult {
                self.updateSize(frame.width, animated: animated)
                inputContextHelper.context(with: value.inputQueryResult, for: self.genericView, relativeView: self.genericView.forHelperView, animated: animated)
            }
        } else if let value = value as? ChatPresentationInterfaceState, let oldValue = oldValue as? ChatPresentationInterfaceState {
            if value === self.contextChatInteraction.presentation {
                if value.effectiveInput.inputText != oldValue.effectiveInput.inputText || value.effectiveInput.attributes != oldValue.effectiveInput.attributes || value.interfaceState.messageEffect != oldValue.interfaceState.messageEffect {
                    pendingActions.invalidate()
                }
                if value.effectiveInput != oldValue.effectiveInput {
                    updateInput(value, prevState: oldValue, animated)
                }
                if value.interfaceState.messageEffect != oldValue.interfaceState.messageEffect {
                    self.genericView.updateMessageEffect(value.interfaceState.messageEffect, interactions: contextChatInteraction, animated: animated)
                }
            } else if value === self.chatInteraction.presentation {
                if value.slowMode != oldValue.slowMode {
                    let urls = self.urls
                    self.urls = urls
                }
                if value.sendPaidMessageStars != oldValue.sendPaidMessageStars, self.genericView.totalCount > 0 {
                    self.genericView.applyOptions(self.genericView.options, count: self.genericView.totalCount, canCollage: self.genericView.canCollage, canSpoiler: self.genericView.canSpoiler)
                }
            }
            if value.effectiveInput != oldValue.effectiveInput {
                self.genericView.textView.scrollToCursor()
            }
        }
    }
    
    
    private func updateInput(_ state:ChatPresentationInterfaceState, prevState: ChatPresentationInterfaceState, _ animated:Bool = true) -> Void {
        
        let input = state.effectiveInput
        let textInputContextState = textInputStateContextQueryRangeAndType(input, includeContext: false)
        let chatInteraction = self.contextChatInteraction
        var cleanup = true
        if let textInputContextState = textInputContextState {
            if textInputContextState.1.contains(.swapEmoji) {
                let stringRange = textInputContextState.0
                let range = NSRange(string: input.inputText, range: stringRange)
                if !input.isAnimatedEmoji(at: range) {
                    let query = String(input.inputText[stringRange])
                    let signal = InputSwapSuggestionsPanelItems(query, peerId: chatInteraction.peerId, context: chatInteraction.interactionContext)
                    |> deliverOnMainQueue
                    self.inputSwapDisposable.set(signal.start(next: { [weak self] files in
                        self?.genericView.updateTextInputSuggestions(files, chatInteraction: chatInteraction, range: range, animated: animated)
                    }))
                    cleanup = false
                }
            }
        }
        
        if cleanup {
            self.genericView.updateTextInputSuggestions([], chatInteraction: chatInteraction, range: NSMakeRange(0, 0), animated: animated)
            self.inputSwapDisposable.set(nil)
        }
        
        genericView.textView.set(input)
        
        self.updateContextQuery(NSMakeRange(input.selectionRange.lowerBound, input.selectionRange.upperBound - input.selectionRange.lowerBound))
    }

    
    func updateContextQuery(_ range: NSRange) {
        
        let animated: Bool = true
        let state = genericView.textView.interactions.presentation.textInputState()

        if let peer = chatInteraction.peer, let (possibleQueryRange, possibleTypes, _) = textInputStateContextQueryRangeAndType(state, includeContext: false) {
            
            if (possibleTypes.contains(.mention) && (peer.isGroup || peer.isSupergroup)) || possibleTypes.contains(.emoji) || possibleTypes.contains(.emojiFast) {
                let query = String(state.inputText[possibleQueryRange])
                if let (updatedContextQueryState, updatedContextQuerySignal) = chatContextQueryForSearchMention(chatLocations: [chatInteraction.chatLocation], possibleTypes.contains(.emoji) ? .emoji(query, firstWord: false) : possibleTypes.contains(.emojiFast) ? .emoji(query, firstWord: true) : .mention(query: query, includeRecent: false), currentQuery: self.contextQueryState?.0, context: context, filter: .filterSelf(includeNameless: true, includeInlineBots: false)) {
                    self.contextQueryState?.1.dispose()
                    var inScope = true
                    var inScopeResult: ((ChatPresentationInputQueryResult?) -> ChatPresentationInputQueryResult?)?
                    self.contextQueryState = (updatedContextQueryState, (updatedContextQuerySignal |> deliverOnMainQueue).start(next: { [weak self] result in
                        if let strongSelf = self {
                            if Thread.isMainThread && inScope {
                                inScope = false
                                inScopeResult = result
                            } else {
                                strongSelf.inputInteraction.update(animated: animated, {
                                    $0.updatedInputQueryResult { previousResult in
                                        return result(previousResult)
                                    }
                                })
                                
                            }
                        }
                    }))
                    inScope = false
                    if let inScopeResult = inScopeResult {
                        inputInteraction.update(animated: animated, {
                            $0.updatedInputQueryResult { previousResult in
                                return inScopeResult(previousResult)
                            }
                        })
                    }
                }
            } else {
                self.contextQueryState?.1.dispose()
                inputInteraction.update(animated: animated, {
                    $0.updatedInputQueryResult { _ in
                        return nil
                    }
                })
            }
            
            
        } else {
            self.contextQueryState?.1.dispose()
            inputInteraction.update(animated: animated, {
                $0.updatedInputQueryResult { _ in
                    return nil
                }
            })
        }
    }
    
    
    private func receivePasteURLs(_ signal: Signal<[URL], NoError>, completion: @escaping ([URL]) -> Void) {
        guard !pendingActions.isClosed, !sent else { return }
        let pasteAction = pasteActions.captureToken()
        let chatAction = chatInteraction.captureDeferredSendAction()
        let analyticsContext = self.analyticsContext ?? Analytics.shared.unresolvedContext()
        let subscription = MetaDisposable()
        pasteDisposable.set(subscription)
        guard !pendingActions.isClosed, !sent, pasteAction.isCurrent, chatAction.isAvailable else { return }
        subscription.set(analyticsContext.preservingPresentation(signal |> deliverOnMainQueue).start(next: { [weak self] urls in
            guard let self, !self.pendingActions.isClosed, !self.sent, pasteAction.take(), chatAction.takeIfCurrent() else { return }
            completion(urls)
        }))
    }

    func processPaste(_ pasteboard: NSPasteboard) -> Bool {
        guard !pendingActions.isClosed, !sent else { return false }
        
        let result = InputPasteboardParser.canProccessPasteboard(pasteboard, context: context)
        
    
        let pasteRtf:()->Bool = { [weak self] in
            guard let self, !self.pendingActions.isClosed, !self.sent else {
                return false
            }
            if let data = pasteboard.data(forType: .kInApp) {
                let decoder = AdaptedPostboxDecoder()
                if let decoded = try? decoder.decode(ChatTextInputState.self, from: data) {
                    let state = decoded.unique(isPremium: self.contextChatInteraction.interactionContext.isPremium)
                    self.contextChatInteraction.appendText(state.attributedString())
                    return true
                }
            }
            if let imported = InputPasteboardParser.attributedText(pasteboard) {
                self.richTextImportDisposable.paste(imported, interaction: self.contextChatInteraction) { [weak self] attributed, insert in
                    guard let self, !self.pendingActions.isClosed, !self.sent else { return }
                    let (attributed, attachments) = attributed.applyRtf()
                    insert(attributed)
                    if !attachments.isEmpty {
                        self.receivePasteURLs(prepareTextAttachments(attachments), completion: { [weak self] urls in
                            if !urls.isEmpty {
                                self?.insertAdditionUrls?(urls, .addPaste)
                            } else {
                                self?.analyticsMediaJourney?.blocked(.preparation)
                            }
                        })
                    }
                }
                return true
            }
            return false
        }
        
        if !result {
            self.receivePasteURLs(InputPasteboardParser.getPasteboardUrls(pasteboard, context: context), completion: { [weak self] urls in
                if urls.isEmpty {
                    _ = pasteRtf()
                } else {
                    self?.insertAdditionUrls?(urls, .addPaste)
                }
            })
        } else {
            if pasteRtf() {
                return true
            }
        }
        
        return !result
    }
    
    func textViewSize(_ textView: TGModernGrowingTextView!) -> NSSize {
        return NSMakeSize(textView.frame.width, textView.frame.height)
    }
    
    public override func viewClass() -> AnyClass {
        return PreviewSenderView.self
    }
    

    public override func initializer() -> NSView {
        return PreviewSenderView(frame: frame, theme: presentation ?? theme)
    }
    
    public override func didResizeView(_ size: NSSize, animated: Bool) {
        self.genericView.updateHeight(size.height, animated)
    }
    
    public override func updateFrame(_ frame: NSRect, transition: ContainedViewLayoutTransition) {
        super.updateFrame(frame, transition: transition)
    }
    
}

extension PreviewSenderController {
    fileprivate func beginAgentCaption(resend: @escaping () -> Void) -> Bool {
        guard !agentCaptionBypass else {
            return false
        }
        if let pending = agentCaption {
            agentCaption = nil
            pending.disposable.dispose()
            pending.glow?.finish()
            return false
        }
        let state = genericView.textView.interactions.presentation.textInputState()
        guard chatInteraction.mode.customChatContents == nil, !state.inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let marked = ChatAgentMarkup.encode(state), let hook = ChatAgentHooks.shared.transform, let signal = hook(chatInteraction.peerId, .caption, marked) else {
            return false
        }
        let original = state.inputText
        agentCaptionToken += 1
        let token = agentCaptionToken
        let disposable = MetaDisposable()
        var glow: ChatAgentGlow?
        let box = genericView.textContainerView
        if let host = genericView.layer, box.frame.width > 0, box.frame.height > 0 {
            glow = ChatAgentGlow(host: host, rect: genericView.convert(box.bounds, from: box), cornerRadius: min(18, box.frame.height / 2))
            glow?.show()
        }
        agentCaption = (token, disposable, glow)
        disposable.set((signal |> take(1) |> deliverOnMainQueue).start(next: { [weak self] text in
            guard let self, let pending = self.agentCaption, pending.token == token else {
                return
            }
            self.agentCaption = nil
            pending.glow?.finish()
            guard self.genericView.textView.interactions.presentation.textInputState().inputText == original else {
                return
            }
            if text != marked, let updated = ChatAgentMarkup.decode(text, original: state) {
                self.genericView.textView.set(updated)
            }
            self.agentCaptionBypass = true
            resend()
            self.agentCaptionBypass = false
        }))
        return true
    }
}
