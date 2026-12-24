
public extension Sequence where Iterator.Element: Hashable {
    var uniqueElements: [Iterator.Element] {
        var seen = Set<Iterator.Element>()
        var result: [Iterator.Element] = []
        for value in self where seen.insert(value).inserted {
            result.append(value)
        }
        return result
    }
}

public extension Array {
    mutating func move(at oldIndex: Int, to newIndex: Int) {
        self.insert(self.remove(at: oldIndex), at: newIndex)
    }
}

public extension Array {
    func chunks(_ chunkSize: Int) -> [[Element]] {
        if self.count == 0 || chunkSize == 0 {
            return []
        }
        if chunkSize >= self.count {
            return [self]
        }
        return stride(from: 0, to: self.count, by: chunkSize).map {
            Array(self[$0..<Swift.min($0 + chunkSize, self.count)])
        }
    }
}
