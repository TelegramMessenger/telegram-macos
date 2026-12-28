import LoomCore
import Postbox
import TelegramCore

public enum AdminRight: String, CaseIterable {
    case changeInfo, postMessages, editMessages, deleteMessages, banUsers, inviteUsers, pinMessages, addAdmins, anonymous
    case manageCalls, manageTopics, postStories, editStories, deleteStories, manageDirect
    case manageRanks, manageLinkedPeers, manageWelcomeMessages

    public var flag: TelegramChatAdminRightsFlags {
        switch self {
        case .changeInfo: .canChangeInfo
        case .postMessages: .canPostMessages
        case .editMessages: .canEditMessages
        case .deleteMessages: .canDeleteMessages
        case .banUsers: .canBanUsers
        case .inviteUsers: .canInviteUsers
        case .pinMessages: .canPinMessages
        case .addAdmins: .canAddAdmins
        case .anonymous: .canBeAnonymous
        case .manageCalls: .canManageCalls
        case .manageTopics: .canManageTopics
        case .postStories: .canPostStories
        case .editStories: .canEditStories
        case .deleteStories: .canDeleteStories
        case .manageDirect: .canManageDirect
        case .manageRanks: .canManageRanks
        case .manageLinkedPeers: .canManageLinkedPeers
        case .manageWelcomeMessages: .canManageWelcomeMessages
        }
    }

    public var name: String { rawValue }

    public init?(name: String) {
        if name == "welcome" { self = .manageWelcomeMessages } else { self.init(rawValue: name) }
    }

    public static let allFlags: TelegramChatAdminRightsFlags = allCases.reduce(into: []) { $0.insert($1.flag) }

    public static func names(of flags: TelegramChatAdminRightsFlags) -> [String] {
        allCases.filter { flags.contains($0.flag) }.map(\.name)
    }

    public static func value(of flags: TelegramChatAdminRightsFlags?) -> Value {
        flags.map { .list(names(of: $0).map(Value.string)) } ?? .null
    }

    public static func flags(named names: [String]) -> TelegramChatAdminRightsFlags {
        names.reduce(into: []) { if let right = AdminRight(name: $1) { $0.insert(right.flag) } }
    }

    public static func held(by peer: Peer) -> TelegramChatAdminRightsFlags {
        switch peer {
        case let channel as TelegramChannel:
            let listed = channel.adminRights?.rights ?? []
            guard channel.flags.contains(.isCreator) else { return listed }
            return allFlags.subtracting(.canBeAnonymous).union(listed.intersection(.canBeAnonymous))
        case let group as TelegramGroup:
            switch group.role {
            case .creator: return TelegramChatAdminRightsFlags.internal_groupSpecific.union(.canManageWelcomeMessages).subtracting(.canBeAnonymous)
            case let .admin(rights, _): return rights.rights
            case .member: return []
            }
        default:
            return []
        }
    }

    public func isHeld(by peer: Peer) -> Bool { Self.held(by: peer).contains(flag) }

    public func isAllowed(in peer: Peer) -> Bool {
        switch (peer, self) {
        case let (channel as TelegramChannel, .pinMessages): return channel.hasPermission(.pinMessages)
        case let (channel as TelegramChannel, .changeInfo): return channel.hasPermission(.changeInfo)
        case let (channel as TelegramChannel, .inviteUsers): return channel.hasPermission(.inviteMembers)
        case let (group as TelegramGroup, .pinMessages): return !group.hasBannedPermission(.banPinMessages)
        case let (group as TelegramGroup, .changeInfo): return !group.hasBannedPermission(.banChangeInfo)
        case let (group as TelegramGroup, .inviteUsers): return !group.hasBannedPermission(.banAddMembers)
        default: return isHeld(by: peer)
        }
    }
}

public extension AddChannelMemberError {
    var code: String {
        switch self {
        case .notMutualContact: "notMutualContact"
        case .limitExceeded: "limitExceeded"
        case .botDoesntSupportGroups: "botDoesntSupportGroups"
        case .tooMuchBots: "tooMuchBots"
        case .tooMuchJoined: "tooMuchJoined"
        case .restricted: "restricted"
        case .kicked: "kicked"
        case .bot: "bot"
        case .generic: "generic"
        }
    }
}

public extension UpdateChannelAdminRightsError {
    var code: String {
        switch self {
        case .notMemberCannotInvite: "notMemberCannotInvite"
        case .userBlocked: "userBlocked"
        case .adminsTooMuch, .generic, .addMemberError(.bot): "generic"
        case let .addMemberError(error): error.code
        }
    }
}

public extension AddGroupMemberError {
    var channelError: AddChannelMemberError {
        switch self {
        case .privacy(let result): .restricted(result?.forbiddenPeers.first)
        case .notMutualContact: .notMutualContact
        case .groupFull: .limitExceeded
        case .tooManyChannels: .tooMuchJoined
        case .generic: .generic
        }
    }
}

public extension AddGroupAdminError {
    var code: String {
        switch self {
        case let .addMemberError(error): error.channelError.code
        case .adminsTooMuch, .generic: "generic"
        }
    }
}

public extension ConvertGroupToSupergroupError {
    var code: String { self == .tooManyChannels ? "convert.tooManyChannels" : "convert.generic" }
}
