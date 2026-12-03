import Cocoa
import LoomUI
import AppAnalytics
import InputView
import TGUIKit
import SwiftSignalKit
import TelegramCore
import Translate
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import TelegramMediaUtils
import TelegramMediaResources
import InAppSettings
import Localization
import ColorPalette
import MessageUtils
import FoundationUtils
import ChatHistoryModel
import AlertsUI
import FilePanels
import LocalAnimations
import MessageTextUtils
import PremiumUI
import StarsUI
import HiddenChats

@available(macOS 10.15, *)
func showWalletSendMoney(chatInteraction: ChatInteraction, user: TelegramUser, flyIntoChat: Bool, morphSource: (() -> NSView?)? = nil) {
    showWalletSendMoney(chatInteraction: chatInteraction, recipient: .peer(user), flyIntoChat: flyIntoChat, morphSource: morphSource)
}

@available(macOS 10.15, *)
func showWalletSendMoney(chatInteraction: ChatInteraction, recipient: ChatWalletSendRecipient, flyIntoChat: Bool, morphSource: (() -> NSView?)? = nil) {
    let context = chatInteraction.context
    let peerId: PeerId
    switch recipient {
    case let .peer(user):
        peerId = user.id
    case .address:
        peerId = chatInteraction.peerId
    }
    let analyticsContext = chatInteraction.captureAnalyticsContext().restricting(peerId: peerId)
    let presentation = analyticsContext.beginPresentation()
    defer { withExtendedLifetime(presentation) {} }
    guard let walletContext = AppActions.perform(.chatInputWalletContext, context) ?? nil else {
        return
    }
    var acceptedTransferAnimation = false
    let handlers = ChatWalletSendHandlers(transferAnimationWillStart: !flyIntoChat ? nil : { [weak chatInteraction] id in
        let presentation = analyticsContext.beginPresentation()
        withExtendedLifetime(presentation) { chatInteraction?.walletTransferAnimation?.prepare(id: id) }
    }, transferAnimation: !flyIntoChat ? nil : { [weak chatInteraction] id, source in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        acceptedTransferAnimation = chatInteraction?.walletTransferAnimation?.receive(id: id, source: source) ?? false
        return acceptedTransferAnimation
    }, completed: { [weak chatInteraction] in
        let presentation = analyticsContext.beginPresentation()
        defer { withExtendedLifetime(presentation) {} }
        if !acceptedTransferAnimation {
            chatInteraction?.scrollToLatest(true)
        }
    })
    if let controller = ChatInputWalletAppActions.makeWalletSendControllerObserved(context, walletContext, recipient, handlers, analyticsContext: analyticsContext) {
        showModal(with: controller, for: context.window, morphSource: morphSource)
    }
}

enum ChatInputAttachMenu {
    static let buttonSize: CGFloat = 40
    static let collapsedHeight: CGFloat = buttonSize
    static let expandedHeight: CGFloat = 74

    static func canAttachPoll(peer: Peer, mainPeer: Peer?, accountPeerId: PeerId) -> Bool {
        var canAttachPoll = peer.id == accountPeerId
        if (peer.isGroup || peer.isSupergroup) && !peer.isMonoForum {
            canAttachPoll = true
        }
        if mainPeer?.isBot == true {
            canAttachPoll = true
        }
        if let channel = peer as? TelegramChannel, channel.hasPermission(.sendText) {
            canAttachPoll = true
        }
        return canAttachPoll && permissionText(from: peer, for: .banSendPolls) == nil
    }

    static func make(chatInteraction: ChatInteraction, anchor: @escaping () -> NSView?) -> ContextMenu? {
        let context = chatInteraction.interactionContext
        guard let peer = chatInteraction.presentation.peer else {
            return nil
        }
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }
        var items: [ContextMenuItem] = []
        if let editState = chatInteraction.presentation.interfaceState.editState, editState.message.pendingProcessingAttribute == nil {
            if let media = editState.originalMedia, media is TelegramMediaFile || media is TelegramMediaImage {
                if editState.message.groupingKey == nil {
                    items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                        chatInteraction.updateEditingMessageMedia(nil, true)
                    }, itemImage: MenuAnimation.menu_shared_media.value))

