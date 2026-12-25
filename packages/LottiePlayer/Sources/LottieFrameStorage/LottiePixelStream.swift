#if compiler(>=6.4) && _endian(little)
@available(macOS 10.14.4, *)
enum LottiePixelStream {
    static let padding = 3

    static func encode(_ pixels: Span<UInt32>) -> [UInt8] {
        guard pixels.count > 0 else { return [] }
        var encoder = LottiePixelEncoder(first: pixels[0], total: pixels.count)
        var recent = ContiguousArray<UInt64>(repeating: 0, count: 4096)
        var out = ContiguousArray<UInt8>(repeating: 0, count: encoder.reserve + pixels.count / 4)
        while true {
            var places = recent.mutableSpan, bytes = out.mutableSpan
            var stream = bytes.mutableBytes
            if encoder.advance(pixels.bytes, &places, &stream) { break }
            out.append(contentsOf: repeatElement(0, count: pixels.count / 2 + 64))
        }
        out.removeLast(out.count - encoder.count)
        return Array(out)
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

    @inline(__always)
    static func classify(_ pixel: UInt32, _ left: UInt32, _ opaque: inout UInt32) -> (kind: Int, code: UInt32) {
        if scaled(opaque, by: pixel >> 24) == pixel { return (0, pixel >> 24) }
        if let code = shift(from: left, to: pixel) { return (1, code) }
        if pixel >> 24 == 255 { opaque = pixel }
        return (pixel >> 24 == left >> 24 ? 2 : 3, pixel)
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
