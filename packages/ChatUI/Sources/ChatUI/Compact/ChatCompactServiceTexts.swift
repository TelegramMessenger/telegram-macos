import ChatCore
import LoomCore
import TelegramCore
import TelegramUtils

enum ChatCompactServiceTexts {
    private static let document = ChatPresentationDocument("chat.history.service-texts", bundle: .module)

    static func storyMention(_ source: EngineMessage, isIncoming: Bool, isLoading: Bool) -> String {
        line("storyMention", [
            "name": .string(source.peers[source.id.peerId]?.compactDisplayTitle ?? ""),
            "incoming": .bool(isIncoming),
            "expired": .bool(source._asMessage().isExpiredStory),
            "loading": .bool(isLoading)
        ]) ?? ""
    }

    static func lifetime(_ source: EngineMessage, accountPeerId: EnginePeer.Id) -> String? {
        var facts: [String: Value] = [:]
        if let expired = source.media.first as? TelegramMediaExpiredContent {
            switch expired.data {
            case .image: facts["expired"] = .string("image")
            case .file: facts["expired"] = .string("file")
            case .voiceMessage: facts["expired"] = .string("voiceMessage")
            case .videoMessage: facts["expired"] = .string("videoMessage")
            }
        } else if let author = source._asMessage().author {
            facts["author"] = .string(author.displayTitle)
            facts["authorIsYou"] = .bool(author.id == accountPeerId)
            facts["photo"] = .bool(source._asMessage().anyMedia is TelegramMediaImage)
        }
        return line("lifetime", facts)
    }

    private static func line(_ handler: String, _ facts: [String: Value]) -> String? {
        document.value(handler, [.record(LoomRecord(facts))], slot: "line")?.asString
    }
}
