import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentPersonalChannels: Equatable {
    public let current: String?
    public let channels: [(chat: LocalAgentChat, subscribers: Int?)]

    public init(current: String?, channels: [(chat: LocalAgentChat, subscribers: Int?)]) {
        self.current = current
        self.channels = channels
    }

    public static func == (lhs: LocalAgentPersonalChannels, rhs: LocalAgentPersonalChannels) -> Bool {
        return lhs.current == rhs.current && lhs.channels.map(\.chat) == rhs.channels.map(\.chat)
    }
}

public protocol LocalAgentPersonalChannelEnvironment: AnyObject {
    func personalChannels() -> LocalAgentPersonalChannels?
    func setPersonalChannel(_ channel: LocalAgentChat?) -> String?
}

public extension LocalAgentPersonalChannelEnvironment {
    func personalChannels() -> LocalAgentPersonalChannels? {
        return nil
    }

    func setPersonalChannel(_ channel: LocalAgentChat?) -> String? {
        return "changing the personal channel is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performPersonalChannel(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "personal_channel" else {
            return nil
        }
        guard let state = environment.personalChannels() else {
            return .failure(.failed(L10n.personalChannelActionsChannelsLoadFailed))
        }
        let listed: [[String: Any]] = state.channels.map { item in
            var object = item.chat.json
            if let subscribers = item.subscribers {
                object["subscribers"] = subscribers
            }
            return object
        }
        let current = state.channels.first { $0.chat.id == state.current }?.chat
        guard let wanted = LocalAgentActionDispatcher.string(params["channel"])?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty else {
            var result: [String: Any] = ["channels": listed, "note": state.channels.isEmpty ? "Only public channels the user owns can be shown on the profile; they have none." : "Pass channel (@username or id) to show it on the profile, or none to remove it."]
            result["current"] = current?.json ?? (state.current == nil ? "none" : ["id": state.current!])
            return .success(result)
        }
        if ["none", "remove", "off"].contains(wanted.lowercased()) {
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.personalChannelActionsRemoveThePersonalChannel, text: L10n.personalChannelActionsTheAgentWantsToRemoveTheChannelShownOn, actionTitle: L10n.personalChannelActionsRemove)).flatMap { () -> Result<Any, LocalAgentActionError> in
                self.environment.setPersonalChannel(nil).map { .failure(.failed($0)) } ?? .success(["personal_channel": "none"])
            }
        }
        let key = wanted.trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased()
        guard let channel = state.channels.first(where: { $0.chat.id == key || $0.chat.username?.lowercased() == key || $0.chat.title.lowercased() == key })?.chat else {
            return .failure(.invalid("channel is one of your public channels: " + (state.channels.isEmpty ? "you own none" : state.channels.map { $0.chat.username.map { "@" + $0 } ?? $0.chat.title }.joined(separator: ", "))))
        }
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.personalChannelActionsShowAChannelOnYourProfile, text: L10n.personalChannelActionsShowChannelInfo(channel.title), actionTitle: L10n.personalChannelActionsShow)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.setPersonalChannel(channel).map { .failure(.failed($0)) } ?? .success(["personal_channel": channel.json])
        }
    }
}

extension TelegramAgentEnvironment {
    func personalChannels() -> LocalAgentPersonalChannels? {
        guard let admined = wait(context.engine.peers.adminedPublicChannels(scope: .forPersonalProfile) |> take(1), timeout: 20) else {
            return nil
        }
        let selected = wait(context.engine.data.get(TelegramEngine.EngineData.Item.Peer.PersonalChannel(id: context.peerId)), timeout: 10)
        var current: String?
        if case let .known(value)? = selected {
            current = value.map { String($0.peerId.toInt64()) }
        }
        return LocalAgentPersonalChannels(current: current, channels: admined.map { (chat(from: $0.peer._asPeer(), unread: nil), $0.subscriberCount.map { Int($0) }) })
    }

    func setPersonalChannel(_ channel: LocalAgentChat?) -> String? {
        var personal: TelegramPersonalChannel?
        if let channel {
            guard let peerId = peerId(channel) else {
                return L10n.personalChannelActionsChannelUnavailable
            }
            personal = TelegramPersonalChannel(peerId: peerId, subscriberCount: nil, topMessageId: nil)
        }
        return wait(context.engine.accountData.updatePersonalChannel(personalChannel: personal) |> map { _ -> Void in } |> then(.single(())) |> take(1), timeout: 20) == nil ? L10n.personalChannelActionsRequestTimedOut : nil
    }
}
