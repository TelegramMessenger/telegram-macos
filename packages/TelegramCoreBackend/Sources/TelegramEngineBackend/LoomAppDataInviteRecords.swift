import Foundation
import LoomCore
import LoomTelegramAPI
import Postbox
import TelegramCore

public enum LoomAppDataInviteRecords {
    public static func peerName(_ peer: EnginePeer, id: Int64, avatar: String?, fields: [String: Value] = [:]) -> Value {
        var result = fields
        result["id"] = .string(String(id))
        if let avatar { result["avatar"] = .string(avatar) }
        switch peer {
        case let .user(user):
            let details: [String: Value] = [
                "firstName": optionalString(user.firstName), "lastName": optionalString(user.lastName),
                "phone": optionalString(user.phone), "anonymous": .bool(user.id.isAnonymousSavedMessages),
            ]
            if avatar != nil { result["user"] = .record(details) } else {
                result["user"] = true
                result.merge(details) { _, value in value }
            }
        case let .channel(channel): result["title"] = .string(channel.title)
        case let .legacyGroup(group): result["title"] = .string(group.title)
        case let .community(community): result["title"] = .string(community.title)
        case .secretChat: break
        }
        return .record(result)
    }

    private static func optionalString(_ value: String?) -> Value { value.map(Value.string) ?? .null }
}
