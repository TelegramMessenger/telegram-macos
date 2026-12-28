import InputDataUI
import LoomCore
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramEngineBackend
import TelegramContext

private let adminMessage = FeatureStrings("channel.admin.message")

public func stringForRight(right: TelegramChatAdminRightsFlags, isGroup: Bool, defaultBannedRights: TelegramChatBannedRights?, isBot: Bool = false) -> String {
    adminMessage(["rights": AdminRight.value(of: right), "group": .bool(isGroup), "bot": .bool(isBot),
                  "restricted": .bool(defaultBannedRights?.flags.contains(.banAddMembers) == true)])
}

public func addBotAsMember(context: any AccountContextProtocol, peer: Peer, to group: Peer) -> Signal<Never, String> {
    let added: Signal<Never, AddChannelMemberError> = group.isGroup
        ? context.engine.peers.addGroupMember(peerId: group.id, memberId: peer.id) |> mapError(\.channelError) |> ignoreValues
        : context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: group.id, memberIds: [peer.id]) |> ignoreValues
    return added |> mapError { adminMessage(["error": .string($0.code)]) }
}