                    items.append(ContextMenuItem(L.inputAttach.popoverFile, handler: {
                        chatInteraction.updateEditingMessageMedia(nil, false)
                    }, itemImage: MenuAnimation.menu_file.value))

                    if media is TelegramMediaImage {
                        items.append(ContextMenuItem(L.edit.messageEditCurrentPhoto, handler: {
                            chatInteraction.editEditingMessagePhoto(media as! TelegramMediaImage)
                        }, itemImage: MenuAnimation.menu_edit.value))
                    }
                } else {
                    if let _ = editState.message.anyMedia as? TelegramMediaImage {
                        items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                            chatInteraction.updateEditingMessageMedia(mediaExts, true)
                        }, itemImage: MenuAnimation.menu_edit.value))
                    } else if let file = editState.message.anyMedia as? TelegramMediaFile {
                        if file.isVideoFile {
                            items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                                chatInteraction.updateEditingMessageMedia(mediaExts, true)
                            }, itemImage: MenuAnimation.menu_shared_media.value))
                        }
                        if file.isMusic {
                            items.append(ContextMenuItem(L.inputAttach.popoverMusic, handler: {
                                chatInteraction.updateEditingMessageMedia(audioExts, false)
                            }, itemImage: MenuAnimation.menu_music.value))
                        } else {
                            items.append(ContextMenuItem(L.inputAttach.popoverFile, handler: {
                                chatInteraction.updateEditingMessageMedia(nil, false)
                            }, itemImage: MenuAnimation.menu_file.value))
                        }
                    }
                }
            } else if editState.message.pendingProcessingAttribute == nil {
                if editState.message.media.isEmpty {
                    items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                        chatInteraction.updateEditingMessageMedia(nil, true)
                    }, itemImage: MenuAnimation.menu_shared_media.value))

                    items.append(ContextMenuItem(L.inputAttach.popoverFile, handler: {
                        chatInteraction.updateEditingMessageMedia(nil, false)
                    }, itemImage: MenuAnimation.menu_file.value))
                }
            }
        } else if chatInteraction.presentation.interfaceState.editState == nil {

            let peerId = chatInteraction.peerId

            if let slowMode = chatInteraction.presentation.slowMode, slowMode.hasLocked {
                showSlowModeTimeoutTooltip(slowMode, for: anchor() ?? NSView())
                return ContextMenu()
            }

            if let channel = peer as? TelegramChannel {
                if channel.hasPermission(.sendPhoto) && channel.hasPermission(.sendVideo) {
                    items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                        chatInteraction.attachPhotoOrVideo(nil)
                    }, itemImage: MenuAnimation.menu_shared_media.value))
                } else {
                    if channel.hasPermission(.sendPhoto) {
                        items.append(ContextMenuItem(L.inputAttach.popoverPhoto, handler: {
                            chatInteraction.attachPhotoOrVideo(.photo)
                        }, itemImage: MenuAnimation.menu_shared_media.value))
                    } else if channel.hasPermission(.sendVideo) {
                        items.append(ContextMenuItem(L.inputAttach.popoverVideo, handler: {
                            chatInteraction.attachPhotoOrVideo(.video)
                        }, itemImage: MenuAnimation.menu_shared_media.value))
                    }
                }
            } else {
                items.append(ContextMenuItem(L.inputAttach.popoverPhotoOrVideo, handler: {
                    chatInteraction.attachPhotoOrVideo(nil)
                }, itemImage: MenuAnimation.menu_shared_media.value))
            }

            if let shortcuts = chatInteraction.presentation.shortcuts, let peer = chatInteraction.peer, chatInteraction.presentation.chatMode == .history {
                if peer.isUser && !peer.isBot {
                    if !shortcuts.items.isEmpty, context.isPremium {
                        items.append(ContextMenuItem(L.chat.inputAttachQuickReply, handler: {
                            chatInteraction.clearInput()
                            chatInteraction.appendText(.initialize(string: "/"))
                        }, itemImage: MenuAnimation.menu_reply.value))
                    }
                }
            }

            let chatMode = chatInteraction.presentation.chatMode

            let replyTo = chatInteraction.presentation.interfaceState.replyMessageId?.messageId ?? chatInteraction.chatLocation.threadMsgId

            let threadId = chatInteraction.presentation.chatLocation.threadId

            let acceptMode = chatMode == .history || (chatMode.isThreadMode || chatMode.isTopicMode)

            let isAssistant = chatInteraction.mode.customChatContents?.kind.isAIAssistant == true

            if !isAssistant, let peer = chatInteraction.presentation.mainPeer {
                if context.premiumLimits.show_premium_gift_in_attach_menu, !peer.isPremium, peer.isUser {
                    items.append(ContextMenuItem(L.inputAttach.popoverGift, handler: {
                        if let gifting = GiftingController(context: context, peerId: peerId, isBirthday: false) {
                            showModal(with: gifting, for: context.window, morphSource: anchor)
                        }
                    }, itemImage: MenuAnimation.menu_gift.value))
                }
            }

            if #available(macOS 10.15, *), !isAssistant, context.appConfiguration.getBoolValue("wallet_available", orElse: false), chatMode != .scheduled, let user = peer as? TelegramUser,
               user.canBeDirectRecipient(accountPeerId: context.peerId) {
                items.append(ContextMenuItem(L.chatInput.attachViewMoney, handler: {
                    showWalletSendMoney(chatInteraction: chatInteraction, user: user, flyIntoChat: true, morphSource: anchor)
                }, itemImage: MenuAnimation.menu_gram.value))
            }

            if acceptMode, !isAssistant, let peer = chatInteraction.presentation.peer {
                let hiddenChats = HiddenChatsContext.context(for: context.account).current
                for attach in chatInteraction.presentation.attachItems where hiddenChats.allowsActivity(from: attach.peer.id) {

                    var value: (NSColor, ContextMenuItem)-> AppMenuItemImageDrawable
                    if let file = attach.icons[.macOSAnimated] {
                        value = MenuRemoteAnimation(context, file: file, bot: attach.peer._asPeer(), thumb: MenuAnimation.menu_webapp_placeholder).value
                    } else {
                        value = MenuAnimation.menu_folder_bot.value
                    }
                    var canAddAttach: Bool
                    if peer.isUser {
                        canAddAttach = attach.peerTypes.contains(.all) || attach.peerTypes.contains(.user)
                    } else if peer.isBot {
                        canAddAttach = attach.peerTypes.contains(.all) || attach.peerTypes.contains(.bot) || (attach.peerTypes.contains(.sameBot) && attach.peer.id == peer.id)
                    } else if peer.isGroup || peer.isSupergroup {
                        canAddAttach = attach.peerTypes.contains(.all) || attach.peerTypes.contains(.group)
                    } else if peer.isChannel, !peer.hasBannedRights(.banSendText) {
                        canAddAttach = attach.peerTypes.contains(.all) || attach.peerTypes.contains(.channel)
                    } else {
                        canAddAttach = false
                    }

                    canAddAttach = canAddAttach && attach.flags.contains(.showInAttachMenu)

                    if canAddAttach {
                        let bot = attach
                        items.append(ContextMenuItem(attach.shortName, handler: {
                            chatOpenAttachMenuBot(bot, context: context, peerId: peerId, threadId: threadId, replyId: replyTo, analyticsContext: analyticsContext)
                        }, itemImage: value))
                    }
                }
            }
            if let channel = peer as? TelegramChannel {
                if permissionText(from: channel, for: .banSendFiles) == nil {
                    items.append(ContextMenuItem(L.inputAttach.popoverFile, handler: {
                        chatInteraction.attachFile(false)
                    }, itemImage: MenuAnimation.menu_file.value))
                }
            } else {
                items.append(ContextMenuItem(L.inputAttach.popoverFile, handler: {
                    chatInteraction.attachFile(false)
                }, itemImage: MenuAnimation.menu_file.value))
            }


            if let channel = peer as? TelegramChannel {
                if channel.hasPermission(.sendPhoto) {
                    items.append(ContextMenuItem(L.inputAttach.popoverPicture, handler: {
                        chatInteraction.attachPicture()
                    }, itemImage: MenuAnimation.menu_camera.value))
                }
            } else {
                items.append(ContextMenuItem(L.inputAttach.popoverPicture, handler: {
                    chatInteraction.attachPicture()
                }, itemImage: MenuAnimation.menu_camera.value))
            }


            let canAttachPoll = !isAssistant && ChatInputAttachMenu.canAttachPoll(peer: peer, mainPeer: chatInteraction.presentation.mainPeer, accountPeerId: context.peerId)
            var canAttachLocation: Bool = true
            var canAttachTodo: Bool = true

            if let peer = chatInteraction.presentation.peer, peer.isChannel {
                canAttachTodo = false
            }

            if let channel = peer as? TelegramChannel, !channel.hasPermission(.sendText) {
                canAttachLocation = false
            }

            if canAttachPoll {
                items.append(ContextMenuItem(L.inputAttach.popoverPoll, handler: {
                    if let permissionText = permissionText(from: peer, for: .banSendPolls) {
                        showModalText(for: context.window, text: permissionText)
                        return
                    }
                    ChatNavigationHooks.shared.showNewPoll(chatInteraction, .new, chatInteraction.interactionContext.window, anchor)
                }, itemImage: MenuAnimation.menu_poll.value))
            }

            items.append(ContextMenuItem(L.inputAttach.audio, handler: {
                if let permissionText = permissionText(from: peer, for: .banSendFiles) {
                    showModalText(for: context.window, text: permissionText)
                    return
                }
                chatInteraction.attachAudio(anchor)
            }, itemImage: MenuAnimation.menu_music.value))

            if canAttachTodo, context.isPremium {
                let item = ContextMenuItem(L.inputAttach.popoverChecklist, handler: {
                    if let permissionText = permissionText(from: peer, for: .banSendPolls) {
                        showModalText(for: context.window, text: permissionText)
                        return
                    }
                    if !context.isPremium {
                        prem(with: PremiumBoardingController(context: context, source: .todo, openFeatures: true), for: context.window, morphSource: anchor)
                    } else {
                        ChatNavigationHooks.shared.showNewTodo(chatInteraction, .create, chatInteraction.interactionContext.window, anchor)
                    }
                }, itemImage: MenuAnimation.menu_list.value, locked: !context.isPremium)
                items.append(item)
            }

            if canAttachLocation {
                items.append(ContextMenuItem(L.inputAttach.popoverLocation, handler: {
                    if let permissionText = permissionText(from: peer, for: .banSendText) {
                        showModalText(for: context.window, text: permissionText)
                        return
                    }
                    chatInteraction.attachLocation(anchor)
                }, itemImage: MenuAnimation.menu_location.value))
            }

            if #available(macOS 12, *), chatInteraction.interactionContext.appConfiguration.isRichTextEditorEnabled {
                items.append(ContextMenuItem(L.richTextEditor.attachTitle, handler: {
                    showRichTextEditor(chatInteraction: chatInteraction, morphSource: anchor)
                }, itemImage: MenuAnimation.menu_article.value))
            }
        }


        if !items.isEmpty {
            let menu = ContextMenu(betterInside: true)
            menu.delegate = menu
            var menuPresentation: AnalyticsPresentation? = analyticsContext.beginPresentation()
            menu.onShow = { _ in
                menuPresentation = analyticsContext.beginPresentation()
            }
            menu.onClose = {
                menuPresentation?.end()
                menuPresentation = nil
            }
            for item in items {
                menu.addItem(item)
            }
            return menu
        }
        return nil
    }
}

