import InputDataUI
import LoomCore
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramContext

let channelAdminRightSpecs: [(name: String, flag: TelegramChatAdminRightsFlags)] = [
    ("changeInfo", .canChangeInfo), ("postMessages", .canPostMessages), ("editMessages", .canEditMessages),
    ("deleteMessages", .canDeleteMessages), ("banUsers", .canBanUsers), ("inviteUsers", .canInviteUsers),
    ("pinMessages", .canPinMessages), ("addAdmins", .canAddAdmins), ("anonymous", .canBeAnonymous),
    ("manageCalls", .canManageCalls), ("manageTopics", .canManageTopics), ("postStories", .canPostStories),
    ("editStories", .canEditStories), ("deleteStories", .canDeleteStories), ("manageDirect", .canManageDirect),
    ("manageRanks", .canManageRanks), ("manageLinkedPeers", .canManageLinkedPeers), ("manageWelcomeMessages", .canManageWelcomeMessages),
]

func adminRightNames(_ flags: TelegramChatAdminRightsFlags?, table: [(String, TelegramChatAdminRightsFlags)] = channelAdminRightSpecs) -> Value {
    flags.map { f in .list(table.compactMap { f.contains($0.1) ? .string($0.0) : nil }) } ?? .null
}

private func addMemberErrorCode(_ error: AddChannelMemberError) -> String {
    switch error {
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

private let adminMessage = FeatureStrings("channel.admin.message")

public func stringForRight(right: TelegramChatAdminRightsFlags, isGroup: Bool, defaultBannedRights: TelegramChatBannedRights?, isBot: Bool = false) -> String {
    adminMessage(["rights": adminRightNames(right), "group": .bool(isGroup), "bot": .bool(isBot),
                  "restricted": .bool(defaultBannedRights?.flags.contains(.banAddMembers) == true)])
}

public func addBotAsMember(context: any AccountContextProtocol, peer: Peer, to group: Peer) -> Signal<Never, String> {
    if group.isGroup {
        return context.engine.peers.addGroupMember(peerId: group.id, memberId: peer.id)
        |> mapError { _ in L.unscoped.unknownError } |> ignoreValues
    }
    return context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: group.id, memberIds: [peer.id])
    |> mapError { adminMessage(["error": .string(addMemberErrorCode($0))]) } |> ignoreValues
}
