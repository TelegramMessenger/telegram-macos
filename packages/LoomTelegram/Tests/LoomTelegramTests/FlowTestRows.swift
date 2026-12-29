import LoomCore

extension LoomRustSession {
    func realizeFixtureRows() {
        func realizeRows(in element: Element) {
            for index in 0..<element.rowCount { _ = realize(element, row: index) }
            element.children.forEach(realizeRows)
        }
        realizeRows(in: root)
    }

    func fixtureElement(_ id: String) -> Element? {
        if root.style.id == id { return root }
        var found: Element?
        root.forEachDescendant { if found == nil && $0.style.id == id { found = $0 } }
        return found
    }
}
