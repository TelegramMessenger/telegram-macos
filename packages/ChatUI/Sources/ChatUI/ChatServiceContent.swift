import Cocoa
import TGUIKit
import TelegramCore
import Postbox
import ChatHistoryModel
import Localization
import MessageUtils
import TelegramContext
import TelegramMediaUtils
import TelegramTheme
import TelegramUtils

struct ChatServiceContent {
    typealias GiftData = ChatServicePayloads.GiftData
    typealias SuggestpostHeader = ChatServicePayloads.SuggestpostHeader
    typealias SuggestPostData = ChatServicePayloads.SuggestPostData
    typealias WalletTransferData = ChatServicePayloads.WalletTransferData

    let message: Message
    let peer: Peer
    let media: TelegramMediaAction
    let chatInteraction: ChatInteraction
    let context: any AccountContextProtocol
    let entry: ChatHistoryEntry
    let theme: TelegramPresentationTheme
    let linkColor: NSColor
    let grayTextColor: NSColor
    let authorId: PeerId?
    let authorName: String
    let isIncoming: Bool
    let nameColor: (PeerId) -> NSColor
    let attributedString: NSMutableAttributedString
    let recorder: LocalizedTextRecorder?

    var imageArguments: TransformImageArguments?
    var image: TelegramMediaImage?
    var giftData: ChatServicePayloads.GiftData?
    var walletTransferData: ChatServicePayloads.WalletTransferData?
    var offerData: ChatServicePayloads.OfferData?
    var onchainOfferReply: MessageId?
    var isDirectOnchainGift = false
    var acceptsOnchainGift = false
    var suggestPhotoData: ChatServicePayloads.SuggestPhotoData?
    var wallpaperData: ChatServicePayloads.WallpaperData?
    var suggestChannelsData: ChannelSuggestData?
    var suggestPostStatus: ChatServicePayloads.SuggestPostData?
    var suggestPostHeader: ChatServicePayloads.SuggestpostHeader?
    var setThemeData: ChatServicePayloads.SetThemeData?
    var suggestBirthdayData: ChatServicePayloads.SuggestBirthdayData?
    var communityChangedData: ChatServicePayloads.CommunityChangedData?
    var copyProtectionRequestData: ChatServicePayloads.CopyProtectionRequestData?

    init(message: Message, peer: Peer, media: TelegramMediaAction, chatInteraction: ChatInteraction, context: any AccountContextProtocol, entry: ChatHistoryEntry, theme: TelegramPresentationTheme, linkColor: NSColor, grayTextColor: NSColor, authorId: PeerId?, authorName: String, isIncoming: Bool, nameColor: @escaping (PeerId) -> NSColor, attributedString: NSMutableAttributedString) {
        self.message = message
        self.peer = peer
        self.media = media
        self.chatInteraction = chatInteraction
        self.context = context
        self.entry = entry
        self.theme = theme
        self.linkColor = linkColor
        self.grayTextColor = grayTextColor
        self.authorId = authorId
        self.authorName = authorName
        self.isIncoming = isIncoming
        self.nameColor = nameColor
        self.attributedString = attributedString
        self.recorder = authorId != nil && !authorName.isEmpty ? LocalizedTextRecorder(value: authorName) : nil
    }

    static func make(message: Message, media: TelegramMediaAction, interaction: ChatInteraction, context: any AccountContextProtocol, entry: ChatHistoryEntry, theme: TelegramPresentationTheme, text: NSMutableAttributedString) -> Self? {
        guard let peer = coreMessageMainPeer(message) else { return nil }
        let bubbled = entry.renderType == .bubble
        let color = theme.chatServiceItemTextColor
        let linkColor = theme.controllerBackgroundMode.hasWallpaper ? color : (bubbled ? theme.chat.linkColor(true, true) : theme.colors.link)
        var content = Self(message: message, peer: peer, media: media, chatInteraction: interaction, context: context, entry: entry, theme: theme, linkColor: linkColor, grayTextColor: color, authorId: message.author?.id, authorName: message.author?.displayTitle ?? "", isIncoming: message.isIncoming(context.account, bubbled), nameColor: { _ in color }, attributedString: text)
        content.build(media.action)
        return content
    }

    static func applyBoldMarkup(to text: NSMutableAttributedString) {
        if text.string.contains("**") {
            text.detectBoldColorInString(with: .medium(.text))
        }
    }

    mutating func build(_ action: TelegramMediaActionType) {
        guard let recorder = recorder else {
            dispatch(action)
            return
        }
        LocalizedArguments.record(recorder) {
            dispatch(action)
        }
    }

    private mutating func dispatch(_ action: TelegramMediaActionType) {
        switch action {
        case .addedMembers, .removedMembers, .joinedByLink, .joinedByRequest, .joinedChannel, .peerJoined, .joinedViaCommunity, .communityChanged, .groupCreatorChange:
            memberText(action)
        case .groupCreated, .photoUpdated, .titleUpdated, .customText, .pinnedMessageUpdated, .channelMigratedFromGroup, .groupMigratedToChannel, .messageAutoremoveTimeoutUpdated, .historyScreenshot, .setChatTheme, .suggestedProfilePhoto, .setChatWallpaper, .setSameChatWallpaper, .suggestedBirthday, .copyProtectionToggle, .copyProtectionRequest, .geoProximityReached:
            chatText(action)
        case .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .attachMenuBotAllowed, .requestedPeer, .webViewData, .gameScore, .botInvite, .managedBotCreated:
            botText(action)
        case .phoneCall, .groupPhoneCall, .inviteToGroupPhoneCall:
            callText(action)
        case .topicCreated, .topicEdited, .todoCompletions, .todoAppendTasks, .pollOptionAppended, .pollOptionDeleted:
            topicText(action)
        case .paymentSent, .paymentRefunded, .giftPremium, .giveawayLaunched, .giveawayResults, .boostsApplied, .giftStars, .giftTon, .paidMessagesRefunded, .paidMessagesPriceEdited, .suggestedPostApprovalStatus, .suggestedPostSuccess, .suggestedPostRefund, .noPaidMessagesTokenUsed:
            paymentText(action)
        case .starGift, .starGiftUnique, .starGiftPurchaseOffer, .starGiftPurchaseOfferDeclined, .starGiftOnchainOffer:
            giftText(action)
        case .walletTonConnectRequest, .gramTransfer:
            walletText(action)
        default:
            break
        }
    }

    func appendLinkingAuthor(_ text: String, color: NSColor, font: NSFont) {
        let appended = attributedString.append(string: text, color: color, font: font)
        guard let authorId = authorId else {
            return
        }
        let range: NSRange
        if let inserted = recorder?.range(in: text) {
            range = NSRange(location: appended.location + inserted.location, length: inserted.length)
        } else {
            range = attributedString.string.nsstring.range(of: authorName)
        }
        if range.location != NSNotFound {
            linkAuthor(authorId, range: range)
        }
    }

    func linkAuthorName() {
        if let authorId = authorId {
            let range = attributedString.string.nsstring.range(of: authorName)
            if range.location != NSNotFound {
                linkAuthor(authorId, range: range)
            }
        }
    }

    private func linkAuthor(_ authorId: PeerId, range: NSRange) {
        let link = ChatHistoryLink.peerInfo(link: "", peerId:authorId, action:nil, openChat: false, postId: nil, callback: chatInteraction.openInfo)
        attributedString.add(link: link, for: range, color: nameColor(authorId))
        attributedString.addAttribute(.font, value: NSFont.medium(theme.fontSize), range: range)
    }
}
