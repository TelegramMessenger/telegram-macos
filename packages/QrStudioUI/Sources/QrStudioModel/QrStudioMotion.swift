package enum QrStudioCurve {
    package static func smooth(_ x: Double) -> Double { x * x * (3.0 - 2.0 * x) }

    package static func clamp01(_ x: Double) -> Double { min(1.0, max(0.0, x)) }
}

package struct QrStudioStageStack<Item> {
    package private(set) var layers: [(id: Int, item: Item)] = []
    private var serial = 0

    package init() {}

    package mutating func push(_ item: Item) -> Int {
        self.serial += 1
        self.layers.append((self.serial, item))
        return self.serial
    }

    package mutating func revealCompleted(id: Int) -> [Item] {
        guard let index = self.layers.firstIndex(where: { $0.id == id }) else { return [] }
        let removed = self.layers.prefix(index).map(\.item)
        self.layers.removeFirst(index)
        return removed
    }
}
