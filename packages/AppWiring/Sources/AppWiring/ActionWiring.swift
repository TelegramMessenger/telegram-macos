import CallsUI
import ChatCore
import ChatDrawnRows
import ChatExportUI
import ChatHistoryModel
import ChatListUI
import ChatMessageContent
import ChatModeTypes
import ChatUI
import Colors
import DataUsageUI
import EntertainmentUI
import InstantPageRendering
import InstantPageUI
import StatisticsUI
import FeatureNavigation
import GalleryUI
import FeatureScreensUI
import Foundation
import GroupCallScreenUI
import HTMLBubbles
import ImageCanvasUI
import InlineStickerLayer
import InputDataUI
import InputTextView
import InputView
import LockdownDialogs
import LoomCore
import LoomUI
import LottiePlayer
import MediaRecorder
import NewsUI
import PeerMediaUI
import PeerInfoUI
import PeerModerationUI
import PlatformServices
import Postbox
import PreviewSenderUI
import QrStudioUI
import StarsUI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramMedia
import TelegramMediaImages
import TelegramScreenBackend
import TelegramTheme
import TelegramUtils
import UniqueGiftBackground
import WebAppUI

public enum AppHooks {
    public static var chat: ChatUIHooks {
        var hooks = ChatUIHooks()
        hooks.bind { ($0 as? any AppAccountContext)?.loomAppData }
        hooks.showPreviewSender = { urls, chatInteraction, asMedia, caption, origin, journey, validate, region in
            let modal = LoomScreens.modal("media.preview_sender", context: chatInteraction.context, state: ["asMedia": .bool(asMedia), "chatComposer": true],
                native: ["urls": urls, "interaction": chatInteraction, "caption": caption as Any, "analyticsContext": origin])
            guard let preview = AttachmentComposer.validated(modal, journey: journey, validate: validate) else { return }
            LoomScreens.present(preview, for: chatInteraction.context.window, source: .region(region))
        }
        hooks.pushPeerInfo = { source, context, peerId, thread, stories, media, album, origin in pushProfile(context, peerId, from: source, thread: thread, stories: stories, media: media, album: album, origin: origin) }
        hooks.closeEntertainmentPopover = { context in (context.bindings.entertainment() as? LoomScreenHost)?.closePopover() }
        hooks.updateEntertainment = { context, chatInteraction in
            let panel = EntertainmentPanel.binding(context.bindings.entertainment())
            panel?.update(with: chatInteraction)
            panel?.prepareForPresentation()
        }
        hooks.addForumMembers = { selectForumMembers(context: $0, peerId: $1) }
        hooks.makeForumSidebarRows = { makeTopicRows($0, select: $1) }
        hooks.editForumTopic = { peerId, data, threadId, context in ForumUI.editTopic(peerId, data: data, threadId: threadId, context: context) }
        hooks.createForumTopic = { peerId, context in ForumUI.createTopic(peerId, context: context) }
        hooks.createGroupDirectly = { context, selectedPeers in createGroupDirectly(with: context, selectedPeers: selectedPeers) }
        hooks.openSpamBot = { context, callback in
            execute(inapp: inAppLink.followResolvedName(link: "@spambot", username: "spambot", postId: nil, forceProfile: false, context: context as! any AppAccountContext, action: nil, callback: callback))
        }
        hooks.restoreInlineAudioPlayer = { navigation, controller, context, attachVisible in InlineAudioPlayer(controller: controller, context: context, attachVisible: attachVisible).show(in: navigation) }
        hooks.requestOrJoinGroupCall = { context, peerId, joinAs, initialCall, initialInfo, joinHash, reference in
            requestOrJoinGroupCall(context: context, peerId: peerId, joinAs: joinAs, initialCall: initialCall, initialInfo: initialInfo, joinHash: joinHash, reference: reference) |> map(mapGroupCallJoinResult)
        }
        hooks.createVoiceChat = { context, peerId, canBeScheduled in createVoiceChat(context: context, peerId: peerId, canBeScheduled: canBeScheduled) }
        hooks.getGroupCallPanelData = { context, peerId in getGroupCallPanelData(context: context, peerId: peerId) }
        return hooks
    }

