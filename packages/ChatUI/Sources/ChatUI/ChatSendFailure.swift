import Foundation
import Postbox
import TelegramCore
import TelegramUtils
import Localization

struct ChatSendFailure {
    let text: String
    let offersSpamBot: Bool
    let allowsRetry: Bool

    private static let slowmodeLock = NSLock()
    private static let slowmodeFormatter: DateComponentsFormatter = {
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = [.hour, .minute, .second]
        formatter.unitsStyle = .full
        return formatter
    }()

    init(code: String, peer: Peer?) {
        let reason = sendMessageReasonForError(code)
        self.offersSpamBot = reason == .flood || reason == .publicBan
        let classified = Self.classify(code: code, reason: reason, peer: peer)
        self.text = classified.text
        self.allowsRetry = classified.allowsRetry
    }

    private static func formatSlowmodeWait(_ seconds: Int) -> String {
        slowmodeLock.lock()
        defer { slowmodeLock.unlock() }
        return slowmodeFormatter.string(from: TimeInterval(seconds)) ?? "\(seconds)"
    }

    private static func classify(code: String, reason: PendingMessageFailureReason?, peer: Peer?) -> (text: String, allowsRetry: Bool) {
        switch reason {
        case .flood:
            return (L.chat.sendMessageErrorFlood, true)
        case .publicBan:
            let text = peer?.isChannel == true ? L.chatSend.failureChannelRestricted : L.chat.sendMessageErrorGroupRestricted
            return (text, false)
        case .mediaRestricted:
            let text = code == "CHAT_SEND_PLAIN_FORBIDDEN" ? L.chatSend.failurePlainForbidden : L.chatSend.failureMediaForbidden
            return (text, false)
        case .slowmodeActive:
            if code.hasPrefix("SLOWMODE_WAIT_"), let seconds = Int(code.dropFirst("SLOWMODE_WAIT_".count)), seconds > 0 {
                return (L.chatSend.failureSlowModeWait(formatSlowmodeWait(seconds)), true)
            }
            return (L.chat.sendMessageSlowmodeError, true)
        case .tooMuchScheduled:
            return (L.chat.sendMessageErrorTooMuchScheduled, true)
        case .voiceMessagesForbidden:
            return (L.chat.sendVoicePrivacyError(peer?.compactDisplayTitle ?? ""), true)
        case .sendingTooFast:
            return (L.chat.sendMessageErrorTooFast, true)
        case .nonPremiumMessagesForbidden:
            return (L.chat.sendMessageErrorNonPremiumForbidden(peer?.compactDisplayTitle ?? ""), true)
        case .starsBalanceTooLow:
            return (L.star.listSpendTopupUnavailable, true)
        case nil:
            return classifyServerCode(code, peer: peer)
        }
    }

    private static func classifyServerCode(_ code: String, peer: Peer?) -> (text: String, allowsRetry: Bool) {
        switch code {
        case "CHAT_RESTRICTED", "CHAT_WRITE_FORBIDDEN":
            let text = peer?.isChannel == true ? L.chatSend.failureChannelWriteForbidden : L.chatSend.failureChatWriteForbidden
            return (text, false)
        case "CHANNEL_INVALID", "CHANNEL_PRIVATE":
            return (L.chatSend.failureChatInaccessible, false)
        case "CHAT_ADMIN_REQUIRED":
            return (L.chatSend.failureAdminRequired, false)
        case "CHAT_GUEST_SEND_FORBIDDEN":
            return (L.chatSend.failureGuestSendForbidden, false)
        case "CHAT_FORWARDS_RESTRICTED":
            return (L.chatSend.failureForwardsRestricted, false)
        case "TOPIC_CLOSED":
            return (L.chat.inputTopicClosed, false)
        case "TOPIC_DELETED":
            return (L.chatSend.failureTopicDeleted, false)
        case "MESSAGE_TOO_LONG":
            return (L.chatSend.failureMessageTooLong, false)
        case "ENTITIES_TOO_LONG":
            return (L.chatSend.failureEntitiesTooLong, false)
        case "PREMIUM_ACCOUNT_REQUIRED":
            return (L.chatSend.failurePremiumRequired, false)
        case "USER_IS_BLOCKED":
            return (L.chatSend.failureUserBlocked, false)
        case "internal", "":
            return (L.chatSend.failureGeneric, true)
        default:
            if code.hasPrefix("FILE_REFERENCE_") || code.hasPrefix("FILEREF_INVALID") {
                return (L.chatSend.failureFileReferenceExpired, true)
            }
            return (L.chatSend.failureServerError(code), true)
        }
    }
}
