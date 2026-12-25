import XCTest
@testable import AssistantRules

struct ShelfChat: AssistantListedChat, Equatable {
    enum Kind { case general, ordinary, temporary, agent, group(Int) }
    enum Content { case nothing, report, words }

    var id: Int32
    var kind = Kind.ordinary
    var project: String?
    var created: Int32
    var updated: Int32
    var unread = 0
    var content = Content.nothing

    var group: Int? { if case let .group(id) = kind { return id } else { return nil } }
    var isMain: Bool { if case .general = kind { return true } else { return false } }
    var isDisposable: Bool { if case .ordinary = kind { return true } else { return false } }
    var isTemporary: Bool { if case .temporary = kind { return true } else { return false } }
    func chatKey(account: Int64) -> String { isMain ? "\(account)" : "\(account)-\(id)" + (isTemporary ? "-\(created)" : "") }
    static func isTemporary(chatKey: String) -> Bool { chatKey.split(separator: "-").count == 3 }

    static func == (one: ShelfChat, other: ShelfChat) -> Bool { one.id == other.id && one.created == other.created }
}

struct ChatShelf {
    private(set) var chats = [ShelfChat(id: 0, kind: .general, created: 1, updated: 1)]
    private(set) var current: Int32 = 0
    private var clock: Int32 = 1
    private var shown: [AssistantPlace: Int32] = [:]

    var ids: [Int32] { chats.map(\.id) }
    var window: Int32? { shown[.window] }
    var panel: Int32? { shown[.panel] }

    var list: AssistantChatList<ShelfChat> {
        AssistantChatList(chats, current: current, places: { id in Set(shown.filter { $0.value == id }.keys) },
                          isBlank: { id in chats.first { $0.id == id }?.content != .words }, isEmpty: { id in chats.first { $0.id == id }?.content == .nothing })
    }

    @discardableResult
    mutating func add(_ kind: ShelfChat.Kind = .ordinary, project: String? = nil, content: ShelfChat.Content = .nothing, unread: Int = 0) -> Int32 {
        clock += 1
        let id = (ids.max() ?? 0) + 1
        chats.append(ShelfChat(id: id, kind: kind, project: project, created: clock, updated: clock, unread: unread, content: content))
        return id
    }

    mutating func change(_ id: Int32, _ change: (inout ShelfChat) -> Void) {
        chats.firstIndex { $0.id == id }.map { change(&chats[$0]) }
    }

    mutating func select(_ id: Int32) {
        current = id
        apply(list.leftTemporary())
    }

    mutating func show(_ id: Int32?, in place: AssistantPlace) {
        shown[place] = id
    }

    mutating func open(_ id: Int32) {
        current = id
        apply(list.leftTemporary(in: .window))
        show(id, in: .window)
    }

    mutating func newChat(project: String? = nil, in place: AssistantPlace, shared: Bool = true) {
        let id = apply(list.fresh(project: project, in: place, shared: shared))
        if place == .window, let id { open(id) } else { show(id, in: place) }
    }

    mutating func newTemporaryChat(in place: AssistantPlace) {
        apply(list.leftTemporary(in: place, replacesCurrent: true))
        select(add(.temporary))
        show(current, in: place)
    }

    mutating func delete(_ id: Int32) -> Set<AssistantPlace> {
        defer { apply([.remove(id)]) }
        return list.emptied(byRemoving: id)
    }

    @discardableResult
    mutating func apply(_ edits: [AssistantChatEdit]) -> Int32? {
        var opened: Int32?
        for edit in edits {
            switch edit {
            case let .remove(id):
                chats.removeAll { $0.id == id }
                if current == id { current = 0 }
            case let .startOver(id):
                change(id) { $0.content = .nothing }
                opened = id
            case let .create(project):
                select(add(project: project))
                opened = current
            }
        }
        return opened
    }
}
