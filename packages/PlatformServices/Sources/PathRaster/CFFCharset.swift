extension FontBytes {
    @inlinable
    public func cffCharset(at start: Int, glyphs: Int) -> [Int] {
        guard let format = uint(start, 1) else { return [0] }
        let size = min(format, 2)
        var ids = [0], at = start + 1
        while ids.count < glyphs, let first = uint(at, 2), let left = uint(at + 2, size) {
            if left == 0 { ids.append(first) }
            else { ids += first ... first + min(left, glyphs - ids.count - 1) }
            at += 2 + size
        }
        return ids
    }
}