    public static var navigation: ChatNavigationHooks {
        var hooks = ChatNavigationHooks()
        connectPages(&hooks)
        hooks.startPhoneCall = { context, peerId, isVideo in
            (phoneCall(context: context, peerId: peerId, isVideo: isVideo) |> deliverOnMainQueue).start(next: { applyUIPCallResult(context, $0) })
        }
        hooks.requestConferenceCall = { requestOrJoinConferenceCall(context: $0, initialInfo: $1, reference: $2) |> map(mapGroupCallJoinResult) }
        hooks.selectGroupCallJoiner = { selectGroupCallJoiner(context: $0, peerId: $1, completion: $2, waiting: ambientInlineWait($0.window, bound: true)) }
        hooks.applyGroupCallResult = { sharedContext, call in
            guard let call = call as? any GroupCallContextProtocol else { return }
            PhoneCallUIHooks.shared.applyGroupCallResult(sharedContext, call)
        }
        hooks.showChatExport = showChatExportModal(context:peer:)
        hooks.showPaymentsReceipt = {
            let preview = LoomMediaImages.invoice(context: $0, invoice: $2)
            LoomScreens.open("payments.receipt", context: $0, state: preview.state.merging(["messageId": .int(Int($1.id))]) { $1 }, native: ["peerId": $1.peerId, "images": preview.images, "analyticsContext": $3 as Any], window: $0.window)
        }
        hooks.installAttachMenuBot = { installAttachMenuBot(context: $0, peer: $1, analyticsContext: $2, completion: $3) }
        hooks.openJoinChatBotWebView = { openJoinChatBotWebView(context: $0, botId: $1, url: $2, queryId: $3, joinedPeerId: $4, analyticsContext: $5) }
        hooks.showWallpaperPreview = { context, wallpaper, messageId, complete in
            LoomScreens.present("wallpaper.preview", context: context, native: ["wallpaper": wallpaper, "source": WallpaperSource.message(messageId, nil), "complete": { (_: TelegramWallpaper?) in complete() }], window: context.window)
        }
        hooks.showChatWallpaperSelector = { context, wallpaper, peer, complete in
            LoomScreens.present("wallpaper.picker", context: context, native: ["selected": wallpaper, "source": WallpaperSource.chat(peer, nil), "complete": { (_: TelegramWallpaper?) in complete() }], window: context.window)
        }
        return hooks
    }

    public static func media(_ account: @escaping () -> (any AppAccountContext)?) -> MediaRenderHooks {
        MediaRenderHooks(interactiveSymbolData: { account()?.diceCache.interactiveSymbolData(baseSymbol: $0, synchronous: $1) ?? .complete() },
                         presentStickerPreview: { QuickPreviewPlayback.present($0, window: $1, context: $2, initial: $3, tracksPress: $4) }, makeLottieRendererFromData: { data, fitzModifier, maximumOutputSize in
            LottieRemoteHooks.makeRenderer(data, fitzModifier: fitzModifier, maximumOutputSize: maximumOutputSize).map { renderer in
                MediaLottieRenderer(endFrame: { renderer.endFrame() }, renderFrameIfPossible: { renderer.renderFrameIfPossible(with: $0, pixels: &$1, width: $2, height: $3, bytesPerRow: $4) })
            }
        })
    }

