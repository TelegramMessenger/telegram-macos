import ChatCore
import QuartzCore
import ChatPermissions
import LoomUI
import LoomCore
import AppAnalytics
import InputView
import LoomAppKit; import FoundationUtils
import TelegramCore
import OnDeviceSpeech
import Postbox
import TelegramContext
import TelegramTheme
import TelegramUtils
import TelegramMedia
import ChatModeTypes
import ChatHistoryModel
import LocalAnimations
import FeatureNavigation
import InputDataUI
import HiddenChats

enum ChatInputAttachMenu {
    static let buttonSize: CGFloat = 40
    static let collapsedHeight: CGFloat = buttonSize
    static let expandedHeight: CGFloat = 74

    static func pollFacts(peer: Peer, mainPeer: Peer?, accountPeerId: PeerId, cachedData: CachedPeerData?) -> LoomRecord {
        LoomRecord([
            "saved": .bool(peer.id == accountPeerId), "group": .bool(peer.isGroup),
            "supergroup": .bool(peer.isSupergroup), "monoforum": .bool(peer.isMonoForum),
            "mainBot": .bool(mainPeer?.isBot == true), "channelCanPost": .bool((peer as? TelegramChannel)?.hasPermission(.sendText) == true),
            "pollBanned": .bool(permissionText(from: peer, for: .banSendPolls, cachedData: cachedData) != nil),
        ])
    }

    private static func editFacts(_ editState: ChatEditState) -> Value {
        let file = editState.message.anyMedia as? TelegramMediaFile
        return .record(LoomRecord([
            "processing": .bool(editState.message.pendingProcessingAttribute != nil),
            "originalFile": .bool(editState.originalMedia is TelegramMediaFile), "originalImage": .bool(editState.originalMedia is TelegramMediaImage),
            "empty": .bool(editState.message.media.isEmpty), "grouped": .bool(editState.message.groupingKey != nil),
            "image": .bool(editState.message.anyMedia is TelegramMediaImage), "file": .bool(file != nil),
            "video": .bool(file?.isVideoFile == true), "music": .bool(file?.isMusic == true),
        ]))
    }

