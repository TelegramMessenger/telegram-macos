import Foundation
import LockdownMode

public enum LocalAgentRule {
    case allow, confirm, deny
}

public struct LocalAgentPermissions {
    public var enabled = true
    public var lockdown = false
    public var actions: [String: LocalAgentRule] = ["send_message": .confirm]
    public init() {}
    public static func load() -> LocalAgentPermissions { LocalAgentPermissions() }
    public func rule(for action: String) -> LocalAgentRule { actions[action] ?? .allow }
    public func isLockdownDenied(_ action: String) -> Bool { false }
}

public struct LocalAgentChat {
    public enum Kind { case user, saved }
    public var id = "1"
    public var title = "Private"
    public var username: String?
    public var kind: Kind = .user
}

public struct LocalAgentConfirmation {
    public let title: String
    public let text: String
    public let actionTitle: String
    public var lockdownCategory: LockdownMode.Category? = nil
    public var chatKey: String? = nil
}

public protocol LocalAgentEnvironment: AnyObject {
    var passcodeGate: LocalAgentPasscodeGate { get }
    func resolveChat(_ reference: String) -> LocalAgentChat?
    func recentChats(limit: Int) -> [LocalAgentChat]
    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome
    func send(_ text: String, to chat: LocalAgentChat) -> Bool
    func postingProblem(_ chat: LocalAgentChat) -> String?
}

public final class LocalAgentPendingConfirmation {
    public enum Outcome: String, Equatable {
        case approved
        case declined
        case expired
    }
}

final class LocalAgentDraftApproval {
    func take(_ confirmation: LocalAgentConfirmation) -> Bool { true }
}

enum LocalAgentUIControl {
    static func beginWaiting() {}
    static func endWaiting() {}
}

final class FakeEnvironment: LocalAgentEnvironment {
    let passcodeGate = LocalAgentPasscodeGate(locked: false)
    var onRecentChats: (() -> Void)?
    var onConfirm: (() -> Void)?
    var recentChatLimits: [Int] = []
    var confirmations: [LocalAgentConfirmation] = []
    var sent: [String] = []
    var deletions = 0

    func resolveChat(_ reference: String) -> LocalAgentChat? { LocalAgentChat() }
    func postingProblem(_ chat: LocalAgentChat) -> String? { nil }

    func recentChats(limit: Int) -> [LocalAgentChat] {
        recentChatLimits.append(limit)
        onRecentChats?()
        return [LocalAgentChat()]
    }

    func confirm(_ confirmation: LocalAgentConfirmation) -> LocalAgentPendingConfirmation.Outcome {
        confirmations.append(confirmation)
        onConfirm?()
        return .approved
    }

    func send(_ text: String, to chat: LocalAgentChat) -> Bool {
        sent.append(text)
        return true
    }
}

extension LocalAgentActionDispatcher {
    static func string(_ value: Any?) -> String? { value as? String }
    static func actionName(_ value: String) -> String { value }

    func performEngine(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: action, text: "Test", actionTitle: "Allow")).flatMap {
            switch action {
            case "list_chats":
                return .success(environment.recentChats(limit: 10))
            case "send_message":
                return .success(environment.send(params["text"] as? String ?? "", to: LocalAgentChat()))
            case "delete_messages":
                (environment as? FakeEnvironment)?.deletions += 1
                return .success(true)
            default:
                return .failure(.notAllowed(action))
            }
        }
    }
}

final class TelegramAgentEnvironment {
    let passcodeGate = LocalAgentPasscodeGate(locked: false)
}

public final class LocalAgentClient {
    var attempts: [[String: Any]] = []
    var send: (([String: Any]) -> Result<(Int, [String: Any]), LocalAgentError>)?

    func transmit(method: String, path: String, json: [String: Any]?, timeout: Int, isAuthorized: (() -> Bool)?, onStream: ((Data) -> Void)?, onSent: (() -> Void)?) -> Result<(Int, [String: Any]), LocalAgentError> {
        guard isAuthorized?() != false else {
            return .failure(.stopped)
        }
        attempts.append(json ?? [:])
        onSent?()
        return send?(json ?? [:]) ?? .success((200, [:]))
    }
}
