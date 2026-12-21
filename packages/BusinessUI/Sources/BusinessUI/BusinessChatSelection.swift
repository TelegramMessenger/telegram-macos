import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils

public enum BusinessChatPicker {
    private static let categories: [(name: String, filter: ChatListFilterPeerCategories, picker: BusinessChatCategory)] = [
        ("existingChats", .existingChats, .existingChats),
        ("newChats", .newChats, .newChats),
        ("contacts", .contacts, .contacts),
        ("nonContacts", .nonContacts, .nonContacts),
    ]

    public static func category(_ name: String) -> (peer: Peer, title: String)? {
        guard let entry = categories.first(where: { $0.name == name }) else { return nil }
        let peer = TelegramFilterCategory(category: entry.filter)
        return (peer, peer.displayTitle ?? "")
    }

    public struct Options {
        public let categories: [String]
        public let selected: [String]
        public let limit: Int
        public let categoriesTitle: String
        public let chatsTitle: String
        public let limitText: String

        public init(categories: [String], selected: [String], limit: Int, categoriesTitle: String, chatsTitle: String, limitText: String) {
            self.categories = categories
            self.selected = selected
            self.limit = limit
            self.categoriesTitle = categoriesTitle
            self.chatsTitle = chatsTitle
            self.limitText = limitText
        }
    }

    public static func pick(context: any AccountContextProtocol, options: Options, onPicked: @escaping ([String]) -> Void) {
        let names = Dictionary(uniqueKeysWithValues: categories.map { (TelegramFilterCategory(category: $0.filter).id, $0.name) })
        let selected = Set(options.selected.compactMap { id in
            categories.first(where: { $0.name == id }).map { TelegramFilterCategory(category: $0.filter).id } ?? Int64(id).map(PeerId.init)
        })
        let offered = options.categories.compactMap { name in categories.first(where: { $0.name == name })?.picker }
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)) |> deliverOnMainQueue).startStandalone(next: { list in
            AppActions.perform(.businessSelectChats, context, BusinessSelectChatsRequest(
                categories: offered,
                categoriesTopSeparator: options.categoriesTitle,
                categoriesBottomSeparator: options.chatsTitle,
                selected: selected,
                contacts: Set(list.peers.map(\.id)),
                limit: options.limit,
                limitReachedText: options.limitText,
                excludePeerIds: [context.peerId],
                callback: { picked in
                    onPicked(picked.map { names[$0] ?? String($0.toInt64()) })
                    return .complete()
                }
            ))
        })
    }
}