    static func make(chatInteraction: ChatInteraction, document: ChatInputDocumentHost?, morphRegion: @escaping () -> ModalMorphRegion?) -> LoomMenuHost? {
        let context = chatInteraction.interactionContext
        let presentation = chatInteraction.presentation
        guard let peer = presentation.peer else { return nil }
        let analyticsContext = chatInteraction.captureAnalyticsContext()
        let analyticsPresentation = analyticsContext.beginPresentation()
        defer { analyticsPresentation.end() }

        let editState = presentation.interfaceState.editState
        let slowMode = presentation.slowMode
        let plan: LoomRecord
        let bots: [AttachMenuBot]
        if let editState {
            bots = []
            plan = ChatInputRootPlanner.shared.resolve("attachmentMenu", [
                .record(LoomRecord(["edit": editFacts(editState)])), .list([])
            ], document: document, cache: false)
        } else {
            let mode = presentation.chatMode
            let mainPeer = presentation.mainPeer
            let peerFacts = pollFacts(peer: peer, mainPeer: mainPeer, accountPeerId: context.peerId, cachedData: presentation.cachedData).merging([
                "user": .bool(peer.isUser), "bot": .bool(peer.isBot), "channel": .bool(peer.isChannel),
                "channelBansText": .bool(peer.hasBannedRights(.banSendText)),
            ])
            let supportsWallet: Bool
            if #available(macOS 10.15, *) { supportsWallet = true } else { supportsWallet = false }
            let supportsEditor: Bool
            if #available(macOS 12, *) { supportsEditor = true } else { supportsEditor = false }
            let facts: Value = .record(LoomRecord([
                "peer": .record(peerFacts), "slow": .bool(slowMode?.hasLocked == true),
                "photos": .bool(presentation.canAttach(.photos)), "videos": .bool(presentation.canAttach(.videos)),
                "files": .bool(presentation.canAttach(.files)), "music": .bool(presentation.canAttach(.music)),
                "polls": .bool(presentation.canAttach(.polls)), "location": .bool(presentation.canAttach(.location)),
                "shortcuts": .bool(presentation.shortcuts?.items.isEmpty == false), "premium": .bool(context.isPremium),
                "history": .bool(mode == .history), "thread": .bool(mode.isThreadMode), "topic": .bool(mode.isTopicMode),
                "scheduled": .bool(mode == .scheduled), "assistant": .bool(chatInteraction.mode.customChatContents?.kind.isAIAssistant == true),
                "interactionUser": .bool(chatInteraction.peer?.isUser == true), "interactionBot": .bool(chatInteraction.peer?.isBot == true),
                "mainUser": .bool(mainPeer?.isUser == true), "mainPremium": .bool(mainPeer?.isPremium == true),
                "giftMenu": .bool(context.premiumLimits.show_premium_gift_in_attach_menu),
                "walletSupported": .bool(supportsWallet), "wallet": .bool(context.appConfiguration.getBoolValue("wallet_available", orElse: false)),
                "moneyRecipient": .bool((peer as? TelegramUser)?.canBeDirectRecipient(accountPeerId: context.peerId) == true),
                "editorSupported": .bool(supportsEditor), "editor": .bool(context.appConfiguration.isRichTextEditorEnabled),
                "assistantLayout": .bool(chatInteraction.assistantLayout), "restricted": .bool(presentation.textRestriction != nil),
            ]))
            if presentation.attachItems.isEmpty {
                bots = []
            } else {
                let hiddenChats = HiddenChatsContext.context(for: context.account).current
                bots = presentation.attachItems.filter { hiddenChats.allowsActivity(from: $0.peer.id) }
            }
            let botFacts: [Value] = bots.enumerated().map { index, bot in
                .record(LoomRecord([
                    "index": .int(index), "title": .string(bot.shortName), "inMenu": .bool(bot.flags.contains(.showInAttachMenu)),
                    "matchesPeer": .bool(bot.peer.id == peer.id), "all": .bool(bot.peerTypes.contains(.all)), "user": .bool(bot.peerTypes.contains(.user)),
                    "bot": .bool(bot.peerTypes.contains(.bot)), "sameBot": .bool(bot.peerTypes.contains(.sameBot)),
                    "group": .bool(bot.peerTypes.contains(.group)), "channel": .bool(bot.peerTypes.contains(.channel)),
                ]))
            }
            plan = ChatInputRootPlanner.shared.resolve("attachmentMenu", [facts, .list(botFacts)], document: document, cache: false)
        }

        if plan["slowMode"]?.isTruthy == true, let slowMode {
            if let region = morphRegion() { showSlowModeTimeoutTooltip(slowMode, for: region.view, rect: region.rect) }
            return nil
        }
        let peerId = chatInteraction.peerId
        let replyTo = presentation.interfaceState.replyMessageId?.messageId ?? chatInteraction.chatLocation.threadMsgId
        let threadId = presentation.chatLocation.threadId

        func guarded(_ kind: ChatAttachmentPicker, _ action: @escaping () -> Void) -> () -> Void {
            {
                if let text = chatInteraction.presentation.attachRestrictionText(kind) {
                    LoomAppUI.toast(text, for: context.window)
                    return
                }
                action()
            }
        }

        let items = (plan["rows"]?.asList ?? []).compactMap { value -> ContextMenuItem? in
            guard case let .record(row) = value, let title = row["title"]?.asString,
                  let iconName = row["icon"]?.asString, let icon = MenuAnimation(rawValue: iconName) else { return nil }
            let action: () -> Void
            switch row["id"]?.asString {
            case "editMedia": action = { chatInteraction.updateEditingMessageMedia(nil, true) }
            case "editFile": action = { chatInteraction.updateEditingMessageMedia(nil, false) }
            case "editGalleryMedia": action = { chatInteraction.updateEditingMessageMedia(FeatureFilePanelsHooks.mediaExts, true) }
            case "editAudio": action = { chatInteraction.updateEditingMessageMedia(FeatureFilePanelsHooks.audioExts, false) }
            case "editCurrentPhoto":
                guard let image = editState?.originalMedia as? TelegramMediaImage else { return nil }
                action = { chatInteraction.editEditingMessagePhoto(image) }
            case "photosAndVideos": action = { chatInteraction.attachPhotoOrVideo(nil) }
            case "photos": action = { chatInteraction.attachPhotoOrVideo(.photo) }
            case "videos": action = { chatInteraction.attachPhotoOrVideo(.video) }
            case "quickReply":
                action = {
                    chatInteraction.clearInput()
                    chatInteraction.appendText(Updated_ChatTextInputState(string: "/"))
                }
            case "gift":
                action = {
                    if let gifting = LoomScreens.modal("stars.gifting", context: context, state: ["recipient": .string(String(peerId.toInt64()))]) {
                        LoomScreens.present(gifting, for: context.window, source: .region(morphRegion))
                    }
                }
            case "money":
                guard #available(macOS 10.15, *), let user = peer as? TelegramUser else { return nil }
                action = { ChatInputPanelHooks.shared.showWalletSendMoney(chatInteraction, user, true, morphRegion) }
            case "bot":
                guard let index = row["index"]?.asInt, bots.indices.contains(index) else { return nil }
                let bot = bots[index]
                let item = ContextMenuItem(title, handler: {
                    chatOpenAttachMenuBot(bot, context: context, peerId: peerId, threadId: threadId, replyId: replyTo, analyticsContext: analyticsContext)
                }, itemImage: icon.rawValue)
                if let file = bot.icons[.macOSAnimated] {
                    item.customImage = MenuRemoteAnimation(context, file: file, bot: bot.peer._asPeer(), thumb: .menu_webapp_placeholder).row
                }
                return item
            case "files": action = { chatInteraction.attachFile(false) }
            case "picture": action = { chatInteraction.attachPicture() }
            case "poll":
                action = guarded(.polls) {
                    ChatNavigationHooks.shared.showNewPoll(chatInteraction, .new, chatInteraction.interactionContext.window, morphRegion)
                }
            case "audio": action = { chatInteraction.attachAudio(morphRegion) }
            case "checklist":
                action = guarded(.polls) {
                    let picked = ChatInputRootPlanner.shared.resolve("attachmentChecklistPick", [.bool(context.isPremium)], document: nil)
                    switch picked["action"]?.asString {
                    case "premium":
                        AppActions.perform(.featureShowPremiumBoardingPromptFromRegion, context, (context.window, .todo, true, nil, morphRegion))
                    case "checklist":
                        ChatNavigationHooks.shared.showNewTodo(chatInteraction, .create, chatInteraction.interactionContext.window, morphRegion)
                    default: break
                    }
                }
            case "location": action = guarded(.location) { chatInteraction.attachLocation(morphRegion) }
            case "article":
                guard #available(macOS 12, *) else { return nil }
                action = { ChatInputPanelHooks.shared.showRichTextEditor(chatInteraction, .empty, morphRegion) }
            default: return nil
            }
            return ContextMenuItem(title, handler: action, itemImage: icon.rawValue)
        }
        guard !items.isEmpty else { return nil }
        let menu = LoomMenuHost.menu(items, betterInside: true)
        var menuPresentation: AnalyticsPresentation? = analyticsContext.beginPresentation()
        menu.options.onShow = { menuPresentation = analyticsContext.beginPresentation() }
        menu.options.onClose = { menuPresentation?.end(); menuPresentation = nil }
        return menu
    }
}

