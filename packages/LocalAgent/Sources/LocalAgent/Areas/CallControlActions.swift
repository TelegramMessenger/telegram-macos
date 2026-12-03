import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramContext

public enum LocalAgentCallCommand: Equatable {
    case mute
    case unmute
    case cameraOn
    case cameraOff
    case screenOn
    case screenOff
    case hangUp
}

public struct LocalAgentCallState: Equatable {
    public var status: String
    public var peerId: PeerId?
    public var isOutgoing: Bool
    public var isMuted: Bool
    public var camera: Bool
    public var screen: Bool
    public var seconds: Double?

    public init(status: String, peerId: PeerId?, isOutgoing: Bool, isMuted: Bool, camera: Bool, screen: Bool, seconds: Double? = nil) {
        self.status = status
        self.peerId = peerId
        self.isOutgoing = isOutgoing
        self.isMuted = isMuted
        self.camera = camera
        self.screen = screen
        self.seconds = seconds
    }
}

public enum LocalAgentVoiceChatCommand: Equatable {
    case mute
    case unmute
    case raiseHand
    case lowerHand
    case leave
}

public struct LocalAgentVoiceChatState: Equatable {
    public var title: String?
    public var peerId: PeerId?
    public var isMuted: Bool
    public var canUnmute: Bool
    public var raisedHand: Bool

    public init(title: String?, peerId: PeerId?, isMuted: Bool, canUnmute: Bool, raisedHand: Bool) {
        self.title = title
        self.peerId = peerId
        self.isMuted = isMuted
        self.canUnmute = canUnmute
        self.raisedHand = raisedHand
    }
}

public protocol LocalAgentCallControlEnvironment: AnyObject {
    func currentCall(_ command: LocalAgentCallCommand?) -> (state: LocalAgentCallState, chat: LocalAgentChat?)?
    func currentVoiceChat(_ command: LocalAgentVoiceChatCommand?) -> (state: LocalAgentVoiceChatState, chat: LocalAgentChat?)?
}

public extension LocalAgentCallControlEnvironment {
    func currentCall(_ command: LocalAgentCallCommand?) -> (state: LocalAgentCallState, chat: LocalAgentChat?)? {
        return nil
    }

    func currentVoiceChat(_ command: LocalAgentVoiceChatCommand?) -> (state: LocalAgentVoiceChatState, chat: LocalAgentChat?)? {
        return nil
    }
}

