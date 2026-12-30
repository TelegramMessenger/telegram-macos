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
        find(self, id)
    }
}
