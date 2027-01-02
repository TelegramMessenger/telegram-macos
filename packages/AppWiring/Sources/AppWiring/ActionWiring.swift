import CallsUI
import ChatCore
import ChatHistoryModel
import ChatListUI
import ChatModeTypes
import ChatUI
import EntertainmentUI
import InstantPageRendering
import FeatureNavigation
import FeatureScreensUI
import Foundation
import GalleryUI
import FoundationUtils
import HTMLBubbles
import ImageCanvasUI
import InputDataUI
import InputTextView
import Localization
import LoomUI
import NewsUI
import PeerInfoUI
import PlatformServices
import PreviewSenderUI
import SettingsUI
import SceneEffects
import StoriesUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramScreenBackend
import TelegramTheme
import WebAppUI

public enum AppHooks {
    public static func installChat() {
        ChatUIHooks.install()
        FeatureNavigationHooks.emptyChatTakesTyping = { PluginMount.emptyPane($0)?.page?.takeTyping() ?? false }
        ChatUIHooks.showPreviewSender = { urls, chatInteraction, asMedia, caption, origin, journey, validate, region in
            if AttachmentComposer.add(urls, toWindowOf: chatInteraction) { return journey?.discard() ?? () }
            let modal = LoomScreens.modal("media.preview_sender", context: chatInteraction.context, state: ["asMedia": .bool(asMedia), "chatComposer": true],
                native: ["urls": urls, "interaction": chatInteraction, "caption": caption as Any, "analyticsContext": origin])
            guard let preview = AttachmentComposer.validated(modal, journey: journey, validate: validate) else { return }
            LoomScreens.present(preview, for: chatInteraction.context.window, source: .region(region))
        }
        ChatUIHooks.pushPeerInfo = { source, context, peerId, thread, stories, media, album, origin in pushProfile(context, peerId, from: source, thread: thread, stories: stories, media: media, album: album, origin: origin) }
        ChatUIHooks.showSingleStory = { StoryViewerLoomLibrary.showSingleStory(context: $0, storyId: $1, initialId: $2, emptyCallback: $3, analyticsContext: $4, waiting: ambientInlineWait($0.window)) }
        ChatUIHooks.addForumMembers = { selectForumMembers(context: $0, peerId: $1) }
        ChatUIHooks.makeForumSidebarRows = { makeTopicRows($0, select: $1) }
        ChatUIHooks.createGroupDirectly = { context, selectedPeers in createGroupDirectly(with: context, selectedPeers: selectedPeers) }
        ChatUIHooks.requestOrJoinGroupCall = { context, peerId, joinAs, initialCall, initialInfo, joinHash, reference in
            requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: initialCall, initialInfo: initialInfo, joinHash: joinHash, reference: reference) |> map { _ in }
        }
        ChatUIHooks.createVoiceChat = createVoiceChat
        ChatUIHooks.getGroupCallPanelData = getGroupCallPanelData
        ChatUIHooks.restoreInlineAudioPlayer = { navigation, controller, context, attachVisible in InlineAudioPlayer(controller: controller, context: context, attachVisible: attachVisible).show(in: navigation) }
        connectChatPages()
        ChatNavigationHooks.openVoiceChat = openVoiceChat
        ChatNavigationHooks.startPhoneCall = { context, peerId, isVideo in
            (phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).start(next: applyUIPCallResult)
        }
        ChatNavigationHooks.requestConferenceCall = { requestOrJoinConferenceCall(context: $0, initialInfo: $1, reference: $2) |> map { _ in } }
        ChatNavigationHooks.selectGroupCallJoiner = { selectGroupCallJoiner(context: $0, peerId: $1, completion: $2, waiting: ambientInlineWait($0.window, bound: true)) }
        ChatNavigationHooks.openJoinChatBotWebView = { openJoinChatBotWebView(context: $0, botId: $1, url: $2, queryId: $3, joinedPeerId: $4, analyticsContext: $5) }
    }

    public static func installMedia(_ account: @escaping () -> (any AppAccountContext)?) {
        MediaRenderHooks.interactiveSymbolData = { account()?.diceCache.interactiveSymbolData(baseSymbol: $0, synchronous: $1) ?? .complete() }
        MediaRenderHooks.presentStickerPreview = QuickPreviewPlayback.present
    }

    public static func installTexts() {
        uiLocalizationFunc = { _NSLocalizedString($0) }
        DateUtils.setDateLocalizationFunc { _NSLocalizedString($0) }
        FormulaText.install()
    }

    public static func install(account: @escaping () -> (any AppAccountContext)?) {
        TelegramThemeHooks.prepareChange = ThemeDissolve.prepare(in:animated:intoDark:bubbled:)
        PeerPickerHooks.openChat = { $0.openChat(.peer($1)) }
        PeerPickerHooks.stringForRight = { stringForRight(right: $0, isGroup: $1, defaultBannedRights: $2) }
        PeerPickerHooks.createGroupDirectly = { createGroupDirectly(with: $0, selectedPeers: $1, requires: $2, onCreate: $3) }
        connectSharing()
        installPages()
        installModelPreviews()
        installMenus(account: account)
        installMedia(account)
        ChatHistoryUIHooks.pushReactionPeerInfo = { pushProfile($0, $1, reaction: $2, origin: $3) }
        ChatHistoryUIHooks.pushEditPeerInfo = { pushProfile($0, $1, editing: true) }
        ChatHistoryUIHooks.showFragmentAdsInfo = { context, message, interactions, source in
            let menu = message.flatMap { message in interactions.map { SponsoredAdMenu(context: context, message: .init(message), interactions: $0) } }
            LoomScreens.present("monetization.fragment_ads_info", context: context, native: ["hasAdMenu": menu != nil, "adMenu": menu as Any], source: source)
        }
        ChatHistoryUIHooks.makeForwardMessagesObject = { ForwardMessagesObject($0, messages: $1, album: $2, getMessages: $3, analyticsContext: $4) }
        ChatHistoryUIHooks.makeReactionsWindow = { context, peerId, selectedItems, picker, react, reactLarge in
            let selected = selectedItems.map { EmojiesSectionRowItem.SelectedItem(source: $0.source, style: $0.type) }
            let window: ReactionsWindowController
            switch picker {
            case let .reactions(tags):
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, reactLarge: reactLarge, orderedTags: tags)
            case .messageEffects:
                window = ReactionsWindowController(context, peerId: peerId, selectedItems: selected, react: react, moveTop: true, mode: .messageEffects)
            }
            return { slot in
                if let source = ChatReactionSlot.source(for: slot) { window.show(source) }
            }
        }
        connectModeration()
        AppActions.register(.featureShowSavedToDownloads) { showSaveModal(for: $1.0, context: $0, kind: $1.1, onReveal: $1.2) }
        AppActions.register(.chatInterfaceNewsFeedEnabled) { context, _ in newsFeedEnabled(context: context) }
        register(.linkPreview, or: nil) { context, preview in
            context.loomAppData.linkPreview(existing: preview.existingURL) { [weak preview] url, webpage in
                preview?.prepare(url, webpage: webpage) ?? .complete()
            }
        }
        AppActions.register(.entertainmentMakeChatInteraction) { ChatInteraction(chatLocation: .peer($1), context: $0) }
        installNews()
        AppActions.register(.chatPreview) { ChatLoomAppearancePreview(context: $0, layout: $1) }
        SettingsHooks.install()
        AppActions.register(.featureSelectVideoAvatar) { selectVideoAvatar(context: $0, path: $1.path, localize: $1.caption, signal: $1.signal, confirm: $1.confirm) }
        AppActions.register(.featureShowAvatarConstructor) { context, input in
            presentAvatarConstructor(context: context, for: input.window, photo: input.photo, video: input.video)
        }
        register(.chatListFilterContextMenuItems, or: []) { filterContextMenuItems($1.0, unreadCount: $1.1, includeAllMuted: $1.2, context: $0, environment: $0) }
        AppActions.register(.monetizationAdMenuItems) { chatMenuItems(for: $1.0._asMessage(), entry: nil, textLayout: nil, chatInteraction: $1.1 as! ChatInteraction, fromAdPromo: true) }
        register(.galleryCaptionLink, or: nil) { context, input in
            let (message, type, text) = input
            if case let .FormattedDate(format, date) = type { return ChatMessageEntities.formattedDateData(format, date: date, messageId: message.id, context: context) }
            if case .BotCommand = type, message.peers[message.id.peerId]?.isMonoForum == true { return nil }
            return ChatMessageEntities.linkValue(type, text: text, message: EngineMessage(message), context: context, openInfo: { peerId, toChat, postId, action in
                toChat ? context.pushChat(peerId, focus: .init(messageId: postId), action: action, additional: true, reuse: .focus(.CenterEmpty)) : context.openProfile(peerId)
            }, botCommand: { commandText in
                let input = ChatTextInputState(inputText: commandText)
                guard let interaction = chatSession(context.bindings.rootNavigation().controller)?.chatInteraction, interaction.peerId == message.id.peerId else {
                    _ = Sender.enqueue(input: input, context: context, peerId: message.id.peerId, replyId: nil, threadId: message.threadId, atDate: nil).start()
                    return
                }
                confirmChatPaidMessages(interaction, count: chatPaidMessageTextCount(input), analyticsContext: interaction.captureAnalyticsContext(), invoke: { [weak interaction] in
                    guard let interaction else { return }
                    _ = Sender.enqueue(input: input, context: context, peerId: message.id.peerId, replyId: nil, threadId: message.threadId, atDate: nil, sendPaidMessageStars: interaction.presentation.sendPaidMessageStars).start()
                })
            }, hashtag: { hashtag in
                context.bindings.globalSearch(hashtag, message.id.peerId, nil)
            }, applyProxy: { server in
                applyExternalProxy(server, accountManager: context.sharedContext.accountManager)
            }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
        }
        AppActions.register(.featureOpenQrStudio) { showQrStudio(context: $0, peerId: $1.0, morphSource: $1.1, analyticsContext: $1.2) }
        AppActions.register(.dataUsageClearWidgetStorage) { HTMLWidgetStorage.shared.removeAll(basePath: $0.account.basePath, peerId: $1) }
        installPortableActions()
        FeatureFilePanelsHooks.showSavedPathSuccess = { path, window in
            guard let context = account() else { return }
            let target = window.flatMap { Platform.current.application.windowState($0).isOrderedIn ? $0 : nil } ?? context.window
            showSaveModal(for: target, context: context, kind: "file", onReveal: {
                Platform.current.workspace.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            })
        }
    }

    static func register<Input, Output>(_ action: AppAction<Input, Output>, or unavailable: @autoclosure @escaping () -> Output, _ handler: @escaping (any AppAccountContext, Input) -> Output) {
        AppActions.register(action) { context, input in
            guard let context = context as? any AppAccountContext else { return unavailable() }
            return handler(context, input)
        }
    }
}

private func makeTopicRows<Context: AccountContextProtocol>(_ context: Context, select: @escaping (Int64?, EngineMessage.Id?) -> Void) -> any ForumSidebarRowsContent {
    ForumSidebarRows(context: context, onSelect: select, savedMedia: { savedMediaDirectory(context: context) })
}
