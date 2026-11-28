import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentColorOption: Equatable {
    public let id: Int32
    public let colors: [String]
    public let channelBoostLevel: Int32?

    public init(id: Int32, colors: [String], channelBoostLevel: Int32? = nil) {
        self.id = id
        self.colors = colors
        self.channelBoostLevel = channelBoostLevel
    }

    var json: [String: Any] {
        var object: [String: Any] = ["id": Int(id), "colors": colors]
        if let name = LocalAgentNameColor.names[id] {
            object["name"] = name
        }
        if let channelBoostLevel {
            object["channel_boost_level"] = Int(channelBoostLevel)
        }
        return object
    }
}

public struct LocalAgentNameColor: Equatable {
    public let color: Int32?
    public let profileColor: Int32?
    public let collectible: Bool
    public let nameOptions: [LocalAgentColorOption]
    public let profileOptions: [LocalAgentColorOption]

    public init(color: Int32?, profileColor: Int32?, collectible: Bool = false, nameOptions: [LocalAgentColorOption], profileOptions: [LocalAgentColorOption]) {
        self.color = color
        self.profileColor = profileColor
        self.collectible = collectible
        self.nameOptions = nameOptions
        self.profileOptions = profileOptions
    }

    static let names: [Int32: String] = [0: "red", 1: "orange", 2: "violet", 3: "green", 4: "cyan", 5: "blue", 6: "pink"]

    static func resolve(_ raw: Any, in options: [LocalAgentColorOption]) -> Int32? {
        let text = "\(raw)".trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let id = Int32(text) ?? names.first(where: { $0.value == text })?.key
        return id.flatMap { id in options.contains(where: { $0.id == id }) ? id : nil }
    }
}

public protocol LocalAgentNameColorEnvironment: AnyObject {
    func nameColor(of chat: LocalAgentChat?) -> LocalAgentNameColor?
    func setNameColor(of chat: LocalAgentChat?, color: Int32, profileColor: Int32?) -> String?
}

public extension LocalAgentNameColorEnvironment {
    func nameColor(of chat: LocalAgentChat?) -> LocalAgentNameColor? {
        return nil
    }

    func setNameColor(of chat: LocalAgentChat?, color: Int32, profileColor: Int32?) -> String? {
        return "name colors are not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performNameColor(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "name_color" else {
            return nil
        }
        let target: Result<LocalAgentChat?, LocalAgentActionError> = params["chat"] == nil ? .success(nil) : administeredChat(params, permissions: permissions).map { Optional($0) }
        return target.flatMap { chat -> Result<Any, LocalAgentActionError> in
            if let chat, chat.kind != .channel {
                return .failure(.invalid("name colors are for you or a channel you manage"))
            }
            let who: Any = chat.map { $0.json as Any } ?? "me"
            let whose = chat.map { "“\($0.title)”" } ?? "your name"
            guard let current = self.environment.nameColor(of: chat) else {
                return .failure(.failed(L10n.nameColorActionsColorsLoadFailed))
            }
            var state: [String: Any] = ["chat": who, "color": current.collectible ? "collectible" : current.color.map { Int($0) } as Any, "profile_color": current.profileColor.map { Int($0) } ?? "none"]
            guard params["color"] != nil || params["profile_color"] != nil else {
                state["name_colors"] = current.nameOptions.map(\.json)
                state["profile_colors"] = current.profileOptions.map(\.json)
                state["note"] = chat == nil ? L10n.nameColorActionsPremiumColorsNote : L10n.nameColorActionsChannelBoostColorsNote
                return .success(state)
            }
            var color = current.color ?? 0
            if let raw = params["color"] {
                guard let id = LocalAgentNameColor.resolve(raw, in: current.nameOptions) else {
                    return .failure(.invalid("color is a name (red, orange, violet, green, cyan, blue, pink) or an id from name_color's name_colors"))
                }
                color = id
            }
            var profile = current.profileColor
            if let raw = params["profile_color"] {
                if "\(raw)".lowercased() == "none" {
                    profile = nil
                } else {
                    guard let id = LocalAgentNameColor.resolve(raw, in: current.profileOptions) else {
                        return .failure(.invalid("profile_color is none or an id from name_color's profile_colors"))
                    }
                    profile = id
                }
            }
            guard color != current.color || profile != current.profileColor || current.collectible else {
                return .success(["chat": who, "changed": false])
            }
            let colorName = LocalAgentNameColor.names[color] ?? "color \(color)"
            let profileName = profile.map { "profile color \($0)" } ?? "no profile color"
            return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.nameColorActionsChangeColorsQuestion, text: L10n.nameColorActionsChangeColorsConfirmation(whose, colorName, profileName), actionTitle: L10n.nameColorActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setNameColor(of: chat, color: color, profileColor: profile) {
                    return .failure(.failed(error))
                }
                return .success(["chat": who, "color": Int(color), "profile_color": profile.map { Int($0) } ?? "none", "changed": true])
            }
        }
    }
}