extension ChatInteraction {
    func openAIEditor(morphSource: (() -> NSView?)?) {
        let draft = presentation.effectiveInput
        let text = draft.inputText
        let editMessageId = presentation.interfaceState.editState?.message.id
        guard !text.isEmpty else { return }
        let analyticsContext = captureAnalyticsContext()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = interactionContext
        let language = Translate.detectLanguage(for: text)
        let apply: (NSAttributedString, Bool) -> Void = { [weak self] translated, send in
            guard let self,
                  self.presentation.state == .normal || self.presentation.state == .editing,
                  (self.presentation.interfaceState.editState?.loadingState ?? EditStateLoading.none) == EditStateLoading.none,
                  self.presentation.interfaceState.editState?.message.id == editMessageId else {
                return
            }
            let current = self.captureAnalyticsContext(inherited: analyticsContext)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            let input = current.isExcluded || current.scope?.isValid != true ? chatInputTextExcludingAnalytics(translated) : translated
            let inputState = ChatTextInputState(attributedText: input, selectionRange: input.length ..< input.length)
            self.applyAIEditorDraft(inputState)
            if send {
                if let sendAIEditorResult = self.sendAIEditorResult {
                    sendAIEditorResult()
                } else {
                    self.sendMessage(true, nil, nil)
                }
            }
        }
        if let modal = ChatInputAppActions.makeTranslateModalObserved(context, language, appAppearance.languageCode, draft, alwaysUsePeerId: editMessageId == nil ? alwaysUseAIEditorPeerId : nil, analyticsContext: analyticsContext, onUse: { translated in
            apply(translated, false)
        }, onSend: { translated in
            apply(translated, true)
        }) {
            showModal(with: modal, for: context.window, morphSource: morphSource)
        }
    }
}

