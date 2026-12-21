import ChatCore
import LoomCore
import Postbox
import TelegramCore
import TelegramUtils

public enum ChatCompactServiceTexts {
    private static let document = ChatPresentationDocument("chat.history.service-texts", bundle: .module)

    public static func storyMention(_ message: Message, isIncoming: Bool, isLoading: Bool) -> String {
        line("storyMention", [
            "name": .string(message.peers[message.id.peerId]?.compactDisplayTitle ?? ""),
            "incoming": .bool(isIncoming),
            "expired": .bool(message.isExpiredStory),
            "loading": .bool(isLoading)
        ]) ?? ""
    }

    public static func lifetime(_ message: Message, accountPeerId: PeerId) -> String? {
        var facts: [String: Value] = [:]
        if let expired = message.media.first as? TelegramMediaExpiredContent {
            switch expired.data {
            case .image: facts["expired"] = .string("image")
            case .file: facts["expired"] = .string("file")
            case .voiceMessage: facts["expired"] = .string("voiceMessage")
            case .videoMessage: facts["expired"] = .string("videoMessage")
            }
        } else if let author = message.author {
            facts["author"] = .string(author.displayTitle)
            facts["authorIsYou"] = .bool(author.id == accountPeerId)
            facts["photo"] = .bool(message.anyMedia is TelegramMediaImage)
        }
        return line("lifetime", facts)
    }

    private static func line(_ handler: String, _ facts: [String: Value]) -> String? {
        document.value(handler, [.record(LoomRecord(facts))], slot: "line")?.asString
    }
}
