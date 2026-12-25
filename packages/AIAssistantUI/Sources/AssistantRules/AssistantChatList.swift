package protocol AssistantListedChat {
    var id: Int32 { get }
    var project: String? { get }
    var created: Int32 { get }
    var updated: Int32 { get }
    var unread: Int { get }
    var group: Int? { get }
    var isMain: Bool { get }
    var isDisposable: Bool { get }
    var isTemporary: Bool { get }
    func chatKey(account: Int64) -> String
    static func isTemporary(chatKey: String) -> Bool
}

package enum AssistantPlace: Hashable {
    case window
    case panel
    case editor(Int32)

    package static func places(of chat: Int32, viewers: Int, isInEditor: Bool, isInPanel: Bool, belongsToPanel: Bool) -> Set<AssistantPlace> {
        var places: Set<AssistantPlace> = isInEditor ? [.editor(chat)] : []
        if isInPanel { places.insert(.panel) }
        let isLeavingPanel = belongsToPanel && !isInPanel
        if viewers > places.count + (isLeavingPanel ? 1 : 0) { places.insert(.window) }
        return places
    }
}

package enum AssistantChatEdit: Equatable {
    case remove(Int32)
    case startOver(Int32)
    case create(project: String?)
}

package struct AssistantChatList<Chat: AssistantListedChat> {
    private let chats: [Chat]
    private let current: Int32
    private let places: (Int32) -> Set<AssistantPlace>
    private let isBlank: (Int32) -> Bool
    private let isEmpty: (Int32) -> Bool

    package init(_ chats: [Chat], current: Int32, places: @escaping (Int32) -> Set<AssistantPlace>, isBlank: @escaping (Int32) -> Bool, isEmpty: @escaping (Int32) -> Bool) {
        self.chats = chats
        self.current = current
        self.places = places
        self.isBlank = isBlank
        self.isEmpty = isEmpty
    }

    private var unused: [Chat] {
        chats.filter { $0.isDisposable && $0.unread == 0 && isBlank($0.id) }.sorted { $0.updated > $1.updated }
    }

    private func isShown(_ chat: Chat, besides place: AssistantPlace?) -> Bool {
        places(chat.id).contains { $0 != place }
    }

    private func canBeShared(_ chat: Chat) -> Bool {
        isEmpty(chat.id) && places(chat.id).isSubset(of: [.window, .panel])
    }

    package func fresh(project: String?, in place: AssistantPlace?, shared: Bool = true) -> [AssistantChatEdit] {
        let empty = unused
        let reused = empty.first { $0.project == project && (!isShown($0, besides: place) || shared && canBeShared($0)) }
        let left = empty.filter { $0.id != reused?.id && !isShown($0, besides: place) }
        return left.map { .remove($0.id) } + [reused.map { .startOver($0.id) } ?? .create(project: project)]
    }

    package func spare() -> [AssistantChatEdit] {
        let empty = unused.filter { $0.id != current && !isShown($0, besides: nil) }
        guard !empty.isEmpty else { return [] }
        let open = chats.first { $0.id == current && $0.isDisposable && isEmpty($0.id) }
        var kept: Set<String?> = open.map { [$0.project] } ?? []
        return empty.filter { !kept.insert($0.project).inserted }.map { .remove($0.id) }
    }

    package func leftTemporary(in place: AssistantPlace? = nil, replacesCurrent: Bool = false) -> [AssistantChatEdit] {
        chats.filter { $0.isTemporary && (replacesCurrent || $0.id != current) && !isShown($0, besides: place) }.map { .remove($0.id) }
    }

    package func emptied(byRemoving id: Int32) -> Set<AssistantPlace> {
        let places = places(id)
        return id == current && !places.contains(.panel) ? places.union([.window]) : places
    }

    package func same(as chat: Chat) -> Chat? {
        chats.first { $0.id == chat.id && $0.created == chat.created }
    }

    package func receiver(of key: String, account: Int64, isProgress: Bool = false) -> Int32? {
        if let chat = chats.first(where: { $0.chatKey(account: account) == key }) { return chat.id }
        return isProgress && Chat.isTemporary(chatKey: key) ? nil : chats.first { $0.isMain }?.id
    }
}
