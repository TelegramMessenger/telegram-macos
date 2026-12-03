import LoomCore

extension LoomRuntime {
    func realizeFixtureRows() {
        func realizeRows(in element: Element) {
            if element.isLazy {
                for index in 0..<element.rowCount {
                    _ = realize(element, row: index)
                }
            }
            element.children.forEach(realizeRows)
        }
        realizeRows(in: root)
    }
}
