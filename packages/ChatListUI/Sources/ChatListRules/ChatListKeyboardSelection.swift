package enum ChatListKeyboardSelection {
    package static func target(rows: [String], selected: String?, direction: Int, wraps: Bool) -> [String] {
        guard !rows.isEmpty, direction != 0 else { return [] }
        guard let selected, let index = rows.firstIndex(of: selected) else {
            if direction < 0, wraps { return [] }
            return direction > 0 ? rows : rows.reversed()
        }
        var result: [String] = []
        var next = index
        for _ in 1..<max(rows.count, 2) {
            next += direction
            if next < 0 || next >= rows.count {
                guard wraps, !(direction < 0 && next < 0) else { break }
                next = (next + rows.count) % rows.count
            }
            if next == index { break }
            result.append(rows[next])
        }
        return result
    }
}
