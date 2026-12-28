package struct StoryViewerLists<List> {
    package let everyone: List
    private var contacts: List?

    package init(_ everyone: List) { self.everyone = everyone }

    package mutating func open(contacts onlyContacts: Bool, searching: Bool, make: (List?) -> List) -> List {
        let list = make(onlyContacts && searching ? contacts : everyone)
        if onlyContacts && !searching { contacts = list }
        return list
    }
}
