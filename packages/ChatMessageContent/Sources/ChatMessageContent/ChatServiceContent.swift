import LoomApp; import ChatCore
import FeatureNavigation
import Foundation
import LoomUI; import PlatformServices
import TelegramCore
import ChatHistoryModel
import Localization
import ChatModeTypes
import TelegramContext
import TelegramMedia
import TelegramTheme
import TelegramUtils

public struct ChatServiceContent {
    typealias GiftData = ChatServicePayloads.GiftData
    typealias WalletTransferData = ChatServicePayloads.WalletTransferData

    let message: EngineRawMessage
    let peer: EngineRawPeer
    let chatInteraction: ChatInteraction
    let context: any AccountContextProtocol
    let entry: ChatHistoryEntry
    let theme: TelegramPresentationTheme
    let linkColor: PlatformColor
    let grayTextColor: PlatformColor
    let authorId: EnginePeer.Id?
    let authorName: String
    let isIncoming: Bool
    let composer: ChatTextComposer
    let recorder: LocalizedTextRecorder?

    public internal(set) var imageArguments: TransformImageArguments?
    public internal(set) var giftData: ChatServicePayloads.GiftData?
    public internal(set) var walletTransferData: ChatServicePayloads.WalletTransferData?
    public internal(set) var suggestPhotoData: ChatServicePayloads.SuggestPhotoData?
    public internal(set) var wallpaperData: ChatServicePayloads.WallpaperData?
    public internal(set) var suggestPostHeader: ChatServicePayloads.GiftData.UniqueAttributes?
    public internal(set) var setThemeData: ChatServicePayloads.SetThemeData?
    public internal(set) var communityChangedData: ChatServicePayloads.CommunityChangedData?
    public internal(set) var sharingRequest: Bool?

    public static func make(message: EngineRawMessage, media: TelegramMediaAction, interaction: ChatInteraction, context: any AccountContextProtocol, entry: ChatHistoryEntry, theme: TelegramPresentationTheme, text: ChatTextComposer) -> Self? {
        guard let peer = coreMessageMainPeer(message) else { return nil }
        let bubbled = entry.renderType == .bubble
        let color = theme.chatServiceItemTextColor
        let linkColor = theme.controllerBackgroundMode.hasWallpaper ? color : (bubbled ? theme.chat.bubble(true, true).link : theme.colors.link)
        let authorId = message.author?.id
        let authorName = message.author?.displayTitle ?? ""
        let recorder = authorId != nil && !authorName.isEmpty ? LocalizedTextRecorder(value: authorName) : nil
        var content = Self(message: message, peer: peer, chatInteraction: interaction, context: context, entry: entry, theme: theme, linkColor: linkColor, grayTextColor: color, authorId: authorId, authorName: authorName, isIncoming: message.isIncoming(context.account, bubbled), composer: text, recorder: recorder)
        content.build(media.action)
        return content
    }

    mutating func build(_ action: TelegramMediaActionType) {
        guard let recorder else { return dispatch(action) }
        LocalizedArguments.record(recorder) { dispatch(action) }
    }