final class ChatInputAttachModel {
    let chatInteraction: ChatInteraction
    let icon: ChatInputButtonLoomSlot
    let ai: ChatInputButtonLoomSlot
    let width: CGFloat
    var onMorphHoldChange: ((Bool) -> Void)?
    private(set) var isMorphHeld = false
    private(set) var isAIVisible = false
    private let glassDrag = ChatInputGlassDrag()
    private var attachAnchor: ChatInputActionAnchor?
    private var aiAnchor: ChatInputActionAnchor?
    private var chatTheme: TelegramPresentationTheme?
    private var theme: TelegramPresentationTheme {
        return chatInputResolvedTheme(chatTheme)
    }

    var screens: [ChatInputPartScreen] {
        [icon.screen, ai.screen]
    }

    var isHidden: Bool = false {
        didSet {
            guard isHidden != oldValue else { return }
            icon.screen.view.isHidden = isHidden
            ai.screen.view.isHidden = isHidden
        }
    }

    var height: CGFloat {
        isAIVisible ? ChatInputAttachMenu.expandedHeight : ChatInputAttachMenu.collapsedHeight
    }

    init?(chatInteraction: ChatInteraction) {
        let width: CGFloat = chatInteraction.mode.customChatLink != nil ? 20 : 40
        let theme = chatInputResolvedTheme(nil)
        let frame = NSMakeRect(0, 0, width, ChatInputAttachMenu.buttonSize)
        guard let icon = ChatInputButtonLoomSlot(context: chatInteraction.context, role: "attach", frame: frame, image: theme.icons.chat_input_attach, tappable: true, press: 1, label: L.voiceOver.attachMedia) else { return nil }
        guard let ai = ChatInputButtonLoomSlot(context: chatInteraction.context, role: "ai", frame: frame, image: theme.icons.chat_input_ai, tappable: true, press: 1.03, label: L.voiceOver.commonTranslate) else { return nil }
        self.chatInteraction = chatInteraction
        self.width = width
        self.icon = icon
        self.ai = ai
        icon.screen.role = "attach"
        ai.screen.role = "ai"
        ai.set(visible: false, animated: false)
        if chatInteraction.mode.customChatLink != nil {
            isHidden = true
            icon.screen.view.isHidden = true
            ai.screen.view.isHidden = true
        }
        icon.onTap = { [weak self] in
            guard let self else { return }
            self.showMenu(acceptsCurrentClick: self.icon.screen.menuView?.runtime.isHandlingDirectInput == true)
        }
        icon.onLong = { [weak self] in
            self?.showMenu()
        }
        icon.onMenu = { [weak self] in
            self?.showMenu()
        }
        icon.onDrag = { [weak self] dx, dy, ended in
            self?.glassDrag.drag(dx, dy, ended)
        }
        ai.onTap = { [weak self] in
            self?.runAITranslate()
        }
    }

