import Foundation
import LoomCore

public enum TelegramAPIErrorCode: String, CaseIterable, Equatable, Hashable {
    case permissionDenied = "ERR_PERMISSION_DENIED"
    case invalidArguments = "ERR_INVALID_ARGUMENTS"
    case hiddenPeer = "ERR_HIDDEN_PEER"
    case secretChatForbidden = "ERR_SECRET_CHAT_FORBIDDEN"
    case privateSpaceSuspended = "ERR_PRIVATE_SPACE_SUSPENDED"
    case rateLimited = "ERR_RATE_LIMITED"
    case budgetExceeded = "ERR_BUDGET_EXCEEDED"
    case memoryCapExceeded = "ERR_MEMORY_CAP_EXCEEDED"
    case confirmationRequired = "ERR_CONFIRMATION_REQUIRED"
    case confirmationCancelled = "ERR_CONFIRMATION_CANCELLED"
    case confirmationUnavailable = "ERR_CONFIRMATION_UNAVAILABLE"
    case confirmationExpired = "ERR_CONFIRMATION_EXPIRED"
    case adminRequired = "ERR_ADMIN_REQUIRED"
    case undoUnavailable = "ERR_UNDO_UNAVAILABLE"
    case featureUnavailable = "ERR_FEATURE_UNAVAILABLE"
    case notFound = "ERR_NOT_FOUND"
    case backendFailed = "ERR_BACKEND_FAILED"

    public var summary: String {
        switch self {
        case .permissionDenied:
            return "Document trust level or granted permission category does not allow this operation."
        case .invalidArguments:
            return "One or more arguments failed type, range, identifier, or length validation."
        case .hiddenPeer:
            return "Target peer, message, or cursor belongs to a hidden chat."
        case .secretChatForbidden:
            return "Secret chat peers and messages are never exposed to Loom documents or plugins."
        case .privateSpaceSuspended:
            return "Telegram data access is suspended while the Hidden Chats private space is unlocked."
        case .rateLimited:
            return "Per-document or per-plugin rate limit was exceeded; retry after cooldown."
        case .budgetExceeded:
            return "Concurrent subscription limit or per-minute event budget was exhausted."
        case .memoryCapExceeded:
            return "Payload or total retained memory exceeded the per-plugin memory cap."
        case .confirmationRequired:
            return "Write operations always require an explicit app-rendered user confirmation."
        case .confirmationCancelled:
            return "The user declined or dismissed the confirmation sheet."
        case .confirmationUnavailable:
            return "Confirmation UI is unavailable in background sessions or while another sheet is open."
        case .confirmationExpired:
            return "The confirmation expired or the prepared content changed."
        case .adminRequired:
            return "Pinning or unpinning requires administrator permission in the target chat."
        case .undoUnavailable:
            return "Operation is not undoable, the undo token is invalid, or the undo window expired."
        case .featureUnavailable:
            return "Requested engine capability (translation, summarization, read receipts, or stats) is unavailable."
        case .notFound:
            return "Requested peer, message, folder, or username does not exist."
        case .backendFailed:
            return "Underlying TelegramEngine request failed."
        }
    }

    public var retryable: Bool {
        switch self {
        case .rateLimited, .budgetExceeded, .privateSpaceSuspended, .confirmationUnavailable, .backendFailed:
            return true
        default:
            return false
        }
    }
}

public struct TelegramAPIError: Error, Equatable {
    public let code: TelegramAPIErrorCode
    public let message: String
    public let operation: String?
    public let details: [String: Value]

    public init(_ code: TelegramAPIErrorCode, message: String? = nil, operation: String? = nil, details: [String: Value] = [:]) {
        self.code = code
        self.message = message ?? code.summary
        self.operation = operation
        self.details = details
    }

    public var value: Value {
        var fields: [String: Value] = [
            "ok": .bool(false),
            "code": .string(code.rawValue),
            "message": .string(message),
            "retryable": .bool(code.retryable),
            "operation": operation.map(Value.string) ?? .null,
        ]
        if !details.isEmpty {
            fields["details"] = .record(details)
        }
        return .record(fields)
    }
}
