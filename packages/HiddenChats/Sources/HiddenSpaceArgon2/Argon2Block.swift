struct Argon2Block {
    static let byteCount = 1024
    static let wordCount = 128

    private var a = Row(), b = Row(), c = Row(), d = Row(), e = Row(), f = Row(), g = Row(), h = Row()

    init() {}

    init(_ bytes: [UInt8]) {
        for index in 0 ..< Self.byteCount { self[index / 8] |= UInt64(bytes[index]) << UInt64(index % 8 * 8) }
    }

    var first: UInt64 { a.a }
    var words: [UInt64] { (0 ..< Self.wordCount).map { self[$0] } }
    var bytes: [UInt8] { (0 ..< Self.byteCount).map { UInt8(truncatingIfNeeded: self[$0 / 8] >> UInt64($0 % 8 * 8)) } }

    private static let rows: [WritableKeyPath<Self, Row>] = [\.a, \.b, \.c, \.d, \.e, \.f, \.g, \.h]
    private static let columns: [WritableKeyPath<Row, UInt64>] = [
        \.a, \.b, \.c, \.d, \.e, \.f, \.g, \.h, \.i, \.j, \.k, \.l, \.m, \.n, \.o, \.p,
    ]

    subscript(_ index: Int) -> UInt64 {
        get { self[keyPath: Self.rows[index / 16]][keyPath: Self.columns[index % 16]] }
        set { self[keyPath: Self.rows[index / 16]][keyPath: Self.columns[index % 16]] = newValue }
    }

    @inline(__always)
    static func ^ (left: Self, right: Self) -> Self {
        var result = left
        result.a ^= right.a; result.b ^= right.b; result.c ^= right.c; result.d ^= right.d
        result.e ^= right.e; result.f ^= right.f; result.g ^= right.g; result.h ^= right.h
        return result
    }

    @inline(__always)
    func mixed(with other: Self) -> Self {
        let start = self ^ other
        var state = start
        state.a.permute(); state.b.permute(); state.c.permute(); state.d.permute()
        state.e.permute(); state.f.permute(); state.g.permute(); state.h.permute()
        state.permuteColumns(\.a, \.b); state.permuteColumns(\.c, \.d); state.permuteColumns(\.e, \.f); state.permuteColumns(\.g, \.h)
        state.permuteColumns(\.i, \.j); state.permuteColumns(\.k, \.l); state.permuteColumns(\.m, \.n); state.permuteColumns(\.o, \.p)
        return start ^ state
    }

    @inline(__always)
    private mutating func permuteColumns(_ x: WritableKeyPath<Row, UInt64>, _ y: WritableKeyPath<Row, UInt64>) {
        var state = Row(a: a[keyPath: x], b: a[keyPath: y], c: b[keyPath: x], d: b[keyPath: y],
                        e: c[keyPath: x], f: c[keyPath: y], g: d[keyPath: x], h: d[keyPath: y],
                        i: e[keyPath: x], j: e[keyPath: y], k: f[keyPath: x], l: f[keyPath: y],
                        m: g[keyPath: x], n: g[keyPath: y], o: h[keyPath: x], p: h[keyPath: y])
        state.permute()
        (a[keyPath: x], a[keyPath: y], b[keyPath: x], b[keyPath: y]) = (state.a, state.b, state.c, state.d)
        (c[keyPath: x], c[keyPath: y], d[keyPath: x], d[keyPath: y]) = (state.e, state.f, state.g, state.h)
        (e[keyPath: x], e[keyPath: y], f[keyPath: x], f[keyPath: y]) = (state.i, state.j, state.k, state.l)
        (g[keyPath: x], g[keyPath: y], h[keyPath: x], h[keyPath: y]) = (state.m, state.n, state.o, state.p)
    }

    private struct Row {
        var a: UInt64 = 0, b: UInt64 = 0, c: UInt64 = 0, d: UInt64 = 0, e: UInt64 = 0, f: UInt64 = 0, g: UInt64 = 0, h: UInt64 = 0
        var i: UInt64 = 0, j: UInt64 = 0, k: UInt64 = 0, l: UInt64 = 0, m: UInt64 = 0, n: UInt64 = 0, o: UInt64 = 0, p: UInt64 = 0

        @inline(__always)
        static func ^= (left: inout Self, right: Self) {
            left.a ^= right.a; left.b ^= right.b; left.c ^= right.c; left.d ^= right.d
            left.e ^= right.e; left.f ^= right.f; left.g ^= right.g; left.h ^= right.h
            left.i ^= right.i; left.j ^= right.j; left.k ^= right.k; left.l ^= right.l
            left.m ^= right.m; left.n ^= right.n; left.o ^= right.o; left.p ^= right.p
        }

        /// The permutation P of RFC 9106, section 3.6.
        @inline(__always)
        mutating func permute() {
            Self.mix(&a, &e, &i, &m); Self.mix(&b, &f, &j, &n); Self.mix(&c, &g, &k, &o); Self.mix(&d, &h, &l, &p)
            Self.mix(&a, &f, &k, &p); Self.mix(&b, &g, &l, &m); Self.mix(&c, &h, &i, &n); Self.mix(&d, &e, &j, &o)
        }

        @inline(__always)
        private static func mix(_ a: inout UInt64, _ b: inout UInt64, _ c: inout UInt64, _ d: inout UInt64) {
            a = sum(a, b); d = rotated(d ^ a, by: 32)
            c = sum(c, d); b = rotated(b ^ c, by: 24)
            a = sum(a, b); d = rotated(d ^ a, by: 16)
            c = sum(c, d); b = rotated(b ^ c, by: 63)
        }

        @inline(__always)
        private static func sum(_ x: UInt64, _ y: UInt64) -> UInt64 {
            let product = (x & 0xffff_ffff) &* (y & 0xffff_ffff)
            return x &+ y &+ (product &+ product)
        }

        @inline(__always)
        private static func rotated(_ value: UInt64, by bits: UInt64) -> UInt64 { value &>> bits | value &<< (64 - bits) }
    }
}
