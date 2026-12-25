struct HEIFBox {
    let kind: UInt32
    let body: Range<Int>

    static func code(_ name: String) -> UInt32 {
        name.utf8.reduce(0) { $0 << 8 | UInt32($1) }
    }
}

struct HEIFFields {
    private let bytes: [UInt8]
    private(set) var position: Int
    private let end: Int

    init(_ bytes: [UInt8], _ range: Range<Int>) {
        (self.bytes, position, end) = (bytes, range.lowerBound, range.upperBound)
    }

    var rest: Range<Int> { position ..< end }

    mutating func take(_ count: Int) -> Range<Int>? {
        guard count >= 0, count <= end - position else { return nil }
        defer { position += count }
        return position ..< position + count
    }

    mutating func number(_ width: Int) -> Int? {
        guard width <= 8, let range = take(width) else { return nil }
        var value = 0
        for index in range {
            guard value < 1 << 40 else { return nil }
            value = value << 8 | Int(bytes[index])
        }
        return value
    }

    mutating func code() -> UInt32? {
        number(4).map { UInt32($0) }
    }

    mutating func version() -> (version: Int, flags: Int)? {
        guard let version = number(1), let flags = number(3) else { return nil }
        return (version, flags)
    }

    mutating func box() -> HEIFBox? {
        let start = position
        guard var size = number(4), let kind = code() else { return nil }
        if size == 1 {
            guard let long = number(8) else { return nil }
            size = long
        }
        if size == 0 { size = end - start }
        guard size >= position - start, let body = take(size - (position - start)) else { return nil }
        return HEIFBox(kind: kind, body: body)
    }

    static func boxes(_ bytes: [UInt8], _ range: Range<Int>, atMost: Int) -> [HEIFBox]? {
        var fields = HEIFFields(bytes, range), found: [HEIFBox] = []
        while !fields.rest.isEmpty {
            guard found.count < atMost, let box = fields.box() else { return nil }
            found.append(box)
        }
        return found
    }
}
