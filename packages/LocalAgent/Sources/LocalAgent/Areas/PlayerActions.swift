import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public enum LocalAgentPlayerCommand: Equatable {
    case play
    case pause
    case toggle
    case next
    case previous
    case seek(Double)
    case speed(Double)
}

public struct LocalAgentPlayerState: Equatable {
    public var kind: String
    public var title: String
    public var performer: String?
    public var isPlaying: Bool
    public var position: Double
    public var duration: Double
    public var speed: Double
    public var peerId: PeerId?
    public var messageId: Int32?
    public var hasNext: Bool
    public var hasPrevious: Bool

    public init(kind: String, title: String, performer: String? = nil, isPlaying: Bool, position: Double, duration: Double, speed: Double, peerId: PeerId? = nil, messageId: Int32? = nil, hasNext: Bool = false, hasPrevious: Bool = false) {
        self.kind = kind
        self.title = title
        self.performer = performer
        self.isPlaying = isPlaying
        self.position = position
        self.duration = duration
        self.speed = speed
        self.peerId = peerId
        self.messageId = messageId
        self.hasNext = hasNext
        self.hasPrevious = hasPrevious
    }
}

public struct LocalAgentPlayer {
    public let state: LocalAgentPlayerState
    public let chat: LocalAgentChat?

    public init(state: LocalAgentPlayerState, chat: LocalAgentChat?) {
        self.state = state
        self.chat = chat
    }
}

public protocol LocalAgentPlayerEnvironment: AnyObject {
    func player(_ command: LocalAgentPlayerCommand?) -> LocalAgentPlayer?
}

public extension LocalAgentPlayerEnvironment {
    func player(_ command: LocalAgentPlayerCommand?) -> LocalAgentPlayer? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    static let playerSpeeds: [Double] = [0.5, 1, 1.5, 2]

    func performPlayer(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "player_state":
            return confirmIfNeeded(rule, request(L10n.playerActionsSeePlayback)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let player = self.environment.player(nil) else {
                    return .success(["playing": false, "note": L10n.playerActionsNothingPlaying])
                }
                return self.playerJSON(player, permissions: permissions)
            }
        case "player_control":
            return playerCommand(params).flatMap { command in
                self.confirmIfNeeded(rule, self.request(L10n.playerActionsControlPlayer)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let current = self.environment.player(nil) else {
                        return .failure(.failed(L10n.playerActionsStartPlaybackFirst))
                    }
                    if let chat = current.chat {
                        if chat.isNeverAvailable {
                            return .failure(.neverAvailable(chat.title))
                        }
                        if permissions.isBlocked(chat) {
                            return .failure(.blocked(chat.title))
                        }
                    }
                    if case .seek = command, current.state.duration <= 0 {
                        return .failure(.failed(L10n.playerActionsTrackLengthUnknown))
                    }
                    if case .next = command, !current.state.hasNext {
                        return .failure(.failed(L10n.playerActionsNoNextTrack))
                    }
                    if case .previous = command, !current.state.hasPrevious {
                        return .failure(.failed(L10n.playerActionsNoPreviousTrack))
                    }
                    guard let player = self.environment.player(command) else {
                        return .success(["playing": false, "note": L10n.playerActionsPlayerClosed])
                    }
                    return self.playerJSON(player, permissions: permissions)
                }
            }
        default:
            return nil
        }
    }

    func playerCommand(_ params: [String: Any]) -> Result<LocalAgentPlayerCommand, LocalAgentActionError> {
        switch LocalAgentActionDispatcher.string(params["command"]) {
        case "play":
            return .success(.play)
        case "pause":
            return .success(.pause)
        case "toggle":
            return .success(.toggle)
        case "next":
            return .success(.next)
        case "previous":
            return .success(.previous)
        case "seek":
            guard let seconds = (params["seconds"] as? NSNumber)?.doubleValue, seconds.isFinite, seconds >= 0, seconds <= 10_000_000 else {
                return .failure(.invalid("seek needs seconds, the position from the start, e.g. 90"))
            }
            return .success(.seek(seconds))
        case "speed":
            guard let speed = (params["speed"] as? NSNumber)?.doubleValue, LocalAgentActionDispatcher.playerSpeeds.contains(speed) else {
                return .failure(.invalid("speed must be 0.5, 1, 1.5 or 2"))
            }
            return .success(.speed(speed))
        default:
            return .failure(.invalid("command must be play, pause, toggle, next, previous, seek or speed"))
        }
    }

    func playerJSON(_ player: LocalAgentPlayer, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError> {
        let state = player.state
        var object: [String: Any] = ["playing": state.isPlaying, "kind": state.kind, "position": (state.position * 10).rounded() / 10, "duration": (state.duration * 10).rounded() / 10, "speed": state.speed, "has_next": state.hasNext, "has_previous": state.hasPrevious]
        if let chat = player.chat, chat.isNeverAvailable || permissions.isBlocked(chat) {
            object["protected"] = true
            object["note"] = L10n.playerActionsHiddenChatNote
            return .success(object)
        }
        object["title"] = state.title
        if let performer = state.performer, !performer.isEmpty {
            object["performer"] = performer
        }
        if let chat = player.chat {
            object["chat"] = chat.json
        }
        if let messageId = state.messageId {
            object["message_id"] = Int(messageId)
        }
        return .success(object)
    }
}

extension TelegramAgentEnvironment {
    func player(_ command: LocalAgentPlayerCommand?) -> LocalAgentPlayer? {
        guard let hook = LocalAgentHooks.shared?.audioPlayer else {
            return nil
        }
        let context = self.context
        guard let state = onMain({ hook(context, command) }) else {
            return nil
        }
        return LocalAgentPlayer(state: state, chat: state.peerId.flatMap { peer($0) })
    }
}
