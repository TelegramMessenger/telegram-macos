@inline(__always)
func selectedMessagesWithAlbums<Message, Id: Hashable, GroupId: Hashable>(from messages: [Message], ids: [Id], includeAlbums: Bool, id: (Message) -> Id, groupId: (Message) -> GroupId?) -> [Message] {
    guard !ids.isEmpty else { return [] }
    let selectedIds = Set(ids)
    var result = messages.filter { selectedIds.contains(id($0)) }
    guard includeAlbums else { return result }
    var groupIndices: [GroupId: Int] = [:]
    var additionalGroups: [[Message]] = []
    for message in result {
        if let group = groupId(message), groupIndices[group] == nil {
            groupIndices[group] = additionalGroups.count
            additionalGroups.append([])
        }
    }
    guard !additionalGroups.isEmpty else { return result }
    for message in messages {
        if let group = groupId(message), let index = groupIndices[group], !selectedIds.contains(id(message)) {
            additionalGroups[index].append(message)
        }
    }
    for additional in additionalGroups { result.append(contentsOf: additional) }
    return result
}
