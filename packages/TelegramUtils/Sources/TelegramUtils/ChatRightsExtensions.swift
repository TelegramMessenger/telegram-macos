import Foundation
import Strings
import LocalizedDateFormatting
import TelegramCore

public extension ChannelParticipant {
    fileprivate var invitedAtSortKey: Int32 {
        if case let .member(_, invitedAt, _, _, _, _) = self { return invitedAt }
        return .min
    }
}

public extension TelegramChatAdminRightsFlags {
    private static let titles: [Int32: () -> String] = [
        canAddAdmins.rawValue: { L.eventLog.servicePromoteAddNewAdmins },
        canBanUsers.rawValue: { L.eventLog.servicePromoteBanUsers },
        canChangeInfo.rawValue: { L.eventLog.servicePromoteChangeInfo },
        canInviteUsers.rawValue: { L.eventLog.servicePromoteAddUsers },
        canDeleteMessages.rawValue: { L.eventLog.servicePromoteDeleteMessages },
        canEditMessages.rawValue: { L.eventLog.servicePromoteEditMessages },
        canPinMessages.rawValue: { L.eventLog.servicePromotePinMessages },
        canPostMessages.rawValue: { L.eventLog.servicePromotePostMessages },
        canManageDirect.rawValue: { L.eventLog.servicePromoteManageDirect },
        canBeAnonymous.rawValue: { L.eventLog.servicePromoteRemainAnonymous },
        canManageCalls.rawValue: { L.channel.adminLogCanManageCalls },
        canManageTopics.rawValue: { L.channel.adminLogCanManageTopics },
    ]

    var localizedString: String {
        Self.titles[rawValue]?() ?? "Undefined Promotion"
    }
}

public extension TelegramChatBannedRightsFlags {
    private static let titles: [Int32: () -> String] = [
        banSendGifs.rawValue: { L.eventLog.serviceDemoteSendGifs },
        banPinMessages.rawValue: { L.eventLog.serviceDemotePinMessages },
        banAddMembers.rawValue: { L.eventLog.serviceDemoteAddMembers },
        banSendPolls.rawValue: { L.eventLog.serviceDemotePostPolls },
        banEmbedLinks.rawValue: { L.eventLog.serviceDemoteEmbedLinks },
        banSendGames.rawValue: { L.eventLog.serviceDemoteEmbedLinks },
        banSendInline.rawValue: { L.eventLog.serviceDemoteSendInline },
        banSendMedia.rawValue: { L.eventLog.serviceDemoteSendMedia },
        banSendPhotos.rawValue: { L.channel.editAdminPermissionSendPhotos },
        banSendVideos.rawValue: { L.channel.editAdminPermissionSendVideos },
        banSendFiles.rawValue: { L.channel.editAdminPermissionSendFiles },
        banSendMusic.rawValue: { L.channel.editAdminPermissionSendMusic },
        banSendVoice.rawValue: { L.channel.editAdminPermissionSendVoice },
        banSendInstantVideos.rawValue: { L.channel.editAdminPermissionSendInstantVideo },
        banSendReactions.rawValue: { L.channelPermissions.sendReactions },
        banManageTopics.rawValue: { L.channel.editAdminPermissionCreateTopics },
        banSendText.rawValue: { L.eventLog.serviceDemoteSendMessages },
        banSendStickers.rawValue: { L.eventLog.serviceDemoteSendStickers },
        banChangeInfo.rawValue: { L.eventLog.serviceDemoteChangeInfo },
        banEditRank.rawValue: { "Edit Custom Tag" },
    ]

    var localizedString: String {
        Self.titles[rawValue]?() ?? ""
    }
}

public extension TelegramChatBannedRights {
    var formattedUntilDate: String {
        FormatterCache.dateFormatter("datetime.short.local") {
            $0.dateStyle = .short
            $0.timeZone = NSTimeZone.local
            $0.timeStyle = .short
        }.string(from: Date(timeIntervalSince1970: TimeInterval(untilDate)))
    }
}

extension RenderedChannelParticipant: @retroactive ValueComparable {
    public func isValueLess(than rhs: RenderedChannelParticipant) -> Bool {
        participant.invitedAtSortKey < rhs.participant.invitedAtSortKey
    }
}
