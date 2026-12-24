public enum InAppPage: Equatable {
    case chats, search, contacts, addContact, newGroup, newChannel

    public init?(path: String) {
        let parts = path.split(separator: "/")
        let section = parts.dropFirst().first
        switch parts.first {
        case "chats": self = section == "search" ? .search : .chats
        case "contacts": self = section == "new" ? .addContact : .contacts
        case "new": self = section == "group" ? .newGroup : section == "channel" ? .newChannel : .contacts
        default: return nil
        }
    }
}
