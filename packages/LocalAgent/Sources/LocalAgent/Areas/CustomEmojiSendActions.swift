import Foundation
import Localization
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentCustomEmoji: Equatable {
    public let fileId: Int64
    public let alt: String
    public let premium: Bool

    public init(fileId: Int64, alt: String, premium: Bool = false) {
        self.fileId = fileId
        self.alt = alt
        self.premium = premium
    }
}

public protocol LocalAgentCustomEmojiEnvironment: AnyObject {
    func customEmojiSet(_ name: String) -> Result<[LocalAgentCustomEmoji], LocalAgentActionError>
    func canSendPremiumEmoji(in chat: LocalAgentChat) -> Bool
    func sendCustomEmoji(_ chat: LocalAgentChat, set: String, text: String, emoji: [LocalAgentCustomEmoji]) -> Bool
}

public extension LocalAgentCustomEmojiEnvironment {
    func customEmojiSet(_ name: String) -> Result<[LocalAgentCustomEmoji], LocalAgentActionError> {
        return .failure(.failed(L10n.customEmojiSendActionsSendUnavailable))
    }

    func canSendPremiumEmoji(in chat: LocalAgentChat) -> Bool {
        return false
    }

    func sendCustomEmoji(_ chat: LocalAgentChat, set: String, text: String, emoji: [LocalAgentCustomEmoji]) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    static func emojiSetName(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        for prefix in ["https://t.me/addemoji/", "http://t.me/addemoji/", "t.me/addemoji/", "tg://addemoji?set="] where trimmed.lowercased().hasPrefix(prefix) {
            return String(trimmed.dropFirst(prefix.count)).components(separatedBy: CharacterSet(charactersIn: "?/#")).first ?? ""
        }
        return trimmed
    }

    static func pickCustomEmoji(_ wanted: String, from set: [LocalAgentCustomEmoji]) -> (picked: [LocalAgentCustomEmoji], missing: String?) {
        var picked: [LocalAgentCustomEmoji] = []
        for character in wanted where !character.isWhitespace {
            let key = String(character)
            guard let match = set.first(where: { LocalAgentActionDispatcher.sameEmoji($0.alt, key) }) else {
                return (picked, key)
            }
            picked.append(match)
        }
        return (picked, nil)
    }

    func performCustomEmojiSend(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "send_custom_emoji" else {
            return nil
        }
        guard let setReference = LocalAgentActionDispatcher.string(params["set"]), !LocalAgentActionDispatcher.emojiSetName(setReference).isEmpty else {
            return .failure(.invalid("set is a custom emoji set's short name or its t.me/addemoji/… link"))
        }
        guard let wanted = LocalAgentActionDispatcher.string(params["emoji"])?.trimmingCharacters(in: .whitespaces), !wanted.isEmpty, wanted.count <= 50 else {
            return .failure(.invalid("emoji is up to 50 emoji to send from the set, e.g. 👍🔥"))
        }
        let text = LocalAgentActionDispatcher.string(params["text"])?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let name = LocalAgentActionDispatcher.emojiSetName(setReference)
        return chat(params, permissions: permissions).flatMap { chat -> Result<Any, LocalAgentActionError> in
            return self.environment.customEmojiSet(name).flatMap { set -> Result<Any, LocalAgentActionError> in
                let choice = LocalAgentActionDispatcher.pickCustomEmoji(wanted, from: set)
                if let missing = choice.missing {
                    return .failure(.invalid("\(name) has no \(missing); its emoji are \(set.map(\.alt).prefix(60).joined())"))
                }
                let picked = choice.picked
                if picked.contains(where: \.premium) && !self.environment.canSendPremiumEmoji(in: chat) {
                    return .failure(.failed(L10n.customEmojiSendActionsPremiumRequired(name)))
                }
                let preview = (text.isEmpty ? "" : text + " ") + picked.map(\.alt).joined()
                return self.confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.customEmojiSendActionsSendCustomEmoji, text: L10n.customEmojiSendActionsSendConfirmation(preview, chat.title, name), actionTitle: L10n.customEmojiSendActionsSend)).flatMap { () -> Result<Any, LocalAgentActionError> in
                    guard self.environment.sendCustomEmoji(chat, set: name, text: text, emoji: picked) else {
                        return .failure(.failed(L10n.customEmojiSendActionsSendFailed))
                    }
                    return .success(["sent": preview, "chat": chat.json, "emoji": picked.count])
                }
            }
        }
    }
}

extension TelegramAgentEnvironment {
    private func loadedEmojiPack(_ name: String) -> LoadedStickerPack? {
        let loaded = context.engine.stickers.loadedStickerPack(reference: .name(name), forceActualized: false) |> filter { pack in
            if case .fetching = pack {
                return false
            }
            return true
        }
        return wait(loaded |> take(1), timeout: 20)
    }

    private static func customEmojiAlt(_ file: TelegramMediaFile) -> String? {
        for attribute in file.attributes {
            if case let .CustomEmoji(_, _, alt, _) = attribute {
                return alt
            }
        }
        return nil
    }

    func customEmojiSet(_ name: String) -> Result<[LocalAgentCustomEmoji], LocalAgentActionError> {
        guard let pack = loadedEmojiPack(name) else {
            return .failure(.failed(L10n.customEmojiSendActionsSetLoadFailed))
        }
        guard case let .result(_, items, _) = pack, !items.isEmpty else {
            return .failure(.invalid("there is no emoji set called \(name)"))
        }
        let emoji = items.compactMap { item -> LocalAgentCustomEmoji? in
            let file = item.file._parse()
            return TelegramAgentEnvironment.customEmojiAlt(file).map { LocalAgentCustomEmoji(fileId: file.fileId.id, alt: $0, premium: file.isPremiumEmoji) }
        }
        guard !emoji.isEmpty else {
            return .failure(.invalid("\(name) is a sticker set; send_sticker sends stickers"))
        }
        return .success(emoji)
    }

    func canSendPremiumEmoji(in chat: LocalAgentChat) -> Bool {
        return context.isPremium || chat.kind == .saved
    }

    func sendCustomEmoji(_ chat: LocalAgentChat, set: String, text: String, emoji: [LocalAgentCustomEmoji]) -> Bool {
        guard let peerId = peerId(chat), case let .result(info, items, _)? = loadedEmojiPack(set) else {
            return false
        }
        let files = Dictionary(items.map { item -> (Int64, TelegramMediaFile) in
            let file = item.file._parse()
            return (file.fileId.id, file)
        }, uniquingKeysWith: { first, _ in first })
        let reference = StickerPackReference.id(id: info.id.id, accessHash: info.accessHash)
        var message = text.isEmpty ? "" : text + " "
        var entities: [MessageTextEntity] = []
        var inlineStickers: [MediaId: Media] = [:]
        for item in emoji {
            let start = message.utf16.count
            message += item.alt
            entities.append(MessageTextEntity(range: start ..< message.utf16.count, type: .CustomEmoji(stickerPack: reference, fileId: item.fileId)))
            if let file = files[item.fileId] {
                inlineStickers[file.fileId] = file
            }
        }
        let enqueue: EnqueueMessage = .message(text: message, attributes: [TextEntitiesMessageAttribute(entities: entities)], inlineStickers: inlineStickers, mediaReference: nil, threadId: nil, replyToMessageId: nil, replyToStoryId: nil, localGroupingKey: nil, correlationId: nil, bubbleUpEmojiOrStickersets: [])
        return !(wait(enqueueMessages(account: context.account, peerId: peerId, messages: [enqueue])) ?? []).compactMap { $0 }.isEmpty
    }
}
