#if compiler(>=6.4) && _endian(little)
@available(macOS 10.14.4, *)
enum LottieReferenceEncoder {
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

    private static func scaled(_ color: UInt32, by alpha: UInt32) -> UInt32 {
        func pair(_ channels: UInt32) -> UInt32 {
            let product = (channels & 0x00FF_00FF) &* alpha &+ 0x0080_0080
            return (product &+ (product >> 8 & 0x00FF_00FF)) >> 8 & 0x00FF_00FF
        }
        return pair(color) | pair(color >> 8) << 8
    }

    private static func shift(from left: UInt32, to pixel: UInt32) -> UInt32? {
        let difference = ((pixel | 0x8080_8080) &- (left & 0x7F7F_7F7F)) ^ ((pixel ^ ~left) & 0x8080_8080)
        let biased = ((difference & 0x7F7F_7F7F) &+ 0x0808_0808) ^ (difference & 0x8080_8080)
        guard biased & 0xF0F0_F0F0 == 0 else { return nil }
        let pairs = (biased | biased >> 4) & 0x00FF_00FF
        return (pairs | pairs >> 8) & 0xFFFF
    }
}
#endif
