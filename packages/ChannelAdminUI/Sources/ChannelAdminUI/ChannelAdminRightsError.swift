import TelegramCore
import Localization

func channelAdminRightsErrorText(_ error: UpdateChannelAdminRightsError, isGroup: Bool) -> String {
    switch error {
    case .notMemberCannotInvite:
        return L.channel.adminsPromoteUnmemberAdminError
    case .userBlocked:
        return isGroup ? L.group.errorAddBlocked : L.channel.errorAddBlocked
    case .adminsTooMuch, .generic:
        return L.channel.adminsAddAdminError
    case let .addMemberError(error):
        switch error {
        case .notMutualContact:
            return isGroup ? L.groupInfo.addUserLeftError : L.channelInfo.addUserLeftError
        case .limitExceeded:
            return L.channel.errorAddTooMuch
        case .botDoesntSupportGroups:
            return L.channel.botDoesntSupportGroups
        case .tooMuchBots:
            return L.channel.tooMuchBots
        case .tooMuchJoined:
            return L.invite.channelsTooMuch
        case .restricted:
            return isGroup ? L.group.errorAddBlocked : L.channel.errorAddBlocked
        case .kicked:
            return L.channel.addAdminKickedError
        case .bot, .generic:
            return L.channel.adminsAddAdminError
        }
    }
}

public func stringForRight(right: TelegramChatAdminRightsFlags, isGroup: Bool, defaultBannedRights: TelegramChatBannedRights?, isBot: Bool = false) -> String {
    if right.contains(.canChangeInfo) {
        return isGroup ? L.group.editAdminPermissionChangeInfo : L.channel.editAdminPermissionChangeInfo
    } else if right.contains(.canPostMessages) {
        return L.channel.editAdminPermissionPostMessages
    } else if right.contains(.canEditMessages) {
        return L.channel.editAdminPermissionEditMessages
    } else if right.contains(.canDeleteMessages) {
        return L.channel.editAdminPermissionDeleteMessages
    } else if right.contains(.canBanUsers) {
        return L.channel.editAdminPermissionBanUsers
    } else if right.contains(.canInviteUsers) {
        if isGroup {
            if let defaultBannedRights = defaultBannedRights, defaultBannedRights.flags.contains(.banAddMembers) {
                return L.channel.editAdminPermissionInviteMembers
            } else {
                return L.channel.editAdminPermissionInviteViaLink
            }
        } else {
            return L.channel.editAdminPermissionInviteSubscribers
        }

    } else if right.contains(.canManageDirect) {
        return L.channel.editAdminPermissionManageDirect
    } else if right.contains(.canManageWelcomeMessages) {
        return isBot ? L.channel.editAdminPermissionSendWelcomeMessages : L.channel.editAdminPermissionManageWelcomeMessages
    } else if right.contains(.canPinMessages) {
        return L.channel.editAdminPermissionPinMessages
    } else if right.contains(.canAddAdmins) {
        return L.channel.editAdminPermissionAddNewAdmins
    } else if right.contains(.canBeAnonymous) {
        return L.channel.editAdminPermissionAnonymous
    } else if right.contains(.canManageCalls) {
        return L.channel.editAdminManageCalls
    } else if right.contains(.canManageTopics) {
        return L.channel.editAdminManageTopics
    } else if right.contains(.canPostStories) {
        return L.channel.editAdminPostStories
    } else if right.contains(.canDeleteStories) {
        return L.channel.editAdminDeleteStories
    } else if right.contains(.canEditStories) {
        return L.channel.editAdminEditStories
    } else {
        return ""
    }
}
