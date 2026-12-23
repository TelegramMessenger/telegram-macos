#if compiler(>=6.4) && _endian(little)
@available(macOS 10.14.4, *)
enum LottiePixelStream {
    private static let padding = 3

    static func encode(_ pixels: Span<UInt32>) -> [UInt8] {
        let total = pixels.count
        guard total > 0 else { return [] }
        var out: [UInt8] = []
        out.reserveCapacity(total / 2)
        var recent = ContiguousArray<Int32>(repeating: 0, count: 8192)
        var opaque = pixels[0] >> 24 == 255 ? pixels[0] : UInt32.max
        var pending = opaque
        var last = 1

        func put(_ value: UInt32, bytes: Int) {
            for k in 0 ..< bytes { out.append(UInt8(truncatingIfNeeded: value >> UInt32(k * 8))) }
        }
        func extend(_ count: Int) {
            for _ in 0 ..< count / 255 { out.append(255) }
            out.append(UInt8(count % 255))
        }
        func slot(_ i: Int) -> Int {
            Int(((UInt64(pixels[i]) | UInt64(pixels[i + 1]) << 32) &* 0x9E37_79B9_7F4A_7C15) >> 52) * 2
        }
        func remember(_ i: Int) {
            let h = slot(i)
            recent[h + 1] = recent[h]
            recent[h] = Int32(i)
        }
        func match(_ i: Int, _ distance: Int) -> Int {
            guard distance > 0, distance <= i else { return 0 }
            var end = i
            while end < total, pixels[end] == pixels[end - distance] { end += 1 }
            return end - i
        }
        func classify(_ i: Int, _ opaque: inout UInt32) -> (kind: Int, code: UInt32) {
            let pixel = pixels[i], left = pixels[i - 1]
            if scaled(opaque, by: pixel >> 24) == pixel { return (0, pixel >> 24) }
            if let code = shift(from: left, to: pixel) { return (1, code) }
            if pixel >> 24 == 255 { opaque = pixel }
            return (pixel >> 24 == left >> 24 ? 2 : 3, pixel)
        }
        func flush(_ start: Int, _ end: Int, _ low: Int) {
            let count = end - start
            out.append(UInt8(min(count, 3) << 4 | low))
            if count >= 3 { extend(count - 3) }
            var control = 0
            for i in start ..< end {
                let phase = (i - start) & 3
                if phase == 0 {
                    control = out.count
                    out.append(0)
                }
                let (kind, code) = classify(i, &opaque)
                put(code, bytes: kind + 1)
                out[control] |= UInt8(kind << (phase * 2))
            }
        }

        put(pixels[0], bytes: 4)
        var i = 1, start = 1
        while i < total {
            var gain = 0, length = 0, kind = 0, distance = 1
            func consider(_ n: Int, _ d: Int, _ k: Int) {
                let value = n * 5 - max(k, 1) * 2
                if value > gain { (gain, length, distance, kind) = (value, n, d, k) }
            }
            consider(match(i, 1), 1, 0)
            var zeros = i
            while zeros < total, pixels[zeros] == 0 { zeros += 1 }
            consider(zeros - i, 0, 2)
            if length < 64 {
                consider(match(i, last), last, 1)
                consider(match(i, last - 1), last - 1, 2)
                consider(match(i, last + 1), last + 1, 2)
                if i + 1 < total {
                    let h = slot(i)
                    for way in 0 ..< 2 {
                        let d = i - Int(recent[h + way])
                        if d < 65536 { consider(match(i, d), d, abs(d - last) < 128 ? 2 : 3) }
                    }
                }
            }
            if length > 0, length <= 3 {
                var quarters = 0, color = pending
                for k in i ..< i + length { quarters += classify(k, &color).kind * 4 + 5 }
                if quarters <= max(kind, 1) * 4 + 4 { length = 0 }
            }
            if length == 0 {
                _ = classify(i, &pending)
                if i + 1 < total { remember(i) }
                i += 1
                continue
            }
            flush(start, i, kind << 6 | min(length - 1, 15))
            if kind == 2 { put(UInt32(distance == 0 ? 0 : distance - last + 128), bytes: 1) }
            if kind == 3 { put(UInt32(distance), bytes: 2) }
            if length > 15 { extend(length - 16) }
            if kind != 0, distance != 0 { last = distance }
            for k in stride(from: i, to: min(i + length, total - 1), by: length > 64 ? 7 : 1) { remember(k) }
            i += length
            start = i
        }
        if start < total { flush(start, total, 0) }
        put(0, bytes: padding)
        return out
    }

