import Foundation
import LoomCore
import LoomTelegramAPI

public enum LoomAppRequest: Equatable {
    case read(TelegramReadSource)
    case write(TelegramWriteOperation)
    case openChat
}

public enum LoomAppDecision: Equatable {
    case allow(LoomAppRequest)
    case deny(String)
}

public struct LoomAppPolicy: Equatable {
    public static let openChatFunction = "plugin.openChat"
    public static let maximumSubscriptions = 16
    public static let maximumPendingCalls = 8
    public static let maximumArguments = 8
    public static let maximumEmitBytes = 2 << 20

    public let grants: Set<String>

    public init(grants: Set<String>) {
        self.grants = grants.intersection(LoomAppManifest.allowedPermissions)
    }

    public init(manifest: LoomAppManifest, approved: Set<String>) {
        self.init(grants: Set(manifest.permissions).intersection(approved))
    }

    public var readPermissions: Set<TelegramReadPermission> {
        Set(grants.map(TelegramReadPermission.init(rawValue:)))
    }

    public func subscribe(_ name: String, arguments: [Value]) -> LoomAppDecision {
        guard let source = TelegramReadSource(rawValue: name) else { return .deny("unknownFunction") }
        guard grants.contains(source.permission.rawValue) else { return .deny("permissionDenied") }
        guard arguments.count <= Self.maximumArguments, TelegramReadArguments(validating: source, values: arguments) != nil else {
            return .deny("invalidArguments")
        }
        return .allow(.read(source))
    }

    public func call(_ name: String, arguments: [Value]) -> LoomAppDecision {
        guard arguments.count <= Self.maximumArguments else { return .deny("invalidArguments") }
        if name == Self.openChatFunction {
            guard grants.contains("chats.read") || grants.contains("messages.read") else { return .deny("permissionDenied") }
            guard let peer = arguments.first?.asString, TelegramReadPeerID(peer) != nil,
                  arguments.count == 1 || (arguments.count == 2 && (arguments[1] == .null || arguments[1].asString.flatMap(TelegramReadMessageID.init) != nil)) else {
                return .deny("invalidArguments")
            }
            return .allow(.openChat)
        }
        if let operation = TelegramWriteOperation(rawValue: name) {
            guard TelegramReadLibrary.isFunctionAuthorized(name, grants: grants) else { return .deny("permissionDenied") }
            return .allow(.write(operation))
        }
        if TelegramReadSource(rawValue: name) != nil {
            return .deny("readsUseSubscribe")
        }
        return .deny("unknownFunction")
    }
}