    deinit {
        attachAnchor?.removeFromSuperview()
        aiAnchor?.removeFromSuperview()
    }

    func attach(to document: ChatInputDocumentHost) {
        icon.screen.attach(to: document, role: "attach")
        ai.screen.attach(to: document, role: "ai")
    }

    private func place(_ current: inout ChatInputActionAnchor?, _ screen: ChatInputPartScreen) -> ChatInputActionAnchor? {
        guard let parent = screen.menuAnchor else {
            return current?.superview != nil ? current : nil
        }
        let anchor = ChatInputActionAnchor.place(&current, screen: screen, rect: parent.bounds)
        anchor?.autoresizingMask = [.width, .height]
        return anchor
    }

    var morphSource: NSView? {
        let anchor: ChatInputActionAnchor?
        if icon.screen.isAttached {
            anchor = icon.screen.placeAttachActionAnchor(&attachAnchor)
        } else {
            anchor = place(&attachAnchor, icon.screen)
        }
        if let anchor {
            anchor.layer?.cornerRadius = min(anchor.frame.width, anchor.frame.height) / 2
        }
        anchor?.onHold = { [weak self] held in
            self?.morphHoldDidChange(held)
        }
        return anchor
    }

    var aiMorphSource: NSView? {
        place(&aiAnchor, ai.screen)
    }

