import Foundation
import Postbox
import TelegramCore

struct ClientMember: Equatable {
    enum Role: Equatable {
        case owner
        case admin(editable: Bool, promotedBy: PeerId?)
        case member(invitedBy: PeerId?)
    }

    let id: PeerId
    let role: Role
    let joined: Int32?
    let rank: String?

    init(_ participant: ChannelParticipant) {
        switch participant {
        case let .creator(id, _, rank): (self.id, role, joined, self.rank) = (id, .owner, nil, rank)
        case let .member(id, date, admin, _, rank, _): (self.id, role, joined, self.rank) = (id, admin.map { .admin(editable: $0.canBeEditedByAccountPeer, promotedBy: $0.promotedBy) } ?? .member(invitedBy: nil), date, rank)
        }
    }

    init(_ participant: GroupParticipant) {
        switch participant {
        case let .creator(id, rank): (self.id, role, joined, self.rank) = (id, .owner, nil, rank)
        case let .admin(id, _, date, rank): (self.id, role, joined, self.rank) = (id, .admin(editable: false, promotedBy: nil), date, rank)
        case let .member(id, inviter, date, rank): (self.id, role, joined, self.rank) = (id, .member(invitedBy: inviter), date, rank)
        }
    }

    var roleName: String {
        switch role {
        case .owner: return "owner"
        case .admin: return "admin"
        case .member: return "member"
        }
    }
}

enum ClientMemberAction: String {
    case promote, demote, remove
}

struct ClientRights {
    static let names: [(name: String, right: TelegramChatAdminRightsFlags)] = [
        ("changeInfo", .canChangeInfo), ("postMessages", .canPostMessages), ("editMessages", .canEditMessages), ("deleteMessages", .canDeleteMessages), ("banUsers", .canBanUsers), ("inviteUsers", .canInviteUsers), ("pinMessages", .canPinMessages),
        ("manageCalls", .canManageCalls), ("manageTopics", .canManageTopics), ("postStories", .canPostStories), ("editStories", .canEditStories), ("deleteStories", .canDeleteStories), ("manageDirect", .canManageDirect),
        ("manageWelcomeMessages", .canManageWelcomeMessages),
    ]

    let listsMembers: Bool
    private let account: PeerId
    private let group: TelegramGroup?
    private let channel: TelegramChannel?

    init(_ peer: Peer?, account: PeerId) {
        self.account = account
        if let channel = peer as? TelegramChannel, case .broadcast = channel.info { listsMembers = channel.adminRights != nil } else { listsMembers = peer is TelegramGroup || peer is TelegramChannel }
        group = (peer as? TelegramGroup).flatMap { $0.membership == .Member && $0.migrationReference == nil ? $0 : nil }
        channel = (peer as? TelegramChannel).flatMap { $0.participationStatus == .member ? $0 : nil }
    }

    private var ownsGroup: Bool {
        if case .creator? = group?.role { return true }
        return false
    }

    private var ownsChannel: Bool { channel?.flags.contains(.isCreator) == true }

    var addsMembers: Bool { group.map { !$0.hasBannedPermission(.banAddMembers) } ?? channel?.hasPermission(.inviteMembers) ?? false }
    var sharesLink: Bool { ownsGroup || ownsChannel || channel?.adminRights?.rights.contains(.canInviteUsers) == true }

    var editsInfo: Bool { group.map { !$0.hasBannedPermission(.banChangeInfo) } ?? channel?.hasPermission(.changeInfo) ?? false }
    var editsLink: Bool { ownsChannel }

    var promotion: TelegramChatAdminRightsFlags {
        let mask = channel.map { TelegramChatAdminRightsFlags.peerSpecific(peer: .channel($0)) } ?? .internal_groupSpecific
        let own = ownsGroup || ownsChannel ? mask : channel?.adminRights?.rights ?? []
        return own.intersection(mask).subtracting([.canAddAdmins, .canBeAnonymous])
    }

