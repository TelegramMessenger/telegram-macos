extension FontBytes {
    // INDEX offsets are one-based. The caller can require complete ranges or take bounded slices.
    @inlinable
    public func cffIndex<Item>(at start: Int, spend: (Int) -> Bool = { _ in true }, item: (Range<Int>) -> Item?) -> (items: [Item], end: Int)? {
        guard let count = uint(start, 2) else { return nil }
        guard count > 0 else { return ([], start + 2) }
        guard let size = uint(start + 2, 1), (1...4).contains(size), spend(count) else { return nil }
        let base = start + 2 + (count + 1) * size
        guard base < self.count, var from = uint(start + 3, size) else { return nil }
        var items: [Item] = []
        items.reserveCapacity(count)
        for index in 1...count {
            guard let to = uint(start + 3 + index * size, size), to >= from, let part = item(base + from..<base + to) else { return nil }
            items.append(part)
            from = to
        }
        return (items, base + from)
    }

    // The first byte has already been consumed. Only DICT treats 29 as an integer.
    @inlinable
    public func cffInteger(_ first: Int, at: inout Int, missing: Int? = nil) -> Int? {
        func read(_ size: Int) -> Int? {
            defer { at += size }
            return uint(at, size) ?? missing
        }
        switch first {
        case 28: return read(2).map { Int(Int16(truncatingIfNeeded: $0)) }
        case 29: return read(4).map { Int(Int32(truncatingIfNeeded: $0)) }
        case 32...246: return first - 139
        case 247...250: return read(1).map { (first - 247) * 256 + $0 + 108 }
        case 251...254: return read(1).map { (251 - first) * 256 - $0 - 108 }
        default: return nil
        }
    }

    @inlinable
    public func cffDictionary<T>(_ range: Range<Int>, skipUnknown: Bool = false, limit: Int = .max, operand: (Int, inout Int) -> T?) -> [Int: [T]]? {
        var entries: [Int: [T]] = [:], operands: [T] = [], at = range.lowerBound
        while at < range.upperBound {
            guard var key = uint(at, 1) else { return nil }
            at += 1
            if key < 22 {
                if key == 12 {
                    key = 1200 + (uint(at, 1) ?? 0)
                    at += 1
                }
                entries[key] = operands
                operands = []
            } else if let value = operand(key, &at) {
                guard operands.count < limit else { return entries }
                operands.append(value)
            } else if !skipUnknown { return nil }
        }
        return entries
    }
}

public enum Type2CharString {
    public static func bias(_ count: Int) -> Int { count < 1240 ? 107 : count < 33900 ? 1131 : 32768 }

    @inlinable
    public static func lines<T: AdditiveArithmetic>(_ command: Int, _ stack: [T], line: (T, T) -> Void) {
        if command == 5 {
            for i in stride(from: 0, to: stack.count - 1, by: 2) { line(stack[i], stack[i + 1]) }
        } else {
            for (i, step) in stack.enumerated() { (command == 6) == (i % 2 == 0) ? line(step, .zero) : line(.zero, step) }
        }
    }

    @inlinable
    public static func alternatingCurves<T: AdditiveArithmetic>(_ command: Int, _ stack: [T], curve: (T, T, T, T, T, T) -> Void) {
        for i in stride(from: 0, to: stack.count - 3, by: 4) {
            let last = stack.count - i == 5 ? stack[i + 4] : .zero
            if (command == 31) == (i % 8 == 0) {
                curve(stack[i], .zero, stack[i + 1], stack[i + 2], last, stack[i + 3])
            } else {
                curve(.zero, stack[i], stack[i + 1], stack[i + 2], stack[i + 3], last)
            }
        }
    }
}