    private func morphHoldDidChange(_ isHeld: Bool) {
        isMorphHeld = isHeld
        icon.set(held: isHeld)
        onMorphHoldChange?(isHeld)
    }

    var contextMenu: () -> ContextMenu? {
        return { [weak self] in
            guard let self else {
                return ContextMenu()
            }
            return ChatInputAttachMenu.make(chatInteraction: self.chatInteraction, anchor: { [weak self] in self?.morphSource })
        }
    }

    private func showMenu(acceptsCurrentClick: Bool = true) {
        guard let menu = contextMenu(), let anchor = morphSource ?? icon.screen.menuAnchor, let window = anchor.window else { return }
        let click = NSApp.currentEvent.flatMap { event in
            acceptsCurrentClick && event.window === window && [.leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp].contains(event.type) ? event : nil
        }
        let point = anchor.convert(NSPoint(x: anchor.bounds.midX, y: anchor.bounds.midY), to: nil)
        guard let event = icon.screen.menuEvent ?? click ?? NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return }
        AppMenu.show(menu: menu, event: event, for: anchor)
    }

    private func runAITranslate() {
        chatInteraction.openAIEditor(morphSource: { [weak self] in self?.aiMorphSource })
    }

    func setAI(visible: Bool, transition: ContainedViewLayoutTransition) {
        guard visible != isAIVisible else { return }
        isAIVisible = visible
        ai.set(visible: visible, animated: transition.isAnimated)
        if !visible {
            aiAnchor?.removeFromSuperview()
            aiAnchor = nil
        }
    }

    func setGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) {
        glassDrag.press = press
        glassDrag.size = { [weak self] in
            NSMakeSize(self?.width ?? ChatInputAttachMenu.buttonSize, ChatInputAttachMenu.buttonSize)
        }
    }

    func updateLocalizationAndTheme(theme: PresentationTheme) {
        chatTheme = theme as? TelegramPresentationTheme
        icon.update(image: self.theme.icons.chat_input_attach)
        ai.update(image: self.theme.icons.chat_input_ai)
    }
}
