import Postbox
import TelegramCore
import TelegramUtils

public enum BusinessChatPicker {
    private static let categories: [(name: String, filter: ChatListFilterPeerCategories)] = [("existingChats", .existingChats), ("newChats", .newChats), ("contacts", .contacts), ("nonContacts", .nonContacts)]
    public static let names = Dictionary(uniqueKeysWithValues: categories.map { (TelegramFilterCategory(category: $0.filter).id, $0.name) })

    public static func category(_ name: String) -> (peer: Peer, title: String)? {
        categories.first { $0.name == name }.map { TelegramFilterCategory(category: $0.filter) }.map { ($0, $0.displayTitle ?? "") }
    }
}
