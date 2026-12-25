#if compiler(>=6.4) && _endian(little)
@available(macOS 10.14.4, *)
struct LottiePixelEncoder {
    let reserve: Int
    private(set) var count = 5
    private let total: Int
    private let first: UInt32
    private var opaque: UInt32
    private var i = 1
    private var last = 1
    private var start = 4
    private var literals = 0
    private var control = 0

    init(first: UInt32, total: Int) {
        (self.first, self.total) = (first, total)
        opaque = first >> 24 == 255 ? first : UInt32.max
        reserve = total / 255 * 2 + 64
    }

    mutating func advance(_ source: RawSpan, _ recent: inout MutableSpan<UInt64>, _ out: inout MutableRawSpan) -> Bool {
        let limit = out.byteCount - reserve
        while i < total {
            guard count <= limit else { return false }
            step(source, &recent, &out)
        }
        if literals > 0 { close(0, &out) } else { count = start }
        out.storeBytes(of: first, toByteOffset: 0, as: UInt32.self)
        out.storeBytes(of: 0, toByteOffset: count, as: UInt32.self)
        count += LottiePixelStream.padding
        return true
    }

    @inline(__always)
    private mutating func step(_ source: RawSpan, _ recent: inout MutableSpan<UInt64>, _ out: inout MutableRawSpan) {
        let i = i, last = last, at = i &* 4, end = total &* 4
        let pixel = Self.word(source, at), left = Self.word(source, at &- 4)
        var length = 0, gain = 0, kind = 0, distance = 1, hash = -1
        if pixel == left {
            length = Self.uniform(source, at, end, pixel)
            gain = length &* 5 &- 2
        } else if pixel == 0 {
            length = Self.uniform(source, at, end, 0)
            (gain, kind, distance) = (length &* 5 &- 4, 2, 0)
        }
        if length < 64 {
            @inline(__always) func consider(_ d: Int, _ k: Int) {
                let cost = max(k, 1) &* 2, needed = at &+ (gain &+ cost) / 5 &* 4
                guard needed < end, Self.word(source, needed) == Self.word(source, needed &- d &* 4) else { return }
                let n = Self.repeated(source, at, end, d &* 4), value = n &* 5 &- cost
                if value > gain { (gain, length, distance, kind) = (value, n, d, k) }
            }
            @inline(__always) func revisit(_ place: Int) {
                let d = i &- place
                guard Self.word(source, place &* 4) == pixel, d < 65536 else { return }
                consider(d, abs(d &- last) < 128 ? 2 : 3)
            }
            let near = at &- last &* 4
            if last > 1 {
                if Self.word(source, near) == pixel { consider(last, 1) }
                if Self.word(source, near &+ 4) == pixel { consider(last &- 1, 2) }
            }
            if near > 0, Self.word(source, near &- 4) == pixel { consider(last &+ 1, 2) }
            if i &+ 1 < total {
                hash = Self.slot(source, i)
                let places = recent[hash]
                revisit(Int(truncatingIfNeeded: places & 0xFFFF_FFFF))
                revisit(Int(truncatingIfNeeded: places >> 32))
            }
        }
        if length > 0, length <= 3, Self.literalCost(source, i, length, opaque) <= max(kind, 1) &* 4 &+ 4 { length = 0 }
        if length == 0 {
            literal(pixel, left, &out)
            if hash >= 0 { recent[hash] = recent[hash] << 32 | UInt64(truncatingIfNeeded: i) }
            self.i = i &+ 1
            return
        }
        copy(length, kind, kind == 3 ? distance : distance == 0 ? 0 : distance &- last &+ 128, &out)
        if kind != 0, distance != 0 { self.last = distance }
        self.i = i &+ length
        Self.remember(source, &recent, i, min(i &+ length, total &- 1), step: length > 64 ? 7 : 1, sameUntil: distance < 2 ? i &+ length &- 1 : i)
    }

    @inline(__always)
    private static func remember(_ source: RawSpan, _ recent: inout MutableSpan<UInt64>, _ from: Int, _ to: Int, step: Int, sameUntil: Int) {
        var k = from
        if sameUntil > from {
            let h = slot(source, from)
            k = from &+ (sameUntil &- from &- 1) / step &* step
            recent[h] = (k > from ? UInt64(truncatingIfNeeded: k &- step) : recent[h]) << 32 | UInt64(truncatingIfNeeded: k)
            k &+= step
        }
        while k < to {
            let h = slot(source, k)
            recent[h] = recent[h] << 32 | UInt64(truncatingIfNeeded: k)
            k &+= step
        }
    }

    private static func literalCost(_ source: RawSpan, _ from: Int, _ length: Int, _ opaque: UInt32) -> Int {
        var quarters = 0, color = opaque, left = word(source, from &* 4 &- 4)
        for k in from ..< from &+ length {
            let pixel = word(source, k &* 4)
            quarters &+= LottiePixelStream.classify(pixel, left, &color).kind &* 4 &+ 5
            left = pixel
        }
        return quarters
    }