extension ChatInteraction {
    public func openAIEditor(morphRegion: (() -> ModalMorphRegion?)?) {
        let draft = presentation.effectiveInput
        let text = draft.inputText
        let editMessageId = presentation.interfaceState.editState?.message.id
        guard !text.isEmpty else { return }
        let analyticsContext = captureAnalyticsContext()
        let presentation = analyticsContext.beginPresentation()
        defer { presentation.end() }
        let context = interactionContext
        let apply: (ChatTextInputState, Bool) -> Void = { [weak self] translated, send in
            guard let self, self.presentation.state == .normal || self.presentation.state == .editing,
                  (self.presentation.interfaceState.editState?.loadingState ?? EditStateLoading.none) == EditStateLoading.none,
                  self.presentation.interfaceState.editState?.message.id == editMessageId else { return }
            let current = self.captureAnalyticsContext(inherited: analyticsContext)
            let presentation = current.beginPresentation()
            defer { presentation.end() }
            let input = current.isExcluded || current.scope?.isValid != true ? translated.excludingAnalytics : translated
            let end = input.inputText.utf16.count
            self.applyAIEditorDraft(ChatTextInputState(inputText: input.inputText, selectionRange: end ..< end, attributes: input.attributes))
            if send {
                if let sendAIEditorResult = self.sendAIEditorResult { sendAIEditorResult() } else { self.sendMessage(true, nil, nil) }
            }
        }
        ChatInputAppActions.presentTranslation(context, Translate.detectLanguage(for: text), appAppearance.languageCode, draft, alwaysUsePeerId: editMessageId == nil ? alwaysUseAIEditorPeerId : nil, analyticsContext: analyticsContext, onUse: { apply($0, false) }, onSend: { apply($0, true) }, source: morphRegion.map { .region($0) } ?? .automatic)
    }
}

