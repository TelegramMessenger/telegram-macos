import LoomCore
import TelegramCore
import SwiftSignalKit
import TelegramEngineBackend
import TelegramContext

private let adminMessage = FeatureStrings("channel.admin.message")

public func stringForRight(right: TelegramChatAdminRightsFlags, isGroup: Bool, defaultBannedRights: TelegramChatBannedRights?, isBot: Bool = false) -> String {
    adminMessage(["rights": AdminRight.value(of: right), "group": .bool(isGroup), "bot": .bool(isBot),
                  "restricted": .bool(defaultBannedRights?.flags.contains(.banAddMembers) == true)])
}

public func addBotAsMember(context: any AccountContextProtocol, botId: EnginePeer.Id, to groupId: EnginePeer.Id) -> Signal<Never, String> {
    let added: Signal<Never, AddChannelMemberError> = groupId.namespace == Namespaces.Peer.CloudGroup
        ? context.engine.peers.addGroupMember(peerId: groupId, memberId: botId) |> mapError(\.channelError) |> ignoreValues
        : context.peerChannelMemberCategoriesContextsManager.addMembers(peerId: groupId, memberIds: [botId]) |> ignoreValues
    return added |> mapError { adminMessage(["error": .string($0.code)]) }
}
