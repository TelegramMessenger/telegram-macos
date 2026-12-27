import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import ChatModeTypes
import InputDataUI
import InputView

public enum BusinessChatPicker {
    private static let categories: [(name: String, filter: ChatListFilterPeerCategories)] = [
        ("existingChats", .existingChats),
        ("newChats", .newChats),
        ("contacts", .contacts),
        ("nonContacts", .nonContacts),
    ]

    public static func category(_ name: String) -> (peer: Peer, title: String)? {
        guard let entry = categories.first(where: { $0.name == name }) else { return nil }
        let peer = TelegramFilterCategory(category: entry.filter)
        return (peer, peer.displayTitle ?? "")
    }

    public static func pick(context: any AccountContextProtocol, categories offeredCategories: [String], selected: [String], limit: Int, categoriesTitle: String, chatsTitle: String, limitText: String, onPicked: @escaping ([String]) -> Void) {
        let names = Dictionary(uniqueKeysWithValues: categories.map { (TelegramFilterCategory(category: $0.filter).id, $0.name) })
        let selected = Set(selected.compactMap { id in
            categories.first(where: { $0.name == id }).map { TelegramFilterCategory(category: $0.filter).id } ?? Int64(id).map(PeerId.init)
        })
        let offered = offeredCategories.compactMap { name in category(name).map { ShareAdditionItem(peer: $0.peer, status: "") } }
        let additional = offered.isEmpty ? nil : ShareAdditionItems(items: offered, topSeparator: categoriesTitle, bottomSeparator: chatsTitle)
        _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Contacts.List(includePresences: false)) |> deliverOnMainQueue).startStandalone(next: { list in
            let share = BusinessChats(context, selected: selected, contacts: Set(list.peers.map(\.id)), additional: additional, limit: limit, limitText: limitText) { picked in
                onPicked(picked.map { names[$0] ?? String($0.toInt64()) })
            }
            LoomScreens.present("share.modal", context: context, native: ["share": share])
        })
    }
}

private final class BusinessChats: ShareObject {
    private let callback: ([PeerId]) -> Void
    private let limitText: String
    private let contacts: Set<PeerId>

    init(_ context: any AccountContextProtocol, selected: Set<PeerId>, contacts: Set<PeerId>, additional: ShareAdditionItems?, limit: Int, limitText: String, callback: @escaping ([PeerId]) -> Void) {
        (self.callback, self.contacts, self.limitText) = (callback, contacts, limitText)
        super.init(context, excludePeerIds: [context.peerId], defaultSelectedIds: selected, additionTopItems: additional, limit: limit)
    }

    override var selectTopics: Bool { false }
    override var hasFolders: Bool { false }
    override var hasCaptionView: Bool { false }
    override var blockCaptionView: Bool { true }
    override var showsPresence: Bool { false }
    override var alwaysEnableDone: Bool { true }
    override var searchPlaceholderKey: String { "ChatList.Add.Placeholder" }
    override var interactionOk: String { L.chatList.filterAddDone }

    override func statusString(_ peer: Peer, presence: PeerStatusStringResult?, autoDeletion: Int32?) -> String? {
        if peer.id.namespace._internalGetInt32Value() == ChatListFilterPeerCategories.Namespace { return nil }
        return contacts.contains(peer.id) ? L.business.messageContact : L.business.messageNonContact
    }
    override func perform(to peerIds: [PeerId], threadId: Int64?, comment: ChatTextInputState? = nil, sendPaidMessageStars: [PeerId: StarsAmount] = [:]) -> Signal<Never, String> {
        callback(peerIds)
        return .complete()
    }
    override func limitReached() { LoomAppUI.info(limitText, for: context.window) }
    override func possibilityPerformTo(_ peer: Peer) -> Bool {
        !(peer is TelegramSecretChat) && !excludePeerIds.contains(peer.id) && peer.isUser && !peer.isBot
    }
}
