struct PercentCounterItem : Comparable  {
    let index: Int
    var percent: Int
    let remainder: Int

    static func <(lhs: PercentCounterItem, rhs: PercentCounterItem) -> Bool {
        if lhs.remainder != rhs.remainder {
            return lhs.remainder > rhs.remainder
        }
        return lhs.percent < rhs.percent
    }

}

func adjustPercentCount(_ items: [PercentCounterItem], left: Int) -> [PercentCounterItem] {
    var left = left
    var items = items.sorted(by: <)
    var i:Int = 0
    while i != items.count {
        let item = items[i]
        var j = i + 1
        loop: while j != items.count {
            if items[j].percent != item.percent || items[j].remainder != item.remainder {
                break loop
            }
            j += 1
        }
        if items[i].remainder == 0 {
            break
        }
        let equal = j - i
        if equal <= left {
            left -= equal
            while i != j {
                items[i].percent += 1
                i += 1
            }
        } else {
            i = j
        }
    }
    return items
}

public func countNicePercent(votes: [Int], total: Int) -> [Int] {
    var result = Array(repeating: 0, count: votes.count)
    guard total > 0 else { return result }

    let denominator = UInt(total)
    var items = votes.enumerated().map { index, count in
        let votes = UInt(min(max(count, 0), total))
        let parts = denominator.dividingFullWidth(votes.multipliedFullWidth(by: 100))
        return PercentCounterItem(index: index, percent: Int(parts.quotient), remainder: Int(parts.remainder))
    }
    let left = items.reduce(100) { $0 - $1.percent }
    if left > 0 && left <= votes.count {
        items = adjustPercentCount(items, left: left)
    }
    for item in items { result[item.index] = item.percent }
    return result
}
