
struct PercentCounterItem : Comparable  {
    var index: Int = 0
    var percent: Int = 0
    var remainder: Int = 0
    
    static func <(lhs: PercentCounterItem, rhs: PercentCounterItem) -> Bool {
        if lhs.remainder > rhs.remainder {
            return true
        } else if lhs.remainder < rhs.remainder {
            return false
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

private func percentShare(votes: Int, total: Int) -> (quotient: Int, remainder: Int) {
    let product = votes.multipliedFullWidth(by: 100)
    if votes >= 0 {
        let (hi, lo) = Int.max.multipliedFullWidth(by: total)
        let (maxLo, carry) = lo.addingReportingOverflow(UInt(total - 1))
        let maxHi = hi + (carry ? 1 : 0)
        guard product.high < maxHi || (product.high == maxHi && product.low <= maxLo) else {
            return (Int.max, 0)
        }
    } else {
        let (hi, lo) = Int.min.multipliedFullWidth(by: total)
        let (minLo, borrow) = lo.subtractingReportingOverflow(UInt(total - 1))
        let minHi = hi - (borrow ? 1 : 0)
        guard product.high > minHi || (product.high == minHi && product.low >= minLo) else {
            return (Int.min, 0)
        }
    }
    return total.dividingFullWidth(product)
}

public func countNicePercent(votes:[Int], total: Int) -> [Int] {
    var result:[Int] = Array(repeating: 0, count: votes.count)
    var items:[PercentCounterItem] = Array(repeating: PercentCounterItem(), count: votes.count)
    
    guard total > 0 else {
        return result
    }
    
    let count = votes.count
    
    var left:Int = 100
    for i in 0 ..< votes.count {
        let share = percentShare(votes: votes[i], total: total)
        items[i].index = i
        items[i].percent = share.quotient
        items[i].remainder = share.remainder
        let remaining = left.subtractingReportingOverflow(items[i].percent)
        left = remaining.overflow ? (items[i].percent > 0 ? .min : .max) : remaining.partialValue
    }
    
    if left > 0 && left <= count {
        items = adjustPercentCount(items, left: left)
    }
    for item in items {
        result[item.index] = item.percent
    }
    
    return result
}
