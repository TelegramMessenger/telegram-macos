import AppAnalytics
import AudioPlayerCore
import ChatHistoryModel
import ChatModeTypes
import Cocoa
import HTMLBubbles
import HiddenChats
import HostedRows
import HiddenChatHooks
import SceneEffectHooks
import FeatureNavigation
import InputDataUI
import InputTextView
import LocalAnimations
import LoomCore
import LoomUI
import MessageTextUtils
import Postbox
import Reactions
import SceneEffects
import SwiftSignalKit
import TGUIKit
import TelegramContext
import TelegramCore
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

public enum ChatLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("chat.declinesuggestpost", bundle: .module)
        LoomScreenRegistry.register("input.swap.suggestions", bundle: .module)
        LoomScreenRegistry.register("chat.edit_post_suggestion", bundle: .module, makeLibraries: { context, arguments in
            guard let peerId = Self.peerId(from: arguments) else {
                return nil
            }
            return EditPostSuggestionLoomLibrary.make(context: context, peerId: peerId)
        })
        LoomScreenRegistry.register("chat.fact_check", bundle: .module, makeLibraries: { context, arguments in
            let messageId: MessageId?
            if let native = arguments.native("messageId", as: MessageId.self) {
                messageId = native
            } else if let peerId = Self.peerId(from: arguments),
                      let namespace = arguments.state["namespace"]?.asInt.flatMap(Int32.init(exactly:)),
                      let id = arguments.state["id"]?.asInt.flatMap(Int32.init(exactly:)) {
                messageId = MessageId(peerId: peerId, namespace: namespace, id: id)
            } else {
                messageId = nil
            }
            guard let messageId else { return nil }
            return FactCheckLoomLibrary.make(context: context, messageId: messageId)
        })
        LoomScreenRegistry.register("chat.newcontact", bundle: .module)
        LoomScreenRegistry.register("chat.rich_editor.code_language", bundle: .module)
        LoomScreenRegistry.register("chat.vcard", bundle: .module, makeLibraries: { _, arguments in
            VCardLoomLibrary.make(arguments: arguments)
        })
        LoomScreenRegistry.register("chat.delete_group_messages", bundle: .module, makeLibraries: { _, arguments in
            guard let input = arguments.native("input", as: DeleteGroupMessagesLoomLibrary.Input.self) else {
                return nil
            }
            return DeleteGroupMessagesLoomLibrary.make(context: input)
        })
        LoomScreenRegistry.register("chat.dice.stake", bundle: .module, makeLibraries: { context, arguments in
            guard let chatInteraction = arguments.native("chatInteraction", as: ChatInteraction.self) else {
                return nil
            }
            return DiceStakeLoomLibrary.make(context: context, chatInteraction: chatInteraction)
        })
        if #available(macOS 12, *) {
            LoomScreenRegistry.registerScreen("chat.rich_editor.formula", bundle: .module) { environment, _ in
                let formula = RichTextEditorLoomLibrary.makeFormula()
                return LoomScreenConfiguration(
                    environment: RichTextEditorLoomLibrary.formulaEnvironment(environment),
                    libraries: formula.libraries
                )
            }
        }
        AppActions.register(.chatExecuteInAppLink) { context, input in
            ChatUIHooks.shared.executeInAppLink(input.0, context, input.1)
        }
        AppActions.register(.chatShowStories) { context, input in
            ChatUIHooks.shared.showStories(context, input.0, input.1, input.2)
        }
        AppActions.register(.chatNavigateToChatWithFocus) { context, input in
            ChatUIHooks.shared.navigateToChatWithFocus(input.0, context, input.1, input.2, input.3)
        }
        AppActions.register(.chatRemoveThreadInteractively) { context, input in
            ChatUIHooks.shared.removeThreadInteractively(context, input.0, input.1, input.2)
        }
        AppActions.register(.chatCloseDeletedSavedChat) { context, threadId in
            closeDeletedSavedChat(context: context, threadId: threadId)
        }
        AppActions.register(.chatConfirmDiscardRecording) { context, input in
            func check<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                guard let chat = input.0 as? ChatController<C> else { return true }
                return chat.confirmDiscardRecordingIfNeeded(confirmed: input.1)
            }
            return check(context)
        }
        AppActions.register(.chatHandleReselect) { context, input in
            func handle<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let (navigation, instantSelection) = input
                guard let controller = navigation.controller as? ChatController<C> else { return false }
                switch controller.mode {
                case .history, .thread, .customChatContents, .customLink, .preview:
                    if let modalAction = navigation.modalAction {
                        navigation.controller.invokeNavigation(action: modalAction)
                    }
                    if controller.chatInteraction.mode.isSavedMessagesThread {
                        navigation.removeUntil(ChatController<C>.self)
                        let controller = navigation.first {
                            $0.className == NSStringFromClass(ChatController<C>.self)
                        }
                        if let controller = controller {
                            navigation.push(controller, !instantSelection)
                        }
                    } else {
                        controller.clearReplyStack()
                        controller.scrollUpOrToUnread()
                    }
                case .scheduled, .pinned:
                    navigation.back(animated: !instantSelection)
                }
                return true
            }
            return handle(context)
        }
        AppActions.register(.chatFocusHashtagSearchMessage) { context, input in
            func focus<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let (controller, query, onlyMy, message) = input
                guard let current = controller as? ChatController<C>,
                      case .searchHashtag(query, onlyMy) = current.mode.customChatContents?.kind else {
                    return false
                }
                current.focusExistingMessage(message)
                return true
            }
            return focus(context)
        }
        AppActions.register(.chatShowHashtagSearchMessages) { context, input in
            func show<C: AccountContextProtocol>(_ ctx: C) {
                let (navigation, query, onlyMy, initialState) = input
                let current = navigation.controller as? ChatController<C>
                if case .searchHashtag(query, onlyMy) = current?.mode.customChatContents?.kind {
                    current?.navigationController?.view.shake()
                } else {
                    let contents = HashtagSearchGlobalChatContents(context: ctx, kind: .searchHashtag(hashtag: query, onlyMy: onlyMy), query: query, onlyMy: onlyMy, initialState: initialState)
                    navigation.push(ChatAdditionController(context: ctx, chatLocation: .peer(ctx.peerId), mode: .customChatContents(contents: contents)))
                }
            }
            show(context)
        }
        AppActions.register(.chatMakeScrollUpButton) { _, environment in
            let button = ChatNavigationScroller(.scrollerUp)
            if let environment {
                button.attachLoom(environment: environment)
            }
            return button
        }
        AppActions.register(.chatIsInlineResultAction) { _, action in
            action is ChatInterfaceInlineResultAction
        }
        AppActions.register(.chatFocusMessage) { context, input in
            func focus<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let (controller, peerId, focusTarget, requireHistory, animated) = input
                guard let current = controller as? ChatController<C>,
                      current.chatInteraction.peerId == peerId,
                      !requireHistory || current.mode == .history else {
                    return false
                }
                current.chatInteraction.focusMessageId(nil, focusTarget, .center(id: AnyHashable(0), innerId: nil, animated: animated, focus: .init(focus: true, action: nil), inset: 0))
                return true
            }
            return focus(context)
        }
        AppActions.register(.chatFocusOrInvokeTopic) { context, input in
            func handle<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let (controller, peerId, threadId, requireHistoryOrThread, messageId, initialAction, onMatch) = input
                guard let current = controller as? ChatController<C>,
                      current.chatLocation.peerId == peerId,
                      current.chatLocation.threadId == threadId,
                      !requireHistoryOrThread || current.chatInteraction.mode == .history || current.chatInteraction.mode.threadMode != nil else {
                    return false
                }
                onMatch?()
                if let messageId {
                    current.chatInteraction.focusMessageId(nil, .init(messageId: messageId, string: nil), .CenterEmpty)
                } else {
                    current.scrollup()
                }
                if let initialAction {
                    current.chatInteraction.invokeInitialAction(animated: true, action: initialAction)
                }
                return true
            }
            return handle(context)
        }
        AppActions.register(.chatResolveUsername) { context, username in
            AppActions.perform(.chatInterfaceResolveUsername, context, username) ?? .single(nil)
        }
        AppActions.register(.chatListTakeInteractiveStatus) { context, _ in
            guard let interactive = context.reactions.interactiveStatus else {
                return nil
            }
            return (fileId: interactive.fileId, rect: interactive.rect)
        }
        AppActions.register(.chatListSetReactionStatus) { context, input in
            let (file, peer, timestamp, timeout, fromRect, starGift) = input
            context.reactions.setStatus(file, peer: peer, timestamp: timestamp, timeout: timeout, fromRect: fromRect, starGift: starGift)
        }
        AppActions.register(.chatListMakeCustomReactionEffectView) { context, input in
            let (frame, fileId, onFinish) = input
            let player = CustomReactionEffectView(frame: frame, context: context, fileId: fileId)
            player.isEventLess = true
            player.triggerOnFinish = onFinish
            return player
        }
        AppActions.register(.inputTextViewContextQueryRange) { _, input in
            textInputStateContextQueryRangeAndType(input.0, includeContext: input.1)?.0
        }
        AppActions.register(.featureConfirmLockdownChatExtendedSignal) { context, peerId in
            confirmLockdownChatSignal(context: context, peerId: peerId, scope: .extended)
        }
        AppActions.register(.featureChatListMessagePreview) { context, message in
            chatListText(account: context.account, for: message)
        }
        registerEventLogActions()
    }

    public static func registerEventLogActions() {
        LoomAppMenuHooks.menuAnimationIcon = { name in
            MenuAnimation(rawValue: name)?.value
        }
        FeatureHiddenChatsHooks.currentProvider = { account in
            Self.featureHiddenChatsVisibility(HiddenChatsContext.context(for: account).current)
        }
        FeatureHiddenChatsHooks.visibilityProvider = { account in
            HiddenChatsContext.context(for: account).visibility |> map(Self.featureHiddenChatsVisibility)
        }
        FeatureHiddenChatsHooks.strangerPeerTransform = { peer in
            hiddenChatsStrangerPeer(peer)
        }
        FeatureHiddenChatsHooks.releaseFromMainProvider = { account, peerId in
            HiddenChatsContext.context(for: account).releaseFromMain(peerId)
        }
        FeatureHiddenChatsHooks.applyFilter = { visibility, filter in
            Self.hiddenChatsVisibility(visibility).apply(to: filter)
        }
        FeatureHiddenChatsHooks.applyStories = { visibility, stories in
            Self.hiddenChatsVisibility(visibility).apply(to: stories)
        }
        FeatureSceneEffectsHooks.playConfettiProvider = { window, playEffect, stars in
            PlayConfetti(for: window, playEffect: playEffect, stars: stars)
        }
        FeatureSceneEffectsHooks.makePremiumStarSceneViewProvider = { frame in
            let scene = PremiumStarSceneView(frame: frame)
            scene.updateLayout(size: scene.frame.size, transition: .immediate)
            return scene
        }
        FeatureSceneEffectsHooks.makeCustomReactionEffectViewProvider = { frame, context, fileId, file, onFinish in
            let player = CustomReactionEffectView(frame: frame, context: context, fileId: fileId, file: file)
            player.isEventLess = true
            player.triggerOnFinish = { [weak player] in
                player?.removeFromSuperview()
                onFinish()
            }
            return player
        }
        AppActions.register(.chatMakeControllerWithReady) { context, peerId in
            func make<C: AccountContextProtocol>(_ ctx: C) -> (ViewController, Signal<Bool, NoError>) {
                let controller = ChatController(context: ctx, chatLocation: .peer(peerId))
                return (controller, controller.ready.get())
            }
            return make(context)
        }
        AppActions.register(.chatPushAdditionController) { context, input in
            func push<C: AccountContextProtocol>(_ ctx: C) {
                input.0.push(ChatAdditionController(context: ctx, chatLocation: .peer(input.1), focusTarget: input.2))
            }
            push(context)
        }
        AppActions.register(.chatMakeEventLogInteraction) { context, input in
            let (peerId, peer) = input
            let interaction = ChatInteraction(chatLocation: .peer(peerId), context: context, isLogInteraction: true)
            interaction.update { $0.updatedPeer { _ in peer } }
            return ChatEventLogInteractionHandle(
                raw: interaction,
                peerId: interaction.peerId,
                interactionContext: interaction.interactionContext,
                peer: { interaction.peer },
                getOpenInfo: { interaction.openInfo },
                setOpenInfo: { interaction.openInfo = $0 },
                getExecuteReplymarkup: { interaction.executeReplymarkup },
                setExecuteReplymarkup: { interaction.executeReplymarkup = $0 },
                setRevealMedia: { interaction.revealMedia = $0 },
                setFocusMessageId: { interaction.focusMessageId = $0 },
                setInlineAudioPlayer: { handler in
                    interaction.inlineAudioPlayer = { controller in
                        handler(controller)
                    }
                },
                peerInfoLink: { targetPeerId, openChat in
                    ChatHistoryLink.peerInfo(link: "", peerId: targetPeerId, action: nil, openChat: openChat, postId: nil, callback: interaction.openInfo)
                },
                detectLinks: { attributedString, color in
                    ChatHistoryLink.detectLinks(attributedString, type: [.Mentions, .Hashtags], context: interaction.interactionContext, color: color, openInfo: interaction.openInfo, hashtag: nil, command: nil)
                }
            )
        }
        AppActions.register(.chatMakeCompactEventLogServiceItem) { _, input in
            guard let interaction = input.interaction.raw as? ChatInteraction else { return nil }
            let block = input.block.map {
                ChatCompactEventLogServiceItem.Block(peer: $0.peer, name: $0.name, date: $0.date, content: $0.content, panel: $0.panel)
            }
            return ChatCompactEventLogServiceItem(
                input.size,
                stableId: input.stableId,
                interaction: interaction,
                text: input.text,
                block: block,
                image: input.image,
                imageArguments: input.imageArguments,
                accessibilityLabel: input.accessibilityLabel,
                menu: input.menu
            )
        }
        AppActions.register(.chatMakeEventLogRows) { _, handle in
            guard let interaction = handle.raw as? ChatInteraction else { return nil }
            let rows = LoomChatRows(interaction: interaction)
            let media: LoomNativeControlFactory = rows.media
            let measure: LoomNativeControlMeasure = rows.measure
            return ChatEventLogRowsHandle(
                setView: { view in
                    rows.view = view as? LoomView
                },
                updateRows: { list, invalidate in
                    rows.updateRows(Self.loomChatRows(list), invalidate: invalidate).compactMap(\.asInt)
                },
                media: media,
                measure: measure
            )
        }
        AppActions.register(.chatIsEventLogHistoryEnabled) { _, handle in
            guard let interaction = handle.raw as? ChatInteraction else { return false }
            return ChatEventLogHistory.isEnabled(for: interaction)
        }
        AppActions.register(.chatMakeEventLogHistory) { context, request in
            guard let interaction = request.interaction.raw as? ChatInteraction,
                  let history = ChatEventLogHistory(
                    context: context,
                    interaction: interaction,
                    environment: request.environment,
                    frame: request.frame,
                    insets: request.insets,
                    compact: request.compact
                  ) else {
                return nil
            }
            return ChatEventLogHistoryHandle(
                view: history.view,
                isReady: { history.isReady },
                setNearTop: { handler in
                    history.nearTop = handler
                },
                scrollToLatest: {
                    history.scrollToLatestOnNextUpdate()
                },
                update: { list, invalidate in
                    history.update(Self.loomChatRows(list), invalidate: invalidate)
                }
            )
        }
        #if LOOM_BENCH
        AppActions.register(.chatEventLogBenchMedia) { _, input in
            ChatEventLogLoomBench.media(input.0, seed: input.1)
        }
        AppActions.register(.chatEventLogBenchTexts) { _, _ in
            ChatEventLogLoomBench.texts
        }
        AppActions.register(.chatEventLogBenchFrameReport) { _, input in
            guard let interaction = input.2.raw as? ChatInteraction else { return }
            ChatEventLogLoomBench.frameReport(
                legacy: Self.loomChatRows(input.0),
                compact: Self.loomChatRows(input.1),
                interaction: interaction,
                width: input.3
            )
        }
        #endif
        ChatHTMLDemoHooks.install(ChatHTMLDemoHooks(
            chatIds: {
                HTMLDemoCatalog.chats.map(\.id)
            },
            chatPreview: { id in
                HTMLDemoCatalog.chat(id).map {
                    ChatHTMLDemoPreview(id: $0.id, peer: $0.peer, previewText: $0.previewText)
                }
            },
            makeCache: {
                HTMLDemoChatCache()
            },
            makeContents: { cache, id, accountPeerId, accountName, openDemoRival, openExternalLink in
                guard let chat = HTMLDemoCatalog.chat(id) else {
                    return nil
                }
                let demoCache = (cache as? HTMLDemoChatCache) ?? HTMLDemoChatCache()
                let contents = demoCache.contents(chat: chat, accountPeerId: accountPeerId, accountName: accountName)
                contents.openDemoRival = openDemoRival
                contents.openExternalLink = openExternalLink
                return contents
            }
        ))
    }

    private static func featureHiddenChatsVisibility(_ value: HiddenChatsVisibility) -> FeatureHiddenChatsVisibility {
        FeatureHiddenChatsVisibility(
            hiddenPeerIds: value.hiddenPeerIds,
            privatePeerIds: value.privatePeerIds,
            addHintDismissed: value.addHintDismissed
        )
    }

    private static func hiddenChatsVisibility(_ value: FeatureHiddenChatsVisibility) -> HiddenChatsVisibility {
        HiddenChatsVisibility(
            hiddenPeerIds: value.hiddenPeerIds,
            privatePeerIds: value.privatePeerIds,
            addHintDismissed: value.addHintDismissed
        )
    }

    private static func loomChatRows(_ rows: [ChatEventLogRow]) -> [LoomChatRows.Row] {
        rows.map { row in
            switch row {
            case let .message(entry, identity, revision):
                return .message(entry, identity: identity, revision: revision)
            case let .item(id, version, make):
                return .item(id: id, version: version, make: { size in
                    make(size) as! HostedRowItem
                })
            }
        }
    }

    private static func peerId(from arguments: LoomScreenArguments) -> PeerId? {
        arguments.native("peerId", as: PeerId.self)
            ?? arguments.state["peerId"]?.asInt.map { PeerId(Int64($0)) }
            ?? arguments.state["peerId"]?.asString.flatMap(Int64.init).map { PeerId($0) }
    }
}

func openLocationPreview(context: any AccountContextProtocol, map: TelegramMediaMap, peer: Peer?, messageId: MessageId) {
    var native: [String: Any] = [:]
    if let peer {
        native["peer"] = peer
    }
    LoomScreens.open(
        "location.livepreview",
        context: context,
        state: [
            "coordinate": .record(["latitude": .double(map.latitude), "longitude": .double(map.longitude)]),
            "message": .string("\(messageId.peerId.toInt64())_\(messageId.namespace)_\(messageId.id)"),
        ],
        native: native,
        presentation: .modal
    )
}