    static func decode(_ stream: RawSpan, into pixels: inout MutableSpan<UInt32>) -> Bool {
        let total = pixels.count, end = stream.byteCount - padding
        guard total > 0, end >= 4, word(stream, end - 1) >> 8 == 0 else { return false }
        var opaque = UInt32.max, last = 1, i = 4, o = 1
        pixels[0] = word(stream, 0)
        if pixels[0] >> 24 == 255 { opaque = pixels[0] }
        while o < total {
            guard i < end else { return false }
            let token = Int(byte(stream, i))
            i &+= 1
            var count = token >> 4 & 3
            if count > 0 {
                if count == 3 {
                    guard let more = extended(stream, &i, end, total) else { return false }
                    count &+= more
                }
                guard count <= total &- o else { return false }
                var left = pixels[o &- 1]
                if count <= 2, i &+ 6 <= end {
                    let control = byte(stream, i), first = control & 3
                    left = literal(word(stream, i &+ 1), first, left, &opaque)
                    pixels[o] = left
                    i &+= Int(first) &+ 2
                    if count == 2 {
                        let second = control >> 2 & 3
                        pixels[o &+ 1] = literal(word(stream, i), second, left, &opaque)
                        i &+= Int(second) &+ 1
                    }
                    o &+= count
                } else {
                    var control: UInt32 = 0
                    for k in 0 ..< count {
                        if k & 3 == 0 {
                            guard i < end else { return false }
                            control = byte(stream, i)
                            i &+= 1
                        }
                        guard i < end else { return false }
                        left = literal(word(stream, i), control & 3, left, &opaque)
                        pixels[o] = left
                        i &+= Int(control & 3) &+ 1
                        o &+= 1
                        control >>= 2
                    }
                }
                if o == total {
                    guard token & 0xCF == 0 else { return false }
                    break
                }
            }
            let kind = token >> 6
            var distance = last, blank = false
            if kind >= 2 {
                guard i < end else { return false }
                let code = Int(word(stream, i) & 0xFFFF)
                distance = kind == 3 ? code : last &+ (code & 255) &- 128
                blank = kind == 2 && code & 255 == 0
                i &+= kind &- 1
            }
            count = token & 15
            if count == 15 {
                guard let more = extended(stream, &i, end, total) else { return false }
                count &+= more
            }
            count &+= 1
            guard count <= total &- o else { return false }
            let stop = o &+ count
            if kind == 0 || blank {
                let pixel = blank ? 0 : pixels[o &- 1]
                if count <= 32, stop &+ 8 <= total {
                    let four = SIMD4(repeating: pixel)
                    var k = o
                    repeat {
                        store(four, &pixels, k)
                        store(four, &pixels, k &+ 4)
                        k &+= 8
                    } while k < stop
                } else {
                    for k in o ..< stop { pixels[k] = pixel }
                }
            } else {
                guard distance > 0, distance <= o else { return false }
                last = distance
                if count <= 32, distance >= 4, stop &+ 8 <= total {
                    var k = o
                    repeat {
                        store(load(pixels, k &- distance), &pixels, k)
                        store(load(pixels, k &+ 4 &- distance), &pixels, k &+ 4)
                        k &+= 8
                    } while k < stop
                } else {
                    for k in o ..< stop { pixels[k] = pixels[k &- distance] }
                }
            }
            o = stop
        }
        return i == end
    }

    private static func scaled(_ color: UInt32, by alpha: UInt32) -> UInt32 {
        func pair(_ channels: UInt32) -> UInt32 {
            let product = (channels & 0x00FF_00FF) &* alpha &+ 0x0080_0080
            return (product &+ (product >> 8 & 0x00FF_00FF)) >> 8 & 0x00FF_00FF
        }
        return pair(color) | pair(color >> 8) << 8
    }

    private static func shifted(_ pixel: UInt32, by code: UInt32) -> UInt32 {
        let pairs = (code | code << 8) & 0x00FF_00FF
        let nibbles = (pairs | pairs << 4) & 0x0F0F_0F0F
        let sum = ((pixel & 0x7F7F_7F7F) &+ nibbles) ^ (pixel & 0x8080_8080)
        return ((sum | 0x8080_8080) &- 0x0808_0808) ^ (~sum & 0x8080_8080)
    }

    private static func shift(from left: UInt32, to pixel: UInt32) -> UInt32? {
        let difference = ((pixel | 0x8080_8080) &- (left & 0x7F7F_7F7F)) ^ ((pixel ^ ~left) & 0x8080_8080)
        let biased = ((difference & 0x7F7F_7F7F) &+ 0x0808_0808) ^ (difference & 0x8080_8080)
        guard biased & 0xF0F0_F0F0 == 0 else { return nil }
        let pairs = (biased | biased >> 4) & 0x00FF_00FF
        return (pairs | pairs >> 8) & 0xFFFF
    }

    @inline(__always)
    private static func literal(_ word: UInt32, _ kind: UInt32, _ left: UInt32, _ opaque: inout UInt32) -> UInt32 {
        let small = kind == 0 ? scaled(opaque, by: word & 255) : shifted(left, by: word & 0xFFFF)
        let large = kind == 2 ? word & 0xFF_FFFF | left & 0xFF00_0000 : word
        opaque = kind > 1 && large >> 24 == 255 ? large : opaque
        return kind < 2 ? small : large
    }

    @inline(__always)
    private static func extended(_ stream: RawSpan, _ i: inout Int, _ end: Int, _ limit: Int) -> Int? {
        var count = 0
        while i < end, count <= limit {
            let more = Int(byte(stream, i))
            i &+= 1
            count &+= more
            if more < 255 { return count }
        }
        return nil
    }

    @inline(__always)
    private static func byte(_ stream: RawSpan, _ i: Int) -> UInt32 { UInt32(stream.load(fromByteOffset: i, as: UInt8.self)) }

    @inline(__always)
    private static func word(_ stream: RawSpan, _ i: Int) -> UInt32 { stream.load(fromByteOffset: i, as: UInt32.self) }

    @inline(__always)
    private static func load(_ pixels: borrowing MutableSpan<UInt32>, _ i: Int) -> SIMD4<UInt32> {
        let four = pixels.span.extracting(i ..< i &+ 4)
        return SIMD4(four[0], four[1], four[2], four[3])
    }

    @inline(__always)
    private static func store(_ four: SIMD4<UInt32>, _ pixels: inout MutableSpan<UInt32>, _ i: Int) {
        precondition(i >= 0 && i <= pixels.count - 4)
        for k in 0 ..< 4 { pixels[i + k] = four[k] }
    }
}
#endif