    public static func install(account: @escaping () -> (any AppAccountContext)?, appUpdateState: @escaping () -> Signal<Value?, NoError>? = { nil }) {
        PeerMediaUIHooks.install(peerMediaHooks())
        PeerPickerHooks.install(peerPickerHooks())
        ShareUIHooks.install(shareHooks())
        installPages()
        installModelPreviews()
        installMenus(account: account)
        AudioPlayerUIHooks.install(audioPlayer(account))
        InstantPageRenderHooks.install(instantPageRenderHooks())
        StarsHooks.install(.init())
        installPaymentsHooks(.init(meUrlHost: { account()?.meUrlHost }))
        MediaRenderHooks.install(media(account))
        VideoRecorderPresentationHooks.shared = videoRecorderPresentationHooks()
        ChatHistoryUIHooks.install(history)
        PeerModerationHooks.install(moderation)
        AppActions.register(.featureShowSavedToDownloads) { _ = showSaveModal(for: $1.0, context: $0, animation: .success_saved, shouldBlur: false, kind: $1.1, onReveal: $1.2, delay: 3.0).start() }
        LockdownChatNavigationHooks.isOpen = { context, peerId in context.bindings.rootNavigation().stack.contains { chatSession($0)?.chatLocation.peerId == peerId } }
        AppActions.register(.chatInterfaceNewsFeedEnabled) { context, _ in newsFeedEnabled(context: context) }
        register(.linkPreview, or: nil) { context, preview in
            context.loomAppData.linkPreview(existing: preview.existingURL) { [weak preview] url, webpage in
                preview?.prepare(url, webpage: webpage) ?? .complete()
            }
        }
        AppActions.register(.entertainmentMakeChatInteraction) { ChatInteraction(chatLocation: .peer($1), context: $0) }
        register(.inputTextViewShowTranslate, or: ()) { context, input in
            let (window, from, draft, analyticsContext, onUse) = input
            LoomScreens.present("translate.modal", context: context, state: ["from": .string(from ?? ""), "toLang": .string(appAppearance.languageCode), "text": .string(draft.inputText)], native: ["entities": draft.messageTextEntities(), "draft": draft, "onUse": onUse, "analyticsContext": analyticsContext], window: window)
        }
        installNews()
        installSettings(appUpdateState: appUpdateState)
        register(.articleData, or: nil) { context, article in
            context.loomAppData.article(InstantPageStoredState.self) { [weak article] source, widths, update in
                article?.subscribe(source, widths: widths, update: update) ?? {}
            }
        }
        register(.chatListFilterContextMenuItems, or: []) { filterContextMenuItems($1.0, unreadCount: $1.1, includeAllMuted: $1.2, context: $0, environment: $0) }
        AppActions.register(.monetizationAdMenuItems) { chatMenuItems(for: $1.0, entry: nil, textLayout: nil, chatInteraction: $1.1 as! ChatInteraction, fromAdPromo: true) }
        register(.galleryCaptionLink, or: nil) { context, input in
            let (message, type, text, close) = input
            if case let .FormattedDate(format, date) = type { return ChatMessageEntities.formattedDateData(format, date: date, message: message, context: context) }
            if case .BotCommand = type, message.peers[message.id.peerId]?.isMonoForum == true { return nil }
            return ChatMessageEntities.linkValue(type, text: text, message: message, context: context, openInfo: { peerId, toChat, postId, action in
                toChat ? context.pushChat(peerId, focus: .init(messageId: postId), action: action, additional: true, reuse: .focus(.CenterEmpty)) : context.openProfile(peerId)
                close()
            }, botCommand: { commandText in
                close()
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
                close()
            }, applyProxy: { server in
                applyExternalProxy(server, accountManager: context.sharedContext.accountManager)
                close()
            }, openBank: { _ in }, openPhoneNumber: nil, openTonAddress: nil, confirm: true)
        }
        AppActions.register(.featureOpenQrStudio) { showQrStudio(context: $0, peerId: $1.0, morphSource: $1.1, analyticsContext: $1.2) }
        AppActions.register(.dataUsageClearWidgetStorage) { HTMLWidgetStorage.shared.removeAll(basePath: $0.account.basePath, peerId: $1) }
        installPortableActions()
    }

    static func register<Input, Output>(_ action: AppAction<Input, Output>, or unavailable: @autoclosure @escaping () -> Output, _ handler: @escaping (any AppAccountContext, Input) -> Output) {
        AppActions.register(action) { context, input in
            guard let context = context as? any AppAccountContext else { return unavailable() }
            return handler(context, input)
        }
    }
}

private func makeTopicRows<Context: AccountContextProtocol>(_ context: Context, select: @escaping (Int64?, MessageId?) -> Void) -> any ForumSidebarRowsContent {
    ForumSidebarRows(context: context, onSelect: select, savedMedia: { savedMediaDirectory(context: context) })
}

private func mapGroupCallJoinResult(_ result: RequestOrJoinGroupCallResult) -> ChatGroupCallJoinResult {
    switch result {
    case let .success(callContext): return .success(callContext)
    case .fail: return .fail
    case let .samePeer(callContext): return .samePeer(callContext)
    }
}