    private static func uniform(_ source: RawSpan, _ start: Int, _ end: Int, _ pixel: UInt32) -> Int {
        let pair = UInt64(pixel) << 32 | UInt64(pixel)
        var p = start
        while p &+ 8 <= end {
            let changed = source.load(fromByteOffset: p, as: UInt64.self) ^ pair
            if changed != 0 { return length(from: start, to: p, changed) }
            p &+= 8
            if p &- start == 32 {
                let wide = SIMD8<UInt64>(repeating: pair)
                while p &+ 64 <= end, isZero(source.load(fromByteOffset: p, as: SIMD8<UInt64>.self) ^ wide) { p &+= 64 }
            }
        }
        return p < end && word(source, p) == pixel ? (end &- start) / 4 : (p &- start) / 4
    }

    private static func repeated(_ source: RawSpan, _ start: Int, _ end: Int, _ back: Int) -> Int {
        var p = start
        while p &+ 8 <= end {
            let changed = source.load(fromByteOffset: p, as: UInt64.self) ^ source.load(fromByteOffset: p &- back, as: UInt64.self)
            if changed != 0 { return length(from: start, to: p, changed) }
            p &+= 8
            if p &- start == 64 {
                while p &+ 64 <= end, isZero(source.load(fromByteOffset: p, as: SIMD8<UInt64>.self) ^ source.load(fromByteOffset: p &- back, as: SIMD8<UInt64>.self)) { p &+= 64 }
            }
        }
        return p < end && word(source, p) == word(source, p &- back) ? (end &- start) / 4 : (p &- start) / 4
    }

    @inline(__always)
    private static func length(from start: Int, to p: Int, _ changed: UInt64) -> Int {
        (p &- start) / 4 &+ (UInt32(truncatingIfNeeded: changed) == 0 ? 1 : 0)
    }

    @inline(__always)
    private static func isZero(_ value: SIMD8<UInt64>) -> Bool {
        let four = value.lowHalf | value.highHalf, two = four.lowHalf | four.highHalf
        return two[0] | two[1] == 0
    }

    @inline(__always)
    private mutating func literal(_ pixel: UInt32, _ left: UInt32, _ out: inout MutableRawSpan) {
        if literals == 3 { makeRoomForLength(&out) }
        let phase = literals & 3
        if phase == 0 {
            control = count
            put(0, control, &out)
            count &+= 1
        }
        let (kind, code) = LottiePixelStream.classify(pixel, left, &opaque)
        out.storeBytes(of: code, toByteOffset: count, as: UInt32.self)
        count &+= kind &+ 1
        put(Int(out.bytes.load(fromByteOffset: control, as: UInt8.self)) | kind << (phase &* 2), control, &out)
        literals &+= 1
    }

    @inline(__always)
    private mutating func makeRoomForLength(_ out: inout MutableRawSpan) {
        let codes = out.bytes.load(fromByteOffset: start &+ 1, as: SIMD16<UInt8>.self)
        out.storeBytes(of: codes, toByteOffset: start &+ 2, as: SIMD16<UInt8>.self)
        count &+= 1
        control &+= 1
    }

    @inline(__always)
    private mutating func close(_ low: Int, _ out: inout MutableRawSpan) {
        put(min(literals, 3) << 4 | low, start, &out)
        guard literals > 2 else { return }
        if literals == 3 { makeRoomForLength(&out) }
        let more = (literals &- 3) / 255
        if more > 0 {
            for k in (start &+ 2 ..< count).reversed() { put(Int(out.bytes.load(fromByteOffset: k, as: UInt8.self)), k &+ more, &out) }
            for k in 1 ... more { put(255, start &+ k, &out) }
            count &+= more
        }
        put((literals &- 3) % 255, start &+ 1 &+ more, &out)
    }

    @inline(__always)
    private mutating func copy(_ length: Int, _ kind: Int, _ code: Int, _ out: inout MutableRawSpan) {
        close(kind << 6 | min(length &- 1, 15), &out)
        if kind > 1 {
            out.storeBytes(of: UInt16(truncatingIfNeeded: code), toByteOffset: count, as: UInt16.self)
            count &+= kind &- 1
        }
        if length > 15 {
            var rest = length &- 16
            while rest >= 255 {
                put(255, count, &out)
                count &+= 1
                rest &-= 255
            }
            put(rest, count, &out)
            count &+= 1
        }
        (start, literals) = (count, 0)
        count &+= 1
    }

    @inline(__always)
    private static func slot(_ source: RawSpan, _ i: Int) -> Int {
        Int(truncatingIfNeeded: (source.load(fromByteOffset: i &* 4, as: UInt64.self) &* 0x9E37_79B9_7F4A_7C15) >> 52)
    }

    @inline(__always)
    private static func word(_ source: RawSpan, _ offset: Int) -> UInt32 { source.load(fromByteOffset: offset, as: UInt32.self) }

    @inline(__always)
    private func put(_ value: Int, _ offset: Int, _ out: inout MutableRawSpan) { out.storeBytes(of: UInt8(truncatingIfNeeded: value), toByteOffset: offset, as: UInt8.self) }
}
#endif
