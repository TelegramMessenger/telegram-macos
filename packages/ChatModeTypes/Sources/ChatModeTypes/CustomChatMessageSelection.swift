public func customChatMessages<Item, ID: Hashable, Group: Hashable>(_ messages: [Item], ids: [ID], album: Bool,
                                                                  id: KeyPath<Item, ID>, grouping: KeyPath<Item, Group?>) -> [Item] {
    var selected = messages.filter { ids.contains($0[keyPath: id]) }
    guard album else { return selected }
    let groups = Set(selected.compactMap { $0[keyPath: grouping] })
    let selectedIds = Set(selected.map { $0[keyPath: id] })
    selected.append(contentsOf: messages.filter { item in
        guard let group = item[keyPath: grouping] else { return false }
        return groups.contains(group) && !selectedIds.contains(item[keyPath: id])
    })
    return selected
}