    private mutating func dispatch(_ action: TelegramMediaActionType) {
        switch action {
        case .addedMembers, .removedMembers, .joinedByLink, .joinedByRequest, .joinedChannel, .peerJoined, .joinedViaCommunity, .communityChanged, .groupCreatorChange, .groupCreated:
            memberText(action)
        case .photoUpdated, .titleUpdated, .customText, .pinnedMessageUpdated, .channelMigratedFromGroup, .groupMigratedToChannel, .messageAutoremoveTimeoutUpdated, .historyScreenshot, .setChatTheme, .suggestedProfilePhoto, .setChatWallpaper, .setSameChatWallpaper, .copyProtectionToggle, .copyProtectionRequest, .geoProximityReached:
            chatText(action)
        case .botDomainAccessGranted, .botAppAccessGranted, .botSentSecureValues, .attachMenuBotAllowed, .requestedPeer, .webViewData, .gameScore, .botInvite, .managedBotCreated:
            botText(action)
        case .groupPhoneCall, .inviteToGroupPhoneCall:
            callText(action)
        case .topicCreated, .topicEdited, .todoCompletions, .todoAppendTasks, .pollOptionAppended, .pollOptionDeleted:
            topicText(action)
        case .paymentSent, .paymentRefunded, .giftPremium, .giveawayLaunched, .giveawayResults, .boostsApplied, .giftStars, .giftTon, .paidMessagesRefunded, .paidMessagesPriceEdited, .suggestedPostSuccess, .suggestedPostRefund, .noPaidMessagesTokenUsed:
            paymentText(action)
            readMarks()
        case .starGift, .starGiftUnique, .starGiftPurchaseOffer, .starGiftPurchaseOfferDeclined, .starGiftOnchainOffer:
            giftText(action)
            readMarks()
        case .walletTonConnectRequest, .gramTransfer:
            walletText(action)
            readMarks()
        case .phoneNumberRequest, .suggestedPostApprovalStatus:
            composer.append(string: serviceMessageText(message, context: context).0, color: grayTextColor, font: .normal(theme.fontSize))
            readMarks()
        case let .suggestedBirthday(birthday):
            append(ChatServicePresentation.resolve("suggestedBirthday", [
                "author": .string(authorName), "byAccount": .bool(authorId == context.peerId), "peer": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? "")
            ]))
            guard let date = birthday.dateForPicker else { return }
            composer.append(string: ": ", color: grayTextColor, font: .normal(theme.fontSize))
            let range = composer.append(string: birthday.formatted, color: grayTextColor, font: .medium(theme.fontSize))
            guard authorId != context.peerId else { return }
            composer.add(link: inAppLink.callback("", { [context] _ in context.addBirthday(height: 394, suggested: date) }), for: range, color: linkColor)
        case .unknown, .historyCleared, .phoneCall, .conferenceCall, .giftCode, .prizeStars:
            break
        }
    }

    var spoilersRevealed: Bool {
        chatInteraction.presentation.interfaceState.revealedSpoilers.contains(message.id)
    }

    private func readMarks() {
        if composer.string.contains("**") {
            composer.detectBoldColorInString(with: .medium(.text))
        }
    }

    func append(_ text: Value?, size: CGFloat? = nil, people: [EnginePeer.Id] = [], openChat: Bool = false, link: (String, NSRange) -> Void = { _, _ in }) {
        let size = size ?? theme.fontSize
        for case let .record(run) in text?.asList ?? [] {
            let range = composer.append(string: run["text"]?.asString ?? "", color: grayTextColor, font: run["bold"]?.isTruthy == true ? .medium(size) : .normal(size))
            guard range.length > 0, let target = run["link"]?.asString else { continue }
            let number = Int(target)
            if let peerId = target == "author" ? authorId : number.flatMap({ people.indices.contains($0) ? people[$0] : nil }) {
                linkPeer(peerId, range: range, openChat: openChat)
            } else if number == nil {
                link(target, range)
            }
        }
    }

    func appendLinkingAuthor(_ text: String, color: PlatformColor, font: LoomFont) {
        let appended = composer.append(string: text, color: color, font: font)
        guard let authorId = authorId else {
            return
        }
        let range: NSRange
        if let inserted = recorder?.range(in: text) {
            range = NSRange(location: appended.location + inserted.location, length: inserted.length)
        } else {
            range = composer.string.nsstring.range(of: authorName)
        }
        linkPeer(authorId, range: range)
    }

    func linkAuthorName() {
        if let authorId {
            linkPeer(authorId, range: composer.string.nsstring.range(of: authorName))
        }
    }

    func linkPeer(_ peerId: EnginePeer.Id, range: NSRange, openChat: Bool = false) {
        guard range.location != NSNotFound else { return }
        let link = inAppLink.peerInfo(link: "", peerId: peerId, action: nil, openChat: openChat, postId: nil, callback: chatInteraction.openInfo)
        composer.add(link: link, for: range, color: grayTextColor)
        composer.setFont(LoomFont.medium(theme.fontSize), range: range)
    }
}