extension LocalAgentActionDispatcher {
    func performCallControl(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "call_state":
            return confirmIfNeeded(rule, request(L.callControlActions.seeTheCallInProgress)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let call = self.environment.currentCall(nil) else {
                    return .success(["in_call": false])
                }
                return .success(self.callJSON(call.state, chat: call.chat, permissions: permissions))
            }
        case "call_control", "end_call":
            let command: Result<LocalAgentCallCommand, LocalAgentActionError> = action == "end_call" ? .success(.hangUp) : callCommand(params)
            return command.flatMap { command in
                self.confirmIfNeeded(rule, self.request(command == .hangUp ? L.callControlActions.endTheCallInProgress : L.callControlActions.changeTheCallInProgress)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let current = self.environment.currentCall(nil) else {
                        return .failure(.failed(L.callControlActions.noCall))
                    }
                    if let chat = current.chat {
                        if chat.isNeverAvailable {
                            return .failure(.neverAvailable(chat.title))
                        }
                        if permissions.isBlocked(chat) {
                            return .failure(.blocked(chat.title))
                        }
                    }
                    guard let updated = self.environment.currentCall(command) else {
                        return .success(["in_call": false, "note": L.callControlActions.callEnded])
                    }
                    return .success(self.callJSON(updated.state, chat: updated.chat, permissions: permissions))
                }
            }
        case "voice_chat_state":
            return confirmIfNeeded(rule, request(L.callControlActions.seeTheVoiceChatYouAreIn)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let voiceChat = self.environment.currentVoiceChat(nil) else {
                    return .success(["in_voice_chat": false])
                }
                return .success(self.voiceChatJSON(voiceChat.state, chat: voiceChat.chat, permissions: permissions))
            }
        case "voice_chat_control", "leave_voice_chat":
            let command: Result<LocalAgentVoiceChatCommand, LocalAgentActionError> = action == "leave_voice_chat" ? .success(.leave) : voiceChatCommand(params)
            return command.flatMap { command in
                self.confirmIfNeeded(rule, self.request(command == .leave ? L.callControlActions.leaveTheVoiceChat : L.callControlActions.changeHowYouTakePartInTheVoiceChat)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard let current = self.environment.currentVoiceChat(nil) else {
                        return .failure(.failed(L.callControlActions.noVoiceChat))
                    }
                    if let chat = current.chat {
                        if chat.isNeverAvailable {
                            return .failure(.neverAvailable(chat.title))
                        }
                        if permissions.isBlocked(chat) {
                            return .failure(.blocked(chat.title))
                        }
                    }
                    if command == .unmute, !current.state.canUnmute {
                        return .failure(.failed(L.callControlActions.mutedByAdmin))
                    }
                    guard let updated = self.environment.currentVoiceChat(command) else {
                        return .success(["in_voice_chat": false, "note": L.callControlActions.voiceChatLeft])
                    }
                    return .success(self.voiceChatJSON(updated.state, chat: updated.chat, permissions: permissions))
                }
            }
        default:
            return nil
        }
    }

    func callCommand(_ params: [String: Any]) -> Result<LocalAgentCallCommand, LocalAgentActionError> {
        switch LocalAgentActionDispatcher.string(params["command"]) {
        case "mute":
            return .success(.mute)
        case "unmute":
            return .success(.unmute)
        case "camera_on":
            return .success(.cameraOn)
        case "camera_off":
            return .success(.cameraOff)
        case "screen_on":
            return .success(.screenOn)
        case "screen_off":
            return .success(.screenOff)
        default:
            return .failure(.invalid("command must be mute, unmute, camera_on, camera_off, screen_on or screen_off; end_call hangs up"))
        }
    }

    func voiceChatCommand(_ params: [String: Any]) -> Result<LocalAgentVoiceChatCommand, LocalAgentActionError> {
        switch LocalAgentActionDispatcher.string(params["command"]) {
        case "mute":
            return .success(.mute)
        case "unmute":
            return .success(.unmute)
        case "raise_hand":
            return .success(.raiseHand)
        case "lower_hand":
            return .success(.lowerHand)
        default:
            return .failure(.invalid("command must be mute, unmute, raise_hand or lower_hand; leave_voice_chat leaves"))
        }
    }

    func callJSON(_ state: LocalAgentCallState, chat: LocalAgentChat?, permissions: LocalAgentPermissions) -> [String: Any] {
        var object: [String: Any] = ["in_call": true, "status": state.status, "outgoing": state.isOutgoing, "muted": state.isMuted, "camera": state.camera, "screen": state.screen]
        if let seconds = state.seconds {
            object["seconds"] = Int(seconds)
        }
        if let chat {
            if chat.isNeverAvailable || permissions.isBlocked(chat) {
                object["protected"] = true
            } else {
                object["chat"] = chat.json
            }
        }
        return object
    }

    func voiceChatJSON(_ state: LocalAgentVoiceChatState, chat: LocalAgentChat?, permissions: LocalAgentPermissions) -> [String: Any] {
        var object: [String: Any] = ["in_voice_chat": true, "muted": state.isMuted, "can_unmute": state.canUnmute, "raised_hand": state.raisedHand]
        if let chat, chat.isNeverAvailable || permissions.isBlocked(chat) {
            object["protected"] = true
            return object
        }
        if let title = state.title, !title.isEmpty {
            object["title"] = title
        }
        if let chat {
            object["chat"] = chat.json
        }
        return object
    }
}

extension TelegramAgentEnvironment {
    func currentCall(_ command: LocalAgentCallCommand?) -> (state: LocalAgentCallState, chat: LocalAgentChat?)? {
        guard AppActions.isRegistered(.localAgentCallControl) else {
            return nil
        }
        let context = self.context
        guard let state = onMain({ AppActions.perform(.localAgentCallControl, context, command) ?? nil }) else {
            return nil
        }
        return (state, state.peerId.flatMap { peer($0) })
    }

    func currentVoiceChat(_ command: LocalAgentVoiceChatCommand?) -> (state: LocalAgentVoiceChatState, chat: LocalAgentChat?)? {
        guard AppActions.isRegistered(.localAgentVoiceChatControl) else {
            return nil
        }
        let context = self.context
        guard let state = onMain({ AppActions.perform(.localAgentVoiceChatControl, context, command) ?? nil }) else {
            return nil
        }
        return (state, state.peerId.flatMap { peer($0) })
    }
}
