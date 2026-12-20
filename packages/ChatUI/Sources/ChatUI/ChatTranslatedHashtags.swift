import Cocoa
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramUtils
import TGUIKit

enum ChatTranslatedHashtags {
    static func targets(message: Message?, text: String, entities: [MessageTextEntity]) -> [String: [String]] {
        guard let message, text != message.text, let original = message.textEntitiesAttribute,
              message.attributes.contains(where: { attribute in
                  guard let translation = attribute as? TranslationMessageAttribute else { return false }
                  return translation.text == text && translation.entities == entities
              }) else { return [:] }
        return match(original: hashtags(message.text, original.entities), translated: hashtags(text, entities))
    }

    private static func hashtags(_ text: String, _ entities: [MessageTextEntity]) -> [String] {
        let spoilers = entities.filter { $0.type == .Spoiler }
        var tags: [String] = []
        for entity in entities where entity.type == .Hashtag {
            guard entity.range.lowerBound >= 0, entity.range.upperBound <= text.utf16.count,
                  let range = Range(NSRange(entity.range), in: text) else { return [] }
            guard text[range].first == "#" else { continue }
            guard !spoilers.contains(where: { $0.range.overlaps(entity.range) }) else { return [] }
            tags.append(String(text[range]))
        }
        return tags
    }

    static func match(original: [String], translated: [String]) -> [String: [String]] {
        guard !original.isEmpty, !translated.isEmpty else { return [:] }
        let source = Dictionary(grouping: original, by: { $0 })
        let labels = Dictionary(grouping: translated, by: { $0 })
        var seen = Set<String>()
        let candidates = original.filter { tag in
            source[tag]?.count != labels[tag]?.count && seen.insert(tag).inserted
        }
        let unresolved = labels.filter { source[$0.key]?.count != $0.value.count }
        guard !candidates.isEmpty, candidates.count > 1 || unresolved.count == 1 else { return [:] }
        return unresolved.mapValues { _ in candidates }
    }

    static func copyTargets(in text: NSAttributedString, range: NSRange, message: Message, entry: ChatHistoryEntry) -> [String]? {
        guard range.length > 0, range.location >= 0, range.location < text.length,
              let replacement = ChatCompactTextEntry.replacementText(message, entry: entry) else { return nil }
        var effective = NSRange()
        guard let link = text.attribute(.link, at: range.location, longestEffectiveRange: &effective, in: text.range),
              range == effective else { return nil }
        let label = text.attributedSubstring(from: range).string
        guard case .hashtag = LinkHooks.shared.globalLinkExecutor().makeLinkType((link, label)) else { return nil }
        return targets(message: message, text: replacement.text, entities: replacement.entities)[label]
    }

    static func menu(_ tags: [String], action: @escaping (String) -> Void) -> ContextMenu {
        let menu = ContextMenu()
        for tag in tags {
            menu.addItem(ContextMenuItem(tag, handler: { action(tag) }, removeTail: false))
        }
        return menu
    }

    static func link(_ label: String, targets: [String]?, action: @escaping (String) -> Void) -> Any {
        guard let targets, targets.count > 1 else {
            return ChatHistoryLink.hashtag(targets?.first ?? label, action)
        }
        return ChatHistoryLink.hashtag(label) { _ in
            guard let view = NSApp.keyWindow?.contentView,
                  let event = ChatInputSendModel.menuEvent(nil, anchor: view, atPointer: NSApp.currentEvent?.type == .leftMouseUp) else { return }
            AppMenu.show(menu: menu(targets, action: action), event: event, for: view)
        }
    }
}
