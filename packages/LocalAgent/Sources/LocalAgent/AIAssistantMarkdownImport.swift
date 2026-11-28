import Foundation
import DocumentXPC
import Postbox
import TelegramCore
import SwiftSignalKit

extension AIAssistantMarkdown {
    public static func filteredDisplay(_ value: DocumentInlineMarkdown) -> DocumentInlineMarkdown {
        let entities = value.entities.filter { entity in
            guard case let .TextUrl(url) = entity.type else { return true }
            guard LocalAgentActionDispatcher.blockedAppLink(url) == nil else { return false }
            return !url.lowercased().hasPrefix("tg:") || LocalAgentActionDispatcher.appLinkProblem(url) == nil
        }
        return DocumentInlineMarkdown(text: value.text, entities: entities, wantsPage: value.wantsPage)
    }

    public static func importText(_ text: String) -> Signal<(text: String, entities: [MessageTextEntity])?, NoError> {
        if text.isEmpty { return .single(("", [])) }
        return Signal { subscriber in
            let request = DocumentClient.fast.importInlineMarkdown(data: Data(text.utf8), display: false) { value in
                let result = value.map { value -> (text: String, entities: [MessageTextEntity]) in
                    let entities = value.entities.map { entity -> MessageTextEntity in
                        let type: MessageTextEntityType
                        switch entity.type {
                        case .Bold: type = .Bold
                        case .Italic: type = .Italic
                        case .Code: type = .Code
                        case .Strikethrough: type = .Strikethrough
                        case .Spoiler: type = .Spoiler
                        case let .Pre(language): type = .Pre(language: language)
                        case let .BlockQuote(collapsed): type = .BlockQuote(isCollapsed: collapsed)
                        case let .TextUrl(url):
                            if url.hasPrefix("tg://user?id="), let id = Int64(url.dropFirst(13)), id > 0, id < 1 << 56 {
                                type = .TextMention(peerId: PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(id)))
                            } else { type = .TextUrl(url: url) }
                        }
                        return MessageTextEntity(range: entity.range, type: type)
                    }
                    return (value.text, entities)
                }
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return ActionDisposable { request.cancel() }
        }
    }
}

extension TelegramAgentEnvironment {
    func importMarkdown(_ text: String) -> (text: String, entities: [MessageTextEntity])? {
        guard !Thread.isMainThread else { return nil }
        return wait(AIAssistantMarkdown.importText(text), timeout: 15) ?? nil
    }
}