    func actions(on member: ClientMember) -> [ClientMemberAction] {
        guard member.id != account, member.role != .owner else { return [] }
        if let group { return actions(on: member, in: group) }
        guard let channel else { return [] }
        let promotes = channel.hasPermission(.addAdmins), bans = channel.hasPermission(.banMembers)
        guard case let .admin(editable, promoter) = member.role else { return (promotes ? [.promote] : []) + (bans ? [.remove] : []) }
        return (promotes && (ownsChannel || editable) ? [.demote] : []) + (bans && (ownsChannel || promoter == account) ? [.remove] : [])
    }

    private func actions(on member: ClientMember, in group: TelegramGroup) -> [ClientMemberAction] {
        switch (group.role, member.role) {
        case (.creator, .admin): return [.demote, .remove]
        case (.creator, .member): return [.promote, .remove]
        case (.admin, .member): return [.remove]
        case let (.member, .member(inviter)): return inviter == account ? [.remove] : []
        default: return []
        }
    }
}

enum ClientFailure: Error, Equatable {
    case text(String)
    case restricted(PeerId)

    func dialog(_ labels: ClientLabels, name: String = "", link: Bool = false) -> ClientDialog {
        guard case let .text(key) = self else {
            let text = labels.text(link ? "InviteFailed.Text.Single" : "InviteFailed.Text.Cant.Single", name)
            return ClientDialog(title: labels.text("InviteFailed.Title"), text: text, ok: link ? labels.text("VoiceChat.Invite.CopyInviteLink") : "", single: !link)
        }
        return ClientDialog(text: labels.text(key), single: true)
    }

    init(_ error: AddChannelMemberError, _ member: PeerId, group: Bool) {
        switch error {
        case .generic: self = .text("UnknownError")
        case .restricted: self = .restricted(member)
        case .notMutualContact: self = .text(group ? "GroupInfo.AddUserLeftError" : "ChannelInfo.AddUserLeftError")
        case .limitExceeded: self = .text("Channel.ErrorAddTooMuch")
        case .tooMuchJoined: self = .text("Invite.ChannelsTooMuch")
        case .bot: self = .text("Channel.AddBotErrorHaveRights")
        case .botDoesntSupportGroups: self = .text("Channel.BotDoesntSupportGroups")
        case .tooMuchBots: self = .text("Channel.TooMuchBots")
        case .kicked: self = .text("Channel.AddUserKickedError")
        }
    }

    init(_ error: AddGroupMemberError, _ member: PeerId) {
        switch error {
        case .generic: self = .text("UnknownError")
        case .groupFull: self = .text("Group.UsersTooMuchError")
        case .privacy: self = .restricted(member)
        case .notMutualContact: self = .text("GroupInfo.AddUserLeftError")
        case .tooManyChannels: self = .text("Invite.ChannelsTooMuch")
        }
    }

    init(_ error: UpdateChannelAdminRightsError, group: Bool) {
        let blocked = ClientFailure.text(group ? "Group.ErrorAddBlocked" : "Channel.ErrorAddBlocked")
        switch error {
        case .addMemberError(.restricted), .userBlocked: self = blocked
        case .addMemberError(.kicked): self = .text("Channel.AddAdminKickedError")
        case .addMemberError(.generic), .addMemberError(.bot), .generic, .adminsTooMuch: self = .text("Channel.Admins.AddAdminError")
        case let .addMemberError(error): self = ClientFailure(error, PeerId(0), group: group)
        case .notMemberCannotInvite: self = .text("Channel.Admins.Promote.UnmemberAdminError")
        }
    }

    init(_ error: AddGroupAdminError) {
        switch error {
        case .generic, .adminsTooMuch, .addMemberError(.generic): self = .text("Channel.Admins.AddAdminError")
        case .addMemberError(.privacy): self = .text("Group.ErrorAddBlocked")
        case let .addMemberError(error): self = ClientFailure(error, PeerId(0))
        }
    }
}
