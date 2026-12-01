import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentOwnedBot: Equatable {
    public let chat: LocalAgentChat
    public let about: String?

    public init(chat: LocalAgentChat, about: String?) {
        self.chat = chat
        self.about = about
    }

    var json: [String: Any] {
        var object = chat.json
        if let about, !about.isEmpty {
            object["about"] = about
        }
        return object
    }
}

public enum LocalAgentBotEdit: Equatable {
    case name(String)
    case about(String)
}

public protocol LocalAgentMyBotsEnvironment: AnyObject {
    func ownedBots() -> [LocalAgentOwnedBot]?
    func editBot(_ bot: LocalAgentChat, _ edit: LocalAgentBotEdit) -> String?
}

public extension LocalAgentMyBotsEnvironment {
    func ownedBots() -> [LocalAgentOwnedBot]? {
        return nil
    }

    func editBot(_ bot: LocalAgentChat, _ edit: LocalAgentBotEdit) -> String? {
        return "editing bots is not supported here"
    }
}

extension LocalAgentActionDispatcher {
    func performMyBots(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "my_bots" else {
            return nil
        }
        guard let bots = environment.ownedBots() else {
            return .failure(.failed(L10n.myBotsActionsLoadFailed))
        }
        let name = LocalAgentActionDispatcher.string(params["name"])?.trimmingCharacters(in: .whitespacesAndNewlines)
        let about = LocalAgentActionDispatcher.string(params["about"]).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard name != nil || about != nil else {
            return .success(["bots": bots.map(\.json), "note": bots.isEmpty ? "The user owns no bots; they create them with @BotFather (start_bot @BotFather, then send /newbot)." : "Pass bot with name or about to change one. Commands, photo and description are set in @BotFather."])
        }
        let wanted = (LocalAgentActionDispatcher.string(params["bot"]) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "@ ")).lowercased()
        guard let bot = bots.first(where: { $0.chat.id == wanted || $0.chat.username?.lowercased() == wanted || $0.chat.title.lowercased() == wanted }) else {
            return .failure(.invalid("bot is the @username of one of your bots: " + (bots.isEmpty ? "you own none" : bots.compactMap { $0.chat.username.map { "@" + $0 } }.joined(separator: ", "))))
        }
        if let name, name.isEmpty || name.count > 64 {
            return .failure(.invalid("name is 1 to 64 characters"))
        }
        if let about, about.count > 120 {
            return .failure(.invalid("about is at most 120 characters"))
        }
        var changes: [String] = []
        if let name {
            changes.append("rename it to “\(name)”")
        }
        if let about {
            changes.append(about.isEmpty ? "clear its about text" : "set its about text to “\(about)”")
        }
        let handle = bot.chat.username.map { "@" + $0 } ?? bot.chat.title
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.myBotsActionsChangeYourBotQuestion, text: L10n.myBotsActionsChangeBotConfirmation(changes.joined(separator: " and "), handle), actionTitle: L10n.myBotsActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
            if let name, let error = self.environment.editBot(bot.chat, .name(name)) {
                return .failure(.failed(error))
            }
            if let about, let error = self.environment.editBot(bot.chat, .about(about)) {
                return .failure(.failed(error))
            }
            var result: [String: Any] = ["bot": handle]
            if let name {
                result["name"] = name
            }
            if let about {
                result["about"] = about
            }
            return .success(result)
        }
    }
}

extension TelegramAgentEnvironment {
    func ownedBots() -> [LocalAgentOwnedBot]? {
        guard let peers = wait(context.engine.peers.getPossibleStarRefBotTargets() |> take(1), timeout: 20) else {
            return nil
        }
        let bots = peers.compactMap { peer -> TelegramUser? in
            guard case let .user(user) = peer, let info = user.botInfo, info.flags.contains(.canEdit) else {
                return nil
            }
            return user
        }
        return bots.map { user in
            _ = wait(context.engine.peers.fetchAndUpdateCachedPeerData(peerId: user.id) |> take(1), timeout: 10)
            let about = wait(context.account.postbox.transaction { ($0.getPeerCachedData(peerId: user.id) as? CachedUserData)?.about }).flatMap { $0 }
            return LocalAgentOwnedBot(chat: chat(from: user, unread: nil), about: about)
        }
    }

    func editBot(_ bot: LocalAgentChat, _ edit: LocalAgentBotEdit) -> String? {
        guard let peerId = peerId(bot) else {
            return L10n.myBotsActionsBotUnavailable
        }
        let signal: Signal<Void, UpdateBotInfoError>
        switch edit {
        case let .name(name):
            signal = context.engine.peers.updateBotName(peerId: peerId, name: name)
        case let .about(about):
            signal = context.engine.peers.updateBotAbout(peerId: peerId, about: about)
        }
        switch finish(signal, timeout: 20) {
        case .some(.none):
            return nil
        case .some(.some):
            return L10n.myBotsActionsChangeFailed
        case .none:
            return L10n.myBotsActionsRequestTimedOut
        }
    }
}