final class ChatInputAttachModel {
    let chatInteraction: ChatInteraction
    let icon, ai: ChatInputPartScreen
    let width: CGFloat
    var onMorphHoldChange: ((Bool) -> Void)?
    private(set) var isMorphHeld = false
    private(set) var isAIVisible = false
    private let glassDrag = ChatInputGlassDrag()

    var isHidden = false

    init?(chatInteraction: ChatInteraction) {
        let width: CGFloat = chatInteraction.mode.customChatLink != nil ? 20 : 40
        let frame = NSMakeRect(0, 0, width, ChatInputAttachMenu.buttonSize)
        guard let environment = (chatInteraction.context as? LoomUIContextProviding)?.loomUI,
              let icon = ChatInputPartScreen.iconButton(environment: environment, role: "attach", frame: frame),
              let ai = ChatInputPartScreen.iconButton(environment: environment, role: "ai", frame: frame) else { return nil }
        self.chatInteraction = chatInteraction
        self.width = width
        self.icon = icon
        self.ai = ai
        icon.onEvent = { [weak self] name, args in
            guard let self else { return }
            switch name {
            case "partTap": showMenu(acceptsCurrentClick: self.icon.menuView?.runtime.isHandlingDirectInput == true)
            case "partLong", "partMenu": showMenu()
            case "partDrag":
                let delta = ChatInputButtonsLoomForward.drag(Array(args.dropFirst()))
                glassDrag.drag(delta.dx, delta.dy, delta.ended)
            default: break
            }
        }
        ai.onEvent = { [weak self] name, _ in
            guard let self, isAIVisible, name == "partTap" else { return }
            self.chatInteraction.openAIEditor(morphRegion: { [weak self] in self?.ai.buttonMorphRegion() })
        }
    }

    func attach(to document: ChatInputDocumentHost) {
        icon.attach(to: document, role: "attach")
        ai.attach(to: document, role: "ai")
    }

    var morphRegion: ModalMorphRegion? {
        icon.buttonMorphRegion(circular: true, onHold: { [weak self] in self?.morphHoldDidChange($0) })
    }

    private func morphHoldDidChange(_ isHeld: Bool) {
        isMorphHeld = isHeld
        icon.handle("update", [["role": "attach", "held": .bool(isHeld)]])
        onMorphHoldChange?(isHeld)
    }

    var contextMenu: () -> LoomMenuHost? {
        { [weak self] in
            guard let self else { return nil }
            return ChatInputAttachMenu.make(chatInteraction: self.chatInteraction, document: self.icon.documentHost, morphRegion: { [weak self] in self?.morphRegion })
        }
    }

    private func showMenu(acceptsCurrentClick: Bool = true) {
        guard let menu = contextMenu() else { return }
        let region = morphRegion
        guard let anchor = region?.view ?? icon.menuView,
              let event = icon.pressEvent(rect: region?.rect ?? anchor.bounds, acceptsClick: acceptsCurrentClick) else { return }
        LoomMenuHost.present(menu, event: event, for: anchor)
    }

    func setAI(visible: Bool, transition: ContainedViewLayoutTransition) {
        guard visible != isAIVisible else { return }
        isAIVisible = visible
        ai.handle("update", [["role": "ai", "off": .bool(!visible), "anim": .bool(transition.isAnimated)]])
    }

    func setGlassPress(_ press: @escaping (CATransform3D?, LoomGlassPressMotion) -> Void) {
        glassDrag.press = press
        glassDrag.size = { [weak self] in NSMakeSize(self?.width ?? ChatInputAttachMenu.buttonSize, ChatInputAttachMenu.buttonSize) }
    }
}
