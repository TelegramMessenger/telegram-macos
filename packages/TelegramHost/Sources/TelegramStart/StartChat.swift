import ChatCore
import ChatHistoryModel
import ChatInputPanel
import ChatModeTypes
import ChatUI
import InputDataUI
import InstantPageRendering
import LoomUI
import MediaRecorder
import Postbox
import SceneEffects
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramHelpers
import TelegramMedia
import TelegramUtils

enum StartChat {
    static func install() {
        ChatInputUIHooks.install(ChatInputUIHooks(bindEntertainment: { _ in }, wallet: ChatInputWalletHooks(), highlightRichTextSyntax: { $3(nil) },
                                                  isEntertainmentSidebarAvailable: { _ in false }, updateEntertainmentSidebar: { _ in }))
        SceneEffectsHooks.install(.placeholder)
        ChatNavigationHooks.install(ChatNavigationHooks())
        ChatHistoryModelHooks.installChat()
        MediaRecorderHooks.installChat()
        ChatHistoryUIHooks.install(history())
        LinkHooks.install(LinkHooks(callbackLink: { StartChatLink.text($0, $1) }, openExternalLink: { StartChatLink.web($0, $1).open() }, markdownLink: { StartChatLink.web($0) }, externalLink: { StartChatLink.web($0, $1) },
                                    copiedLinkURL: { ($0 as? StartChatLink)?.link }))
        var hooks = ChatUIHooks()
        hooks.bind { ($0 as? StartContext)?.loomAppData }
        ChatUIHooks.install(hooks)
        presentation()
        ChatLoomScreens.register()
    }

    private static func presentation() {
        installTelegramContextHooks(.init(peerTitle: { $0.displayTitle }))
        MediaRenderHooks.install(MediaRenderHooks(alert: { LoomAppUI.info($1, for: $0) },
                                                  toast: { window, text, button, callback in LoomAppUI.toast(text, button: button, for: window, callback: callback.map { action in { _ in action() } }) }))
        InstantPageRenderHooks.install(InstantPageRenderHooks(renderMath: { _, _, _, _, _ in nil }))
        ChatInterfaceHooks.install(ChatInterfaceHooks(executeUrl: { StartChatLink.web($1).open() }, executeConfirmedUrl: { StartChatLink.web($1, true).open() }))
    }

    private static func history() -> ChatHistoryUIHooks {
        ChatHistoryUIHooks(
            peerInfoLink: { link, peerId, action, openChat, post, open in
                StartChatLink(link: link) { open(peerId, openChat, post.map { MessageId(peerId: peerId, namespace: Namespaces.Message.Cloud, id: $0) }, action) }
            },
            followResolvedNameLink: { StartChatLink.name($0, $1, post: $2, profile: $3, $4, $5, $6) },
            botCommandLink: { StartChatLink.text($0, $1) }, codeLink: { StartChatLink.text($0, $1) }, hashtagLink: { StartChatLink.text($0, $1) },
            externalLink: { StartChatLink.web($0, $1) }, giftLink: { link, _, _ in StartChatLink.web(link) },
            inAppLink: { link, _, _, _, _, _, _, _, confirm in StartChatLink.web(link as String, confirm) },
            executeLink: { link, _ in (link as? StartChatLink)?.open() },
            copyContextText: { _ in "" },
            codeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in [] }, generateSyntaxThemeParams: { _, _, _ in [:] },
            pushReactionPeerInfo: { _, _, _, _ in }, pushEditPeerInfo: { _, _ in }, showChannelParticipant: { _, _, _, _, _ in },
            participantModerationMenuItems: { _, _, _, _ in [] }, showFragmentAdsInfo: { _, _, _, _ in }, showTranslateModal: { _, _, _, _, _, _, _, _, _ in },
            makeForwardMessagesObject: { _, _, _, _, _ in StartForward() },
            antiSpamBotConfiguration: { _ in StartAntiSpamBot() }, checkForUpdates: {},
            messageNewReactions: { $0.newReactions(with: $1, isTags: $2) }, makeReactionsWindow: { _, _, _, _, _, _ in { _ in } },
            wallet: ChatHistoryWalletHooks(withWalletAvailability: { $1(false) }, walletContext: { _ in nil }, showWalletTransaction: { _, _, _, _, _, _ in }, resolveTonAddress: { _, _, _ in .single(nil) }))
    }
}