extension TelegramAgentEnvironment {
    func nameColor(of chat: LocalAgentChat?) -> LocalAgentNameColor? {
        let peerId = chat.flatMap { self.peerId($0) } ?? context.peerId
        guard let peer = wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap({ $0 }) else {
            return nil
        }
        let names = wait(context.engine.accountData.observeAvailableColorOptions(scope: .replies) |> take(1), timeout: 10)
        let profiles = wait(context.engine.accountData.observeAvailableColorOptions(scope: .profile) |> take(1), timeout: 10)
        func options(_ available: EngineAvailableColorOptions?) -> [LocalAgentColorOption] {
            return (available?.options ?? []).filter { !$0.value.isHidden }.map { option in
                LocalAgentColorOption(id: option.key, colors: option.value.light.palette.colors.map { String(format: "#%06X", $0 & 0xFFFFFF) }, channelBoostLevel: option.value.requiredChannelMinBoostLevel)
            }
        }
        var nameOptions = options(names)
        if nameOptions.isEmpty {
            nameOptions = LocalAgentNameColor.names.keys.sorted().map { LocalAgentColorOption(id: $0, colors: []) }
        }
        if let user = peer as? TelegramUser {
            switch user.nameColor {
            case .collectible?:
                return LocalAgentNameColor(color: nil, profileColor: user.profileColor?.rawValue, collectible: true, nameOptions: nameOptions, profileOptions: options(profiles))
            case let .preset(value)?:
                return LocalAgentNameColor(color: value.rawValue, profileColor: user.profileColor?.rawValue, nameOptions: nameOptions, profileOptions: options(profiles))
            case nil:
                return LocalAgentNameColor(color: nil, profileColor: user.profileColor?.rawValue, nameOptions: nameOptions, profileOptions: options(profiles))
            }
        }
        if let channel = peer as? TelegramChannel {
            return LocalAgentNameColor(color: channel.nameColor?.rawValue, profileColor: channel.profileColor?.rawValue, nameOptions: nameOptions, profileOptions: options(profiles))
        }
        return nil
    }

    func setNameColor(of chat: LocalAgentChat?, color: Int32, profileColor: Int32?) -> String? {
        let peerId = chat.flatMap { self.peerId($0) } ?? context.peerId
        guard let peer = wait(context.account.postbox.transaction { $0.getPeer(peerId) }).flatMap({ $0 }) else {
            return L10n.nameColorActionsChatUnavailable
        }
        let profile = profileColor.map { PeerNameColor(rawValue: $0) }
        if let user = peer as? TelegramUser {
            let signal = context.engine.accountData.updateNameColorAndEmoji(nameColor: .preset(color: PeerNameColor(rawValue: color), backgroundEmojiId: user.backgroundEmojiId), profileColor: profile, profileBackgroundEmojiId: profileColor == nil ? nil : user.profileBackgroundEmojiId)
            switch finish(signal) {
            case .some(.none):
                return nil
            case .some(.some):
                return L10n.nameColorActionsPremiumColorsChangeFailed
            case .none:
                return L10n.nameColorActionsRequestTimedOut
            }
        }
        guard let channel = peer as? TelegramChannel else {
            return L10n.nameColorActionsNoNameColor
        }
        let signal = context.engine.peers.updatePeerNameColorAndEmoji(peerId: peerId, nameColor: PeerNameColor(rawValue: color), backgroundEmojiId: channel.backgroundEmojiId, profileColor: profile, profileBackgroundEmojiId: profileColor == nil ? nil : channel.profileBackgroundEmojiId)
        switch finish(signal) {
        case .some(.none):
            return nil
        case .some(.some(.channelBoostRequired)):
            return L10n.nameColorActionsMoreBoostsRequired(channel.title)
        case .some(.some):
            return L10n.nameColorActionsColorsChangeFailed
        case .none:
            return L10n.nameColorActionsRequestTimedOut
        }
    }
}
