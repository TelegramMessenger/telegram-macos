import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public protocol LocalAgentStickerOrderEnvironment: AnyObject {
    func stickerSetOrder(emoji: Bool) -> [(name: String, title: String)]?
    func reorderStickerSets(_ names: [String], emoji: Bool) -> Bool
}

public extension LocalAgentStickerOrderEnvironment {
    func stickerSetOrder(emoji: Bool) -> [(name: String, title: String)]? {
        return nil
    }

    func reorderStickerSets(_ names: [String], emoji: Bool) -> Bool {
        return false
    }
}

extension LocalAgentActionDispatcher {
    func performStickerOrder(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        guard action == "reorder_sticker_sets" else {
            return nil
        }
        let emoji = params["emoji"] as? Bool ?? false
        let kind = emoji ? L10n.stickerOrderActionsEmojiSets : L10n.stickerOrderActionsStickerSets
        guard let references = params["order"] as? [Any], !references.isEmpty else {
            return .failure(.invalid("order is required: short names or titles of installed \(kind), first one goes on top"))
        }
        guard let sets = environment.stickerSetOrder(emoji: emoji) else {
            return .failure(.failed(L10n.stickerOrderActionsLoadFailed(kind)))
        }
        var picked: [String] = []
        for reference in references {
            guard let text = LocalAgentActionDispatcher.string(reference) else {
                return .failure(.invalid("order holds short names or titles"))
            }
            let needle = text.replacingOccurrences(of: "https://t.me/addstickers/", with: "").replacingOccurrences(of: "https://t.me/addemoji/", with: "")
            guard let match = sets.first(where: { $0.name.caseInsensitiveCompare(needle) == .orderedSame }) ?? sets.first(where: { $0.title.caseInsensitiveCompare(needle) == .orderedSame }) ?? sets.first(where: { $0.title.localizedCaseInsensitiveContains(needle) }) else {
                return .failure(.invalid(L10n.stickerOrderActionsNoMatchingSets(kind, text, sets.prefix(30).map { $0.name }.joined(separator: ", "))))
            }
            if !picked.contains(match.name) {
                picked.append(match.name)
            }
        }
        let order = picked + sets.map { $0.name }.filter { !picked.contains($0) }
        let listed = order.compactMap { name in sets.first { $0.name == name } }.map { ["name": $0.name, "title": $0.title] }
        guard order != sets.map({ $0.name }) else {
            return .success(["sets": listed, "note": "They are already in this order."])
        }
        let titles = picked.compactMap { name in sets.first { $0.name == name }?.title }.map { "“\($0)”" }.joined(separator: ", ")
        return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.stickerOrderActionsReorderTitle(kind), text: L10n.stickerOrderActionsReorderConfirmation(titles, kind), actionTitle: L10n.stickerOrderActionsReorder)).flatMap { () -> Result<Any, LocalAgentActionError> in
            self.environment.reorderStickerSets(order, emoji: emoji) ? .success(["sets": listed]) : .failure(.failed(L10n.stickerOrderActionsReorderFailed(kind)))
        }
    }
}

extension TelegramAgentEnvironment {
    private static func stickerNamespace(emoji: Bool) -> ItemCollectionId.Namespace {
        return emoji ? Namespaces.ItemCollection.CloudEmojiPacks : Namespaces.ItemCollection.CloudStickerPacks
    }

    private func installedSets(emoji: Bool) -> [(id: ItemCollectionId, info: StickerPackCollectionInfo)]? {
        let namespace = TelegramAgentEnvironment.stickerNamespace(emoji: emoji)
        return wait(context.account.postbox.transaction { transaction -> [(id: ItemCollectionId, info: StickerPackCollectionInfo)] in
            transaction.getItemCollectionsInfos(namespace: namespace).compactMap { id, info in
                (info as? StickerPackCollectionInfo).map { (id, $0) }
            }
        })
    }

    func stickerSetOrder(emoji: Bool) -> [(name: String, title: String)]? {
        return installedSets(emoji: emoji)?.map { ($0.info.shortName, $0.info.title) }
    }

    func reorderStickerSets(_ names: [String], emoji: Bool) -> Bool {
        guard let sets = installedSets(emoji: emoji) else {
            return false
        }
        let ids = names.compactMap { name in sets.first { $0.info.shortName == name }?.id }
        guard ids.count == sets.count else {
            return false
        }
        return finish(context.engine.stickers.reorderStickerPacks(namespace: TelegramAgentEnvironment.stickerNamespace(emoji: emoji), itemIds: ids), timeout: 20) != nil
    }
}
