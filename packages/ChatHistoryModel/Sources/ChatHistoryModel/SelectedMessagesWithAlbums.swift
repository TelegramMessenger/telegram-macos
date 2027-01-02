import FoundationUtils

@inline(__always)
func selectedMessagesWithAlbums<Message, Id: Hashable, GroupId: Hashable>(from messages: [Message], ids: [Id], includeAlbums: Bool, id: (Message) -> Id, groupId: (Message) -> GroupId?) -> [Message] {
    let selected = Set(ids), result = messages.filter { selected.contains(id($0)) }
    guard includeAlbums else { return result }
    let others = Dictionary(grouping: messages.filter { !selected.contains(id($0)) }, by: groupId)
    return result + result.compactMap(groupId).uniqueElements.flatMap { others[$0] ?? [] }
}
