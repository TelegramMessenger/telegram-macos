import IdentifiedEquatable
import Foundation
import TelegramCore
import Postbox
import Localization
import LocalizedDateFormatting
import TGUIKit

public extension RenderedChannelParticipant {
    var isCreator: Bool {
        return participant.isCreator
    }
}

public extension ChannelParticipant {
    var isCreator:Bool {
        switch self {
        case .creator:
            return true
        default:
            return false
        }
    }
}

public extension TelegramChatAdminRightsFlags {
    var localizedString:String {
        switch self {
        case TelegramChatAdminRightsFlags.canAddAdmins:
            return L.eventLog.servicePromoteAddNewAdmins
        case TelegramChatAdminRightsFlags.canBanUsers:
            return L.eventLog.servicePromoteBanUsers
        case TelegramChatAdminRightsFlags.canChangeInfo:
            return L.eventLog.servicePromoteChangeInfo
        case TelegramChatAdminRightsFlags.canInviteUsers:
            return L.eventLog.servicePromoteAddUsers
        case TelegramChatAdminRightsFlags.canDeleteMessages:
            return L.eventLog.servicePromoteDeleteMessages
        case TelegramChatAdminRightsFlags.canEditMessages:
            return L.eventLog.servicePromoteEditMessages
        case TelegramChatAdminRightsFlags.canPinMessages:
            return L.eventLog.servicePromotePinMessages
        case TelegramChatAdminRightsFlags.canPostMessages:
            return L.eventLog.servicePromotePostMessages
        case TelegramChatAdminRightsFlags.canPostMessages:
            return L.eventLog.servicePromotePostMessages
        case TelegramChatAdminRightsFlags.canManageDirect:
            return L.eventLog.servicePromoteManageDirect
        case TelegramChatAdminRightsFlags.canBeAnonymous:
            return L.eventLog.servicePromoteRemainAnonymous
        case TelegramChatAdminRightsFlags.canManageCalls:
            return L.channel.adminLogCanManageCalls
        case TelegramChatAdminRightsFlags.canManageTopics:
            return L.channel.adminLogCanManageTopics
        default:
            return "Undefined Promotion"
        }
    }
}

public extension TelegramChatBannedRightsFlags {
    var localizedString:String {
        switch self {
        case TelegramChatBannedRightsFlags.banSendGifs:
            return L.eventLog.serviceDemoteSendGifs
        case TelegramChatBannedRightsFlags.banPinMessages:
            return L.eventLog.serviceDemotePinMessages
        case TelegramChatBannedRightsFlags.banAddMembers:
            return L.eventLog.serviceDemoteAddMembers
        case TelegramChatBannedRightsFlags.banSendPolls:
            return L.eventLog.serviceDemotePostPolls
        case TelegramChatBannedRightsFlags.banEmbedLinks:
            return L.eventLog.serviceDemoteEmbedLinks
        case TelegramChatBannedRightsFlags.banReadMessages:
            return ""
        case TelegramChatBannedRightsFlags.banSendGames:
            return L.eventLog.serviceDemoteEmbedLinks
        case TelegramChatBannedRightsFlags.banSendInline:
            return L.eventLog.serviceDemoteSendInline
        case TelegramChatBannedRightsFlags.banSendMedia:
            return L.eventLog.serviceDemoteSendMedia
        case TelegramChatBannedRightsFlags.banSendText:
            return L.eventLog.serviceDemoteSendMessages
        case TelegramChatBannedRightsFlags.banSendStickers:
            return L.eventLog.serviceDemoteSendStickers
        case TelegramChatBannedRightsFlags.banChangeInfo:
            return L.eventLog.serviceDemoteChangeInfo
        case TelegramChatBannedRightsFlags.banEditRank:
            return "Edit Custom Tag";
        default:
            return ""
        }
    }
}

public extension TelegramChatBannedRights {
    var formattedUntilDate: String {
        let formatter = FormatterCache.dateFormatter("datetime.short.local", { formatter in
            formatter.dateStyle = .short
            formatter.timeZone = NSTimeZone.local
            formatter.timeStyle = .short
        })
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(untilDate)))
    }
}

extension RenderedChannelParticipant : @retroactive ValueComparable {
    public func isValueLess(than rhs: RenderedChannelParticipant) -> Bool {
        let lhs = self
        let lhsInvitedAt: Int32
        let rhsInvitedAt: Int32
    
        switch lhs.participant {
        case .creator:
            lhsInvitedAt = Int32.min
        case .member(_, let invitedAt, _, _, _, _):
            lhsInvitedAt = invitedAt
        }
        switch rhs.participant {
        case .creator:
            rhsInvitedAt = Int32.min
        case .member(_, let invitedAt, _, _, _, _):
            rhsInvitedAt = invitedAt
        }
        return lhsInvitedAt < rhsInvitedAt
    }
}
