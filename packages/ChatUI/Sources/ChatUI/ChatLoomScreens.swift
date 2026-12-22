import RichTextEditorCore
import InstantPageRendering
import LoomTelegram
import TelegramMedia
import ChatHistoryModel
import HTMLBubbles
import HiddenChats
import HostedRows
import FeatureNavigation
import InputDataUI
import InputTextView
import LockdownDialogs
import LoomCore
import LoomUI
import Postbox
import SceneEffects
import SwiftSignalKit
import FoundationUtils
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils

public enum ChatLoomScreens {
    static let formulaImagePrefix = "richTextFormula:"

    @available(macOS 12, *)
    static func formulaEnvironment(_ base: LoomUIEnvironment) -> LoomUIEnvironment {
        LoomUIEnvironment(overrides: base.resolver.directory, signer: base.resolver.signer, requireSignatures: base.resolver.requireSignatures, overrideTrust: base.resolver.overrideTrust) {
            var context = base.refresh()
            let fallback = context.theme.images
            let loomTheme = context.theme
            var cache: [String: CGImage] = [:]
            context.theme.images = { name in
                guard name.hasPrefix(formulaImagePrefix) else { return fallback?(name) }
                if let cached = cache[name] { return cached }
                let parts = name.dropFirst(formulaImagePrefix.count).split(separator: ":", maxSplits: 1).map(String.init)
                guard parts.count == 2, let ink = ColorRef(string: parts[0]),
                      let image = instantPageMathImageForAuthoring(latex: parts[1], fontSize: 24, color: loomTheme.color(ink, default: "text"), mode: .block) else { return nil }
                if cache.count >= 4 { cache.removeAll() }
                cache[name] = image
                return image
            }
            return context
        }
    }

    @available(macOS 12, *)
    static func formulaSize(_ latex: String) -> Value {
        guard let attachment = instantPageMathAttachmentForAuthoring(latex: latex, fontSize: 24, textColor: .black, mode: .block),
              attachment.rendered.image.cgImage != nil else { return .null }
        return .list([.double(Double(attachment.rendered.size.width)), .double(Double(attachment.rendered.size.height))])
    }

    public static func register() {
        installChatCoreHooksIfNeeded()
        AppActions.register(.chatShowStories) { context, input in
            ChatUIHooks.shared.showStories(context, input.0, input.1, input.2, nil)
        }
        AppActions.register(.chatNavigateToChatWithFocus) { context, input in
            ChatUIHooks.shared.navigateToChatWithFocus(context, input.0, input.1, input.2)
        }
        AppActions.register(.chatRemoveThreadInteractively) { context, input in
            ChatUIHooks.shared.removeChatInteractively(context, input.0, input.1, input.2)
        }
        AppActions.register(.chatCloseDeletedSavedChat) { context, threadId in
            closeDeletedSavedChat(context: context, threadId: threadId)
        }
        AppActions.register(.chatConfirmDiscardRecording) { context, input in
            func check<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                guard let chat = ChatController<C>.binding(ctx.bindings.rootNavigation().controller) else { return true }
                return chat.confirmDiscardRecordingIfNeeded(confirmed: input)
            }
            return check(context)
        }
        AppActions.register(.chatHandleReselect) { context, input in
            func handle<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let navigation = ctx.bindings.rootNavigation()
                let instantSelection = input
                guard let controller = ChatController<C>.binding(navigation.controller) else { return false }
                switch controller.mode {
                case .history, .thread, .customChatContents, .customLink, .preview:
                    if controller.chatInteraction.mode.isSavedMessagesThread {
                        navigation.removeUntil { ChatController<C>.binding($0) != nil }
                        let controller = navigation.stack.first {
                            ChatController<C>.binding($0) != nil
                        }
                        if let controller = controller {
                            navigation.push(controller, !instantSelection)
                        }
                    } else {
                        controller.clearReplyStack()
                        controller.scrollup()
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
                let (query, onlyMy, message) = input
                guard let current = ChatController<C>.binding(ctx.bindings.rootNavigation().controller),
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
                let navigation = ctx.bindings.rootNavigation()
                let (query, onlyMy, initialState) = input
                let current = ChatController<C>.binding(navigation.controller)
                if case .searchHashtag(query, onlyMy) = current?.mode.customChatContents?.kind {
                    current?.navigationController?.view.shake()
                } else {
                    let contents = HashtagSearchGlobalChatContents(context: ctx, kind: .searchHashtag(hashtag: query, onlyMy: onlyMy), query: query, onlyMy: onlyMy, initialState: initialState)
                    LoomScreens.open("chat.screen", context: ctx, state: ["peerId": .int(Int(ctx.peerId.toInt64()))], native: ["contents": contents], presentation: .push, navigation: navigation)
                }
            }
            show(context)
        }
        AppActions.register(.chatFocusMessage) { context, input in
            func focus<C: AccountContextProtocol>(_ ctx: C) -> Bool {
                let (peerId, focusTarget, requireHistory, animated) = input
                guard let current = ChatController<C>.binding(ctx.bindings.rootNavigation().controller),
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
                let (peerId, threadId, requireHistoryOrThread, messageId, initialAction, onMatch) = input
                guard let current = ChatController<C>.binding(ctx.bindings.rootNavigation().controller),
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
        AppActions.register(.inputTextViewContextQueryRange) { _, input in
            textInputStateContextQueryRangeAndType(input.0, includeContext: input.1)?.0
        }
        AppActions.register(.featureConfirmLockdownChatExtendedSignal) { context, peerId in
            confirmLockdownChatSignal(context: context, peerId: peerId, scope: .extended)
        }
        registerEventLogActions()
    }

    public static func registerEventLogActions() {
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
            scene.updateLayout(size: frame.size, transition: .immediate)
            return (scene.sceneView, scene)
        }
        AppActions.register(.chatMakeEventLogHistory) { context, peer in
            let interaction = ChatInteraction(chatLocation: .peer(peer.id), context: context, isLogInteraction: true)
            interaction.update { $0.updatingHeader { $0.peer = peer } }
            return LoomChatRows(interaction: interaction).eventLog
        }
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


}

final class RichTextFormula: LoomBoundLibrary {
    private let environment: LoomUIEnvironment

    init?(_ arguments: LoomScreenArguments) {
        guard #available(macOS 12, *), let environment = arguments.environment else { return nil }
        self.environment = ChatLoomScreens.formulaEnvironment(environment)
    }

    func bind(_ screen: inout LoomScreenConfiguration) {
        guard #available(macOS 12, *) else { return }
        let libraries = LoomLibraries([LoomTelegramLibraries.ui])
        libraries.bindPure("ui.attachmentMetrics", ChatLoomScreens.formulaSize)
        (screen.environment, screen.libraries) = (environment, libraries)
    }
}

final class ChatPage: LoomBoundLibrary {
    private var open: ((LoomScreenController) -> Void)?

    init?(_ arguments: LoomScreenArguments) {
        func opener<C: AccountContextProtocol>(_ context: C) -> ((LoomScreenController) -> Void)? { ChatController<C>.opener(context, arguments) }
        guard let context = arguments.context, let open = opener(context) else { return nil }
        self.open = open
    }

    func attach(_ screen: LoomScreenController) {
        open?(screen)
        open = nil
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
