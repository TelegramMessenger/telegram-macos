import AppKit
import TGUIKit
import Postbox
import TelegramCore
import SwiftSignalKit
import TelegramContext
import TelegramTheme
import ChatUI
import ChatHistoryModel
import TelegramUtils

private struct LabLink: ChatHistoryInAppLinkValue {
    let link: String
    var chatHistoryInAppLink: ChatHistoryInAppLink { .other }
}

enum LabChatHooks {
    private static let executor = TextViewInteractions()

    private static let installed: Void = {
        LinkHooks.install(LinkHooks(callbackLink: { text, _ in text }, globalLinkExecutor: { executor }, openExternalLink: { _, _ in }, markdownLink: { $0 }, externalLink: { link, _ in link }, linkPayload: { $0 as? String }, detectLinks: { _, _ in }))
        ChatUIHooks.install(.placeholder)
        ChatMediaUIHooks.install(.placeholder)
        ChatHistoryModelHooks.install(.placeholder)
        ChatPanelsHooks.install(.placeholder)
        ChatHistoryUIHooks.install(
ChatHistoryUIHooks(peerInfoLink: { link, _, _, _, _, _ in LabLink(link: link) },
            followResolvedNameLink: { link, _, _, _, _, _, _ in LabLink(link: link) },
            botCommandLink: { command, _ in LabLink(link: command) },
            codeLink: { code, _ in LabLink(link: code) },
            hashtagLink: { hashtag, _ in LabLink(link: hashtag) },
            externalLink: { link, _ in LabLink(link: link) },
            giftLink: { link, _, _ in LabLink(link: link) },
            inAppLink: { url, _, _, _, _, _, _, _, _ in LabLink(link: url as String) },
            executeLink: { _ in  },
            detectLinks: { _, _, _, _, _, _, _, _, _, _ in  },
            copyContextText: { _ in "" },
            applyCodeSyntax: { _, _, _, _, _, _, _, _, _, _, _ in  },
            generateSyntaxThemeParams: { _, _, _ in [:] },
            makeShareMessageModal: { _, _ in fatalError("lab") },
            makeShareGroupedMessagesModal: { _, _, _ in fatalError("lab") },
            pushReactionPeerInfo: { _, _, _, _ in  },
            pushEditPeerInfo: { _, _, _ in  },
            openTopic: { _, _, _, _ in .complete() },
            makeChannelParticipantController: { _, _, _ in nil },
            participantModerationMenuItems: { _, _, _, _ in [] },
            makeFragmentAdsInfoController: { _, _, _ in nil },
            makeRichMessageTranslateModal: { _, _, _, _, _, _, _, _, _ in nil },
            makePollTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeMessageTranslateModal: { _, _, _, _, _, _, _, _ in nil },
            makeSelectedTextTranslateModal: { _, _, _, _, _, _, _ in nil },
            makeTranscriptionTranslateModal: { _, _, _, _, _, _, _ in nil },
            communityFilterCategories: { _ in .complete() },
            chatListFilterPredicate: { _, _ in nil },
            chatListFilterIsAllChats: { _ in false },
            forumChatListItems: { _, _ in .complete() },
            makeDownloadSearch: { _ in  },
            folderEmoticonDrawable: { _ in fatalError("lab") },
            makeForwardMessagesObject: { _, _, _, _ in fatalError("lab") },
            antiSpamBotConfiguration: { _ in fatalError("lab") },
            checkForUpdates: {  },
            navigateToScheduledChat: { _, _, _ in  },
            messageNewReactions: { _, _, _ in [] },
            makeReactionsWindow: { _, _, _, _, _, _ in fatalError("lab") },
            currencyAmount: { _, amount, _ in amount },
            currentCountriesConfiguration: { _ in fatalError("lab") },
            reactionSettings: { _ in .default },
            chatListFilterTitle: { _ in "" },
            emptyChatControllerType: { ViewController.self },
            wallet: ChatHistoryWalletHooks(withWalletAvailability: { _, f in f(false) }, walletContext: { _ in nil },
                                           makeWalletTransactionController: { _, _, _, _, _ in nil },
                                           makeCardView: { _ in fatalError("lab") },
                                           resolveTonAddress: { _, _, _ in .single(nil) }),
            richText: nil)
        )
        if !ChatInterfaceHooks.isInstalled {
            installChatInterfaceHooks(ChatInterfaceHooks(
                executeUrl: { _, _ in },
                executeConfirmedUrl: { _, _ in },
                makeNewPollController: { _, _ in nil },
                makeTopicIconFile: { _, _, _ in fatalError("lab") },
                peerIsForum: { ($0 as? TelegramChannel)?.flags.contains(.isForum) ?? false }
            ))
        }
    }()

    static func install() {
        _ = installed
    }
}
