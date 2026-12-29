import LoomCore
import TelegramCore
import TelegramUtils

public enum ChatSendFailure {
    private static let document = ChatPresentationDocument("chat.send-failure")

    public static func spec(code: String?, peer: (isChannel: Bool, compactDisplayTitle: String)?, resend: Bool = false) -> LoomRecord? {
        var facts: [String: Value] = [
            "channel": .bool(peer?.isChannel == true),
            "peer": .string(peer?.compactDisplayTitle ?? ""),
        ]
        if let code {
            facts["code"] = .string(code)
            if let reason = sendMessageReasonForError(code) {
                facts["reason"] = .string("\(reason)")
            }
        }
        return document.record(resend ? "resend" : "classify", facts, slot: "failure")
    }
}
