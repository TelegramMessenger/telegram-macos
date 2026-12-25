struct HighlightFirst {
    var set: ByteSet
    var atEnd: Bool

    static let anything = HighlightFirst(set: .all, atEnd: true)

    static func | (left: HighlightFirst, right: HighlightFirst) -> HighlightFirst { HighlightFirst(set: left.set | right.set, atEnd: left.atEnd || right.atEnd) }
}

extension HighlightNode {
    private static let deepestPrefix = 16

    var simplified: HighlightNode {
        switch self {
        case let .sequence(items):
            var result: [HighlightNode] = []
            result.reserveCapacity(items.count)
            for item in items.reversed() {
                let item = item.simplified
                if case let .look(.bytes(set), isNegative) = item, let next = result.last?.narrowed(to: isNegative ? set.inverted : set) {
                    result[result.count - 1] = next
                } else if case let .look(body, true) = item, case let .bytes(set)? = result.last, case let first = body.first(before: .anything), !first.atEnd, set & first.set != set {
                    result[result.count - 1] = .choice([.bytes(set & first.set.inverted), .sequence([item, .bytes(set & first.set)])], isShared: true)
                } else {
                    result.append(item)
                }
            }
            return result.count == 1 ? result[0] : .sequence(result.reversed())
        case let .choice(items, _):
            let items = items.map(\.simplified)
            guard zip(items, items.dropFirst()).contains(where: { $0.leading != nil && $0.leading == $1.leading }) else { return .choice(items, isShared: false) }
            return Self.shared(items.map(\.parts), 0)
        case let .group(group, body): return .group(group, body.simplified)
        case let .look(body, isNegative): return .look(body.simplified, isNegative: isNegative)
        case let .whole(body): return .whole(body.simplified)
        case let .loop(body, least, most, isGreedy): return .loop(body.simplified, least: least, most: most, isGreedy: isGreedy)
        case .bytes, .reference, .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: return self
        }
    }

    func first(before follow: HighlightFirst) -> HighlightFirst {
        switch self {
        case let .bytes(set): return HighlightFirst(set: set, atEnd: false)
        case let .sequence(items): return items.reversed().reduce(follow) { $1.first(before: $0) }
        case let .choice(items, _): return items.reduce(HighlightFirst(set: .empty, atEnd: false)) { $0 | $1.first(before: follow) }
        case let .group(_, body), let .whole(body): return body.first(before: follow)
        case let .loop(body, least, _, _): return least > 0 ? body.first(before: follow) : body.first(before: follow) | follow
        case let .look(.bytes(set), true): return HighlightFirst(set: follow.set & set.inverted, atEnd: follow.atEnd)
        case .look(_, true): return follow
        case let .look(body, false):
            let inner = body.first(before: .anything)
            return HighlightFirst(set: inner.set & follow.set, atEnd: inner.atEnd && follow.atEnd)
        case .reference: return .anything
        case .textEnd: return HighlightFirst(set: .empty, atEnd: follow.atEnd)
        case .lineEnd: return HighlightFirst(set: follow.set & .separators, atEnd: follow.atEnd)
        case .textStart, .lineStart, .wordEdge, .wordInside: return follow
        }
    }

    var needs: [ByteSet] {
        switch self {
        case let .bytes(set): return [set]
        case let .sequence(items): return items.flatMap(\.needs)
        case .choice: return rarest.map { [$0] } ?? []
        case let .group(_, body), let .whole(body), let .look(body, false): return body.needs
        case let .loop(body, least, _, _): return least > 0 ? body.needs : []
        case .look, .reference, .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: return []
        }
    }

    private var rarest: ByteSet? {
        switch self {
        case let .bytes(set): return set
        case let .sequence(items):
            return items.reduce(nil) { best, item in
                guard let set = item.rarest else { return best }
                return best.map { $0.count <= set.count ? $0 : set } ?? set
            }
        case let .choice(items, _):
            var union = ByteSet.empty
            for item in items {
                guard let set = item.rarest else { return nil }
                union = union | set
            }
            return union
        case let .group(_, body), let .whole(body), let .look(body, false): return body.rarest
        case let .loop(body, least, _, _): return least > 0 ? body.rarest : nil
        case .look, .reference, .textStart, .textEnd, .lineStart, .lineEnd, .wordEdge, .wordInside: return nil
        }
    }

    private func narrowed(to set: ByteSet) -> HighlightNode? {
        switch self {
        case let .bytes(own): return .bytes(own & set)
        case let .sequence(items):
            guard let index = items.firstIndex(where: { if case .look = $0 { return false } else { return true } }), let item = items[index].narrowed(to: set) else { return nil }
            var narrowed = items
            narrowed[index] = item
            return .sequence(narrowed)
        case let .choice(items, isShared):
            let narrowed = items.compactMap { $0.narrowed(to: set) }
            return narrowed.count == items.count ? .choice(narrowed, isShared: isShared) : nil
        default: return nil
        }
    }

    private var leading: ByteSet? {
        switch self {
        case let .bytes(set): return set
        case let .sequence(items):
            guard case let .bytes(set)? = items.first else { return nil }
            return set
        default: return nil
        }
    }

    private var parts: ArraySlice<HighlightNode> {
        if case let .sequence(items) = self { return items[...] }
        return [self]
    }

    private static func shared(_ items: [ArraySlice<HighlightNode>], _ depth: Int) -> HighlightNode {
        func leading(_ index: Int) -> ByteSet? {
            guard index < items.count, case let .bytes(set)? = items[index].first else { return nil }
            return set
        }
        var result: [HighlightNode] = [], index = 0
        while index < items.count {
            let set = depth < deepestPrefix ? leading(index) : nil
            var end = index + 1
            while set != nil, leading(end) == set { end += 1 }
            if let set, end - index > 1 {
                result.append(.sequence([.bytes(set), shared(items[index ..< end].map { $0.dropFirst() }, depth + 1)]))
            } else {
                result.append(items[index].count == 1 ? items[index][items[index].startIndex] : .sequence(Array(items[index])))
            }
            index = end
        }
        return result.count == 1 ? result[0] : .choice(result, isShared: depth > 0)
    }
}
