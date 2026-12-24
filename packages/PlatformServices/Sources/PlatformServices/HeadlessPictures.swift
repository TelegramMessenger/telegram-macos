import Foundation

private typealias Ink = SIMD4<Float>
private typealias Sample = (CGFloat, CGFloat) -> Ink

private enum RowX {
    case pixels(origin: CGFloat, offset: Int = 0)
    case scaledPixels(sourceOrigin: CGFloat, origin: CGFloat, offset: Int = 0, scale: CGFloat)

    func at(_ i: Int) -> CGFloat {
        switch self {
        case let .pixels(origin, offset): return origin + CGFloat(offset + i) + 0.5
        case let .scaledPixels(sourceOrigin, origin, offset, scale): return sourceOrigin + (origin + CGFloat(offset + i) + 0.5) * scale
        }
    }

    func shifted(by delta: Int) -> RowX {
        switch self {
        case let .pixels(origin, offset): return .pixels(origin: origin, offset: offset + delta)
        case let .scaledPixels(sourceOrigin, origin, offset, scale): return .scaledPixels(sourceOrigin: sourceOrigin, origin: origin, offset: offset + delta, scale: scale)
        }
    }
}

private struct Sampler {
    let pixel: Sample
    let row: (RowX, CGFloat, Int, inout [Ink]) -> Void

    init(pixel: @escaping Sample, row: ((RowX, CGFloat, Int, inout [Ink]) -> Void)? = nil) {
        self.pixel = pixel
        self.row = row ?? { xs, y, count, buffer in
            for i in 0..<count { buffer[i] = pixel(xs.at(i), y) }
        }
    }
}

private func mix(_ a: Ink, _ b: Ink, _ amount: Float) -> Ink {
    a + (b - a) * amount
}

private func zeroRange(_ buffer: inout [Ink], _ start: Int, _ end: Int) {
    if start < end {
        for i in start..<end { buffer[i] = .zero }
    }
}

private final class PictureSpace {
    enum Conversion {
        case unchanged, toSRGB, toP3

        func apply(_ r: Float, _ g: Float, _ b: Float) -> Ink {
            switch self {
            case .unchanged: return Ink(r, g, b, 1)
            case .toSRGB:
                return Ink(1.22494018 * r - 0.22494018 * g, -0.04205695 * r + 1.04205695 * g,
                           -0.01963755 * r - 0.07863605 * g + 1.09827360 * b, 1)
            case .toP3:
                return Ink(0.82246197 * r + 0.17753803 * g, 0.03319420 * r + 0.96680580 * g,
                           0.01708263 * r + 0.07239744 * g + 0.91051993 * b, 1)
            }
        }
    }

    typealias Buffer = (data: Data, conversion: Conversion)
    let output: PlatformColorSpace
    let linear: Bool
    private var inputBytesLeft = PlatformPixels.byteLimit
    private var filterBytesLeft = 64 * 1024 * 1024
    private var filterSamplesLeft = 512 * 1024 * 1024
    private var buffers: [ObjectIdentifier: Buffer] = [:]

    init(output: PlatformColorSpace, linear: Bool) {
        self.output = output
        self.linear = linear
    }

    func reserveFilter(bytes: Int, samples: Int) -> Bool {
        guard bytes <= filterBytesLeft, samples <= filterSamplesLeft else { return false }
        filterBytesLeft -= bytes
        filterSamplesLeft -= samples
        return true
    }

    func buffer(_ image: PlatformImage) -> Buffer? {
        let id = ObjectIdentifier(image.storage)
        if let buffer = buffers[id] { return buffer }
        guard let pixels = image.pixels, let conversion = conversion(from: pixels.colorSpace),
              pixels.premultipliedRGBA.count <= inputBytesLeft else { return nil }
        let buffer: Buffer = (pixels.premultipliedRGBA, conversion)
        inputBytesLeft -= buffer.data.count
        buffers[id] = buffer
        return buffer
    }

    func conversion(from source: PlatformColorSpace) -> Conversion? {
        if source == output, !linear || source == .sRGB || source == .displayP3 { return .unchanged }
        if source == .sRGB, output == .displayP3 { return .toP3 }
        if source == .displayP3, output == .sRGB { return .toSRGB }
        return nil
    }

    static func decode(_ c: Float) -> Float {
        c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
    }

    static func encode(_ c: Float) -> Float {
        if c <= 0 { return 0 }
        if c >= 1 { return 1 }
        return c <= 0.0031308 ? 12.92 * c : 1.055 * pow(c, 1 / 2.4) - 0.055
    }

    static func standardRGB(_ color: PlatformColor) -> PlatformColor? {
        let c = color.components
        guard c.count == 4, c.allSatisfy(\.isFinite) else { return nil }
        if color.space == .sRGB { return color }
        guard color.space == .displayP3 else { return nil }
        let rgb = Conversion.toSRGB.apply(decode(Float(c[0])), decode(Float(c[1])), decode(Float(c[2])))
        return PlatformColor(red: CGFloat(encode(rgb.x)), green: CGFloat(encode(rgb.y)), blue: CGFloat(encode(rgb.z)), alpha: color.alpha)
    }

    static let unit: [Float] = (0...255).map { Float($0) / 255 }
    static let decoded: [Float] = (0...255).map { decode(Float($0) / 255) }

    @inline(__always) static var halfDown: Float { Float(bitPattern: 0x3eff_ffff) }
    @inline(__always) static var encodeMinFloat: Float { Float(bitPattern: 0x3b4d_2e1d) }
    @inline(__always) static var encodeMinBits: UInt32 { 0x3b4d_2e1d }
    @inline(__always) static var encodeMaxBits: UInt32 { 0x3f80_0000 }
    @inline(__always) static var encodeSpanBits: UInt32 { 0x0432_d1e3 }
    @inline(__always) static var encodeBucketShift: UInt32 { 15 }
    @inline(__always) static var encodeScaleShift: UInt32 { 13 }

    static let encodeThreshold: [UInt32] = {
        var thresholds = [UInt32](repeating: UInt32.max, count: 257)
        for k in 0...10 { thresholds[k] = 0 }
        for k in 11...255 {
            var lo = encodeMinBits, hi = encodeMaxBits
            while lo < hi {
                let mid = lo &+ ((hi &- lo) >> 1)
                let v = Int((encode(Float(bitPattern: mid)) * 255).rounded())
                if v < k { lo = mid &+ 1 } else { hi = mid }
            }
            thresholds[k] = lo
        }
        return thresholds
    }()

    static let encodeBucketLo: [UInt8] = {
        let count = Int((encodeSpanBits &+ (1 << encodeBucketShift) &- 1) &>> encodeBucketShift)
        return (0..<count).map { b in
            let loBits = encodeMinBits &+ (UInt32(b) << encodeBucketShift)
            return UInt8(clamping: Int((encode(Float(bitPattern: loBits)) * 255).rounded()))
        }
    }()

    static let encodeBounds: [Float] = {
        let count = Int((encodeSpanBits &+ (1 << encodeScaleShift) &- 1) &>> encodeScaleShift)
        return (0...count).map { b in
            let bits = min(encodeMaxBits, encodeMinBits &+ (UInt32(b) << encodeScaleShift))
            return encode(Float(bitPattern: bits))
        }
    }()

    @inline(__always)
    static func encodeOpaqueByte(_ c: Float, bucketLo: [UInt8], threshold: [UInt32]) -> UInt8 {
        let clamped = min(Float(1.0), max(encodeMinFloat, c))
        let bits = clamped.bitPattern
        let lo = Int(bucketLo[Int((bits &- encodeMinBits) &>> encodeBucketShift)])
        let hiVal = UInt8(lo &+ (bits >= threshold[lo &+ 1] ? 1 : 0))
        let lowVal = UInt8((12.92 * max(Float(0), min(Float(0.0031308), c))) * 255 + halfDown)
        return c > 0.0031308 ? hiVal : lowVal
    }

    @inline(__always)
    static func encodeScaledByte(_ c: Float, _ scale: Float, bounds: [Float]) -> UInt8 {
        let delta = c.bitPattern &- encodeMinBits
        if delta < encodeSpanBits {
            let b = Int(delta &>> encodeScaleShift)
            let lo = UInt32(min(255, bounds[b] * scale) + halfDown)
            let hi = UInt32(min(255, bounds[b + 1] * scale) + halfDown)
            if lo == hi { return UInt8(lo) }
            return UInt8(min(255, encode(c) * scale) + halfDown)
        }
        if c <= 0 { return 0 }
        if c >= 1 { return UInt8(min(255, scale) + halfDown) }
        return UInt8(min(255, (12.92 * c) * scale) + halfDown)
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    @inline(__always)
    static func encodeOpaqueByteSpan(_ c: Float, bucketLo: Span<UInt8>, threshold: Span<UInt32>) -> UInt8 {
        let clamped = min(Float(1.0), max(encodeMinFloat, c))
        let bits = clamped.bitPattern
        let lo = Int(bucketLo[Int((bits &- encodeMinBits) &>> encodeBucketShift)])
        let hiVal = UInt8(lo &+ (bits >= threshold[lo &+ 1] ? 1 : 0))
        let lowVal = UInt8((12.92 * max(Float(0), min(Float(0.0031308), c))) * 255 + halfDown)
        return c > 0.0031308 ? hiVal : lowVal
    }

    @available(macOS 26.0, *)
    @inline(__always)
    static func encodeScaledByteSpan(_ c: Float, _ scale: Float, bounds: Span<Float>) -> UInt8 {
        let delta = c.bitPattern &- encodeMinBits
        if delta < encodeSpanBits {
            let b = Int(delta &>> encodeScaleShift)
            let lo = UInt32(min(255, bounds[b] * scale) + halfDown)
            let hi = UInt32(min(255, bounds[b + 1] * scale) + halfDown)
            if lo == hi { return UInt8(lo) }
            return UInt8(min(255, encode(c) * scale) + halfDown)
        }
        if c <= 0 { return 0 }
        if c >= 1 { return UInt8(min(255, scale) + halfDown) }
        return UInt8(min(255, (12.92 * c) * scale) + halfDown)
    }
    #endif

    func color(_ color: PlatformColor) -> Ink? {
        let c = color.components
        guard let conversion = conversion(from: color.space), c.count == 4, c.allSatisfy({ (0...1).contains($0) }) else { return nil }
        return input(Ink(Float(c[0]), Float(c[1]), Float(c[2]), 1) * Float(c[3]), conversion)
    }

    func input(_ pixel: Ink, _ conversion: Conversion) -> Ink {
        guard linear || conversion != .unchanged, pixel.w > 0 else { return pixel }
        let c = pixel / pixel.w
        let result = conversion.apply(Self.decode(c.x), Self.decode(c.y), Self.decode(c.z))
        if linear { return result * pixel.w }
        return Ink(Self.encode(result.x), Self.encode(result.y), Self.encode(result.z), 1) * pixel.w
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    static func quantizeRowSpan(
        _ line: Span<Ink>, width: Int, linear: Bool,
        bucketLo: Span<UInt8>, threshold: Span<UInt32>, bounds: Span<Float>,
        into raw: inout MutableRawSpan, offset: Int
    ) {
        let upper = Ink(repeating: 255)
        let hd = halfDown
        if !linear {
            for col in 0..<width {
                let c = (line[col] * 255).clamped(lowerBound: .zero, upperBound: upper)
                let p = UInt32(c.x + hd) | (UInt32(c.y + hd) << 8) | (UInt32(c.z + hd) << 16) | (UInt32(c.w + hd) << 24)
                raw.storeBytes(of: p, toByteOffset: offset + col * 4, as: UInt32.self)
            }
            return
        }
        for col in 0..<width {
            let pixel = line[col]
            let p: UInt32
            if pixel.w == 1 {
                let r = encodeOpaqueByteSpan(pixel.x, bucketLo: bucketLo, threshold: threshold)
                let g = encodeOpaqueByteSpan(pixel.y, bucketLo: bucketLo, threshold: threshold)
                let b = encodeOpaqueByteSpan(pixel.z, bucketLo: bucketLo, threshold: threshold)
                p = UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | 0xff00_0000
            } else if pixel.w <= 0 {
                if pixel == .zero {
                    p = 0
                } else {
                    let c = (pixel * 255).clamped(lowerBound: .zero, upperBound: upper)
                    p = UInt32(c.x + hd) | (UInt32(c.y + hd) << 8) | (UInt32(c.z + hd) << 16) | (UInt32(c.w + hd) << 24)
                }
            } else {
                let c = pixel / pixel.w
                let scale = pixel.w * 255
                let r = encodeScaledByteSpan(c.x, scale, bounds: bounds)
                let g = encodeScaledByteSpan(c.y, scale, bounds: bounds)
                let b = encodeScaledByteSpan(c.z, scale, bounds: bounds)
                let a = UInt8(min(255, scale) + hd)
                p = UInt32(r) | (UInt32(g) << 8) | (UInt32(b) << 16) | (UInt32(a) << 24)
            }
            raw.storeBytes(of: p, toByteOffset: offset + col * 4, as: UInt32.self)
        }
    }
    #endif

    static func quantizeRowArray(
        _ line: [Ink], width: Int, linear: Bool,
        bucketLo: [UInt8], threshold: [UInt32], bounds: [Float],
        into output: inout [UInt8], offset: Int
    ) {
        let upper = Ink(repeating: 255)
        let hd = halfDown
        if !linear {
            for col in 0..<width {
                let c = (line[col] * 255).clamped(lowerBound: .zero, upperBound: upper)
                let d = offset + col * 4
                output[d] = UInt8(c.x + hd)
                output[d + 1] = UInt8(c.y + hd)
                output[d + 2] = UInt8(c.z + hd)
                output[d + 3] = UInt8(c.w + hd)
            }
            return
        }
        for col in 0..<width {
            let pixel = line[col]
            let d = offset + col * 4
            if pixel.w == 1 {
                output[d] = encodeOpaqueByte(pixel.x, bucketLo: bucketLo, threshold: threshold)
                output[d + 1] = encodeOpaqueByte(pixel.y, bucketLo: bucketLo, threshold: threshold)
                output[d + 2] = encodeOpaqueByte(pixel.z, bucketLo: bucketLo, threshold: threshold)
                output[d + 3] = 255
            } else if pixel.w <= 0 {
                if pixel != .zero {
                    let c = (pixel * 255).clamped(lowerBound: .zero, upperBound: upper)
                    output[d] = UInt8(c.x + hd)
                    output[d + 1] = UInt8(c.y + hd)
                    output[d + 2] = UInt8(c.z + hd)
                    output[d + 3] = UInt8(c.w + hd)
                }
            } else {
                let c = pixel / pixel.w
                let scale = pixel.w * 255
                output[d] = encodeScaledByte(c.x, scale, bounds: bounds)
                output[d + 1] = encodeScaledByte(c.y, scale, bounds: bounds)
                output[d + 2] = encodeScaledByte(c.z, scale, bounds: bounds)
                output[d + 3] = UInt8(min(255, scale) + hd)
            }
        }
    }
}

private struct PictureBitmap {
    let width: Int
    let height: Int
    let data: Data
    let linear: Bool
    let conversion: PictureSpace.Conversion

    init?(_ image: PlatformImage, space: PictureSpace) {
        width = image.width
        height = image.height
        guard width > 0, height > 0, let buffer = space.buffer(image) else { return nil }
        (data, conversion) = buffer
        guard width <= data.count / 4 / height, width * height * 4 == data.count else { return nil }
        linear = space.linear
    }

    func sampler() -> Sampler {
        let width = width, height = height, data = data, linear = linear, conversion = conversion
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            return Sampler(pixel: { x, y in
                Self.samplePixelSpan(data.span, width: width, height: height, x: x, y: y, linear: linear, conversion: conversion, unit: PictureSpace.unit.span, decoded: PictureSpace.decoded.span)
            }, row: { xs, y, count, buffer in
                guard y >= 0, y < CGFloat(height) else {
                    zeroRange(&buffer, 0, count)
                    return
                }
                let v = max(0, y - 0.5)
                let bottom = Int(v)
                let top = min(bottom + 1, height - 1)
                let dy = Float(v - CGFloat(bottom))
                let botRow = (height - 1 - bottom) * width * 4
                if dy == 0, case let .pixels(origin, offset) = xs, origin == floor(origin), abs(origin) < 1e12 {
                    let startCol = Int(origin) + offset
                    let lo = max(0, -startCol)
                    let hi = min(count, width - startCol)
                    zeroRange(&buffer, 0, min(lo, count))
                    zeroRange(&buffer, max(hi, 0), count)
                    if lo < hi {
                        var dst = buffer.mutableSpan
                        Self.decodeAlignedSpan(data.span, rowOffset: botRow, startCol: startCol, lo: lo, hi: hi, linear: linear, conversion: conversion, unit: PictureSpace.unit.span, decoded: PictureSpace.decoded.span, into: &dst)
                    }
                    return
                }
                let topRow = (height - 1 - top) * width * 4
                var dst = buffer.mutableSpan
                Self.sampleRowSpan(data.span, width: width, botRow: botRow, topRow: topRow, dy: dy, xs: xs, count: count, linear: linear, conversion: conversion, unit: PictureSpace.unit.span, decoded: PictureSpace.decoded.span, into: &dst)
            })
        }
        #endif
        let bytes = [UInt8](data)
        return Sampler(pixel: { x, y in
            sampleGrid(x, y, width: width, height: height) { px, py in
                Self.decodePixelArray(bytes, at: ((height - 1 - py) * width + px) * 4, linear: linear, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded)
            }
        }, row: { xs, y, count, buffer in
            guard y >= 0, y < CGFloat(height) else {
                zeroRange(&buffer, 0, count)
                return
            }
            let v = max(0, y - 0.5)
            let bottom = Int(v)
            let top = min(bottom + 1, height - 1)
            let dy = Float(v - CGFloat(bottom))
            let botRow = (height - 1 - bottom) * width * 4
            if dy == 0, case let .pixels(origin, offset) = xs, origin == floor(origin), abs(origin) < 1e12 {
                let startCol = Int(origin) + offset
                let lo = max(0, -startCol)
                let hi = min(count, width - startCol)
                zeroRange(&buffer, 0, min(lo, count))
                zeroRange(&buffer, max(hi, 0), count)
                if lo < hi {
                    Self.decodeAlignedArray(bytes, rowOffset: botRow, startCol: startCol, lo: lo, hi: hi, linear: linear, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded, into: &buffer)
                }
                return
            }
            let topRow = (height - 1 - top) * width * 4
            Self.sampleRowArray(bytes, width: width, botRow: botRow, topRow: topRow, dy: dy, xs: xs, count: count, linear: linear, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded, into: &buffer)
        })
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func samplePixelSpan(
        _ data: Span<UInt8>, width: Int, height: Int, x: CGFloat, y: CGFloat,
        linear: Bool, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>
    ) -> Ink {
        guard x >= 0, x < CGFloat(width), y >= 0, y < CGFloat(height) else { return .zero }
        let u = max(0, x - 0.5), v = max(0, y - 0.5)
        let left = Int(u), bottom = Int(v)
        let right = min(left + 1, width - 1), top = min(bottom + 1, height - 1)
        let dx = Float(u - CGFloat(left)), dy = Float(v - CGFloat(bottom))
        let botRow = (height - 1 - bottom) * width * 4
        let a = decodePixelSpan(data, at: botRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        if dx == 0, dy == 0 { return a }
        let topRow = (height - 1 - top) * width * 4
        let b = decodePixelSpan(data, at: botRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        let c = decodePixelSpan(data, at: topRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        let d = decodePixelSpan(data, at: topRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        return mix(mix(a, b, dx), mix(c, d, dx), dy)
    }

    @available(macOS 26.0, *)
    private static func decodePixelSpan(
        _ data: Span<UInt8>, at i: Int, linear: Bool, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>
    ) -> Ink {
        let alpha = data[i + 3]
        if alpha == 0 { return .zero }
        if alpha == 255 {
            if linear {
                return conversion.apply(decoded[Int(data[i])], decoded[Int(data[i + 1])], decoded[Int(data[i + 2])])
            }
            if conversion == .unchanged {
                return Ink(unit[Int(data[i])], unit[Int(data[i + 1])], unit[Int(data[i + 2])], 1)
            }
            let result = conversion.apply(decoded[Int(data[i])], decoded[Int(data[i + 1])], decoded[Int(data[i + 2])])
            return Ink(PictureSpace.encode(result.x), PictureSpace.encode(result.y), PictureSpace.encode(result.z), 1)
        }
        let r = min(data[i], alpha), g = min(data[i + 1], alpha), b = min(data[i + 2], alpha)
        let raw = Ink(unit[Int(r)], unit[Int(g)], unit[Int(b)], unit[Int(alpha)])
        if !linear && conversion == .unchanged { return raw }
        let c = raw / raw.w
        let result = conversion.apply(PictureSpace.decode(c.x), PictureSpace.decode(c.y), PictureSpace.decode(c.z))
        if linear { return result * raw.w }
        return Ink(PictureSpace.encode(result.x), PictureSpace.encode(result.y), PictureSpace.encode(result.z), 1) * raw.w
    }

    @available(macOS 26.0, *)
    private static func decodeAlignedSpan(
        _ data: Span<UInt8>, rowOffset: Int, startCol: Int, lo: Int, hi: Int,
        linear: Bool, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>, into dst: inout MutableSpan<Ink>
    ) {
        if !linear && conversion == .unchanged {
            for i in lo..<hi {
                let off = rowOffset + (startCol + i) * 4
                let a = data[off + 3]
                if a == 255 {
                    dst[i] = Ink(unit[Int(data[off])], unit[Int(data[off + 1])], unit[Int(data[off + 2])], 1)
                } else if a == 0 {
                    dst[i] = .zero
                } else {
                    dst[i] = Ink(unit[Int(min(data[off], a))], unit[Int(min(data[off + 1], a))], unit[Int(min(data[off + 2], a))], unit[Int(a)])
                }
            }
            return
        }
        if linear && conversion == .unchanged {
            for i in lo..<hi {
                let off = rowOffset + (startCol + i) * 4
                let a = data[off + 3]
                if a == 255 {
                    dst[i] = Ink(decoded[Int(data[off])], decoded[Int(data[off + 1])], decoded[Int(data[off + 2])], 1)
                } else if a == 0 {
                    dst[i] = .zero
                } else {
                    dst[i] = decodePixelSpan(data, at: off, linear: true, conversion: .unchanged, unit: unit, decoded: decoded)
                }
            }
            return
        }
        for i in lo..<hi {
            dst[i] = decodePixelSpan(data, at: rowOffset + (startCol + i) * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        }
    }

    @available(macOS 26.0, *)
    private static func sampleRowSpan(
        _ data: Span<UInt8>, width: Int, botRow: Int, topRow: Int, dy: Float,
        xs: RowX, count: Int, linear: Bool, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>, into dst: inout MutableSpan<Ink>
    ) {
        let limit = CGFloat(width), maxCol = width - 1
        for i in 0..<count {
            let x = xs.at(i)
            guard x >= 0, x < limit else { dst[i] = .zero; continue }
            let u = max(0, x - 0.5)
            let left = Int(u)
            let right = min(left + 1, maxCol)
            let dx = Float(u - CGFloat(left))
            let a = decodePixelSpan(data, at: botRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
            if dx == 0, dy == 0 {
                dst[i] = a
            } else {
                let b = decodePixelSpan(data, at: botRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                let c = decodePixelSpan(data, at: topRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                let d = decodePixelSpan(data, at: topRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                dst[i] = mix(mix(a, b, dx), mix(c, d, dx), dy)
            }
        }
    }
    #endif

    private static func decodePixelArray(
        _ data: [UInt8], at i: Int, linear: Bool, conversion: PictureSpace.Conversion,
        unit: [Float], decoded: [Float]
    ) -> Ink {
        let alpha = data[i + 3]
        if alpha == 0 { return .zero }
        if alpha == 255 {
            if linear {
                return conversion.apply(decoded[Int(data[i])], decoded[Int(data[i + 1])], decoded[Int(data[i + 2])])
            }
            if conversion == .unchanged {
                return Ink(unit[Int(data[i])], unit[Int(data[i + 1])], unit[Int(data[i + 2])], 1)
            }
            let result = conversion.apply(decoded[Int(data[i])], decoded[Int(data[i + 1])], decoded[Int(data[i + 2])])
            return Ink(PictureSpace.encode(result.x), PictureSpace.encode(result.y), PictureSpace.encode(result.z), 1)
        }
        let r = min(data[i], alpha), g = min(data[i + 1], alpha), b = min(data[i + 2], alpha)
        let raw = Ink(unit[Int(r)], unit[Int(g)], unit[Int(b)], unit[Int(alpha)])
        if !linear && conversion == .unchanged { return raw }
        let c = raw / raw.w
        let result = conversion.apply(PictureSpace.decode(c.x), PictureSpace.decode(c.y), PictureSpace.decode(c.z))
        if linear { return result * raw.w }
        return Ink(PictureSpace.encode(result.x), PictureSpace.encode(result.y), PictureSpace.encode(result.z), 1) * raw.w
    }

    private static func decodeAlignedArray(
        _ data: [UInt8], rowOffset: Int, startCol: Int, lo: Int, hi: Int,
        linear: Bool, conversion: PictureSpace.Conversion,
        unit: [Float], decoded: [Float], into dst: inout [Ink]
    ) {
        if !linear && conversion == .unchanged {
            for i in lo..<hi {
                let off = rowOffset + (startCol + i) * 4
                let a = data[off + 3]
                if a == 255 {
                    dst[i] = Ink(unit[Int(data[off])], unit[Int(data[off + 1])], unit[Int(data[off + 2])], 1)
                } else if a == 0 {
                    dst[i] = .zero
                } else {
                    dst[i] = Ink(unit[Int(min(data[off], a))], unit[Int(min(data[off + 1], a))], unit[Int(min(data[off + 2], a))], unit[Int(a)])
                }
            }
            return
        }
        if linear && conversion == .unchanged {
            for i in lo..<hi {
                let off = rowOffset + (startCol + i) * 4
                let a = data[off + 3]
                if a == 255 {
                    dst[i] = Ink(decoded[Int(data[off])], decoded[Int(data[off + 1])], decoded[Int(data[off + 2])], 1)
                } else if a == 0 {
                    dst[i] = .zero
                } else {
                    dst[i] = decodePixelArray(data, at: off, linear: true, conversion: .unchanged, unit: unit, decoded: decoded)
                }
            }
            return
        }
        for i in lo..<hi {
            dst[i] = decodePixelArray(data, at: rowOffset + (startCol + i) * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
        }
    }

    private static func sampleRowArray(
        _ data: [UInt8], width: Int, botRow: Int, topRow: Int, dy: Float,
        xs: RowX, count: Int, linear: Bool, conversion: PictureSpace.Conversion,
        unit: [Float], decoded: [Float], into dst: inout [Ink]
    ) {
        let limit = CGFloat(width), maxCol = width - 1
        for i in 0..<count {
            let x = xs.at(i)
            guard x >= 0, x < limit else { dst[i] = .zero; continue }
            let u = max(0, x - 0.5)
            let left = Int(u)
            let right = min(left + 1, maxCol)
            let dx = Float(u - CGFloat(left))
            let a = decodePixelArray(data, at: botRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
            if dx == 0, dy == 0 {
                dst[i] = a
            } else {
                let b = decodePixelArray(data, at: botRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                let c = decodePixelArray(data, at: topRow + left * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                let d = decodePixelArray(data, at: topRow + right * 4, linear: linear, conversion: conversion, unit: unit, decoded: decoded)
                dst[i] = mix(mix(a, b, dx), mix(c, d, dx), dy)
            }
        }
    }
}

private func sampleGrid(_ x: CGFloat, _ y: CGFloat, width: Int, height: Int, pixel: (Int, Int) -> Ink) -> Ink {
    guard x >= 0, x < CGFloat(width), y >= 0, y < CGFloat(height) else { return .zero }
    let u = max(0, x - 0.5), v = max(0, y - 0.5)
    let left = Int(u), bottom = Int(v)
    let right = min(left + 1, width - 1), top = min(bottom + 1, height - 1)
    let dx = Float(u - CGFloat(left)), dy = Float(v - CGFloat(bottom))
    let a = pixel(left, bottom)
    if dx == 0, dy == 0 { return a }
    return mix(mix(a, pixel(right, bottom), dx), mix(pixel(left, top), pixel(right, top), dx), dy)
}

private final class Picture: PlatformPicture {
    let extent: CGRect
    private static let maximumNodes = 128
    private static let maximumSide = 16_384
    private static let maximumPixels = 16 * 1024 * 1024
    private static let maximumSamples = 256 * 1024 * 1024
    private let cost: Int
    private let prepare: (PictureSpace) -> Sampler?

    init(_ extent: CGRect, cost: Int = 1, prepare: @escaping (PictureSpace) -> Sampler?) {
        self.extent = extent
        self.cost = min(cost, Self.maximumNodes + 1)
        self.prepare = cost <= Self.maximumNodes ? prepare : { _ in nil }
    }

    static func unavailable(_ extent: CGRect) -> Picture { Picture(extent) { _ in nil } }

    func transformed(by transform: AffineTransform) -> PlatformPicture {
        guard let inverse = transform.inverted(),
              [inverse.m11, inverse.m12, inverse.m21, inverse.m22, inverse.tX, inverse.tY].allSatisfy(\.isFinite) else {
            return Self.unavailable(.missing)
        }
        let bounds: CGRect
        if extent.isUnbounded || extent.isMissing {
            bounds = extent
        } else {
            let rect = extent.normalized
            let corners = [(NSMinX(rect), NSMinY(rect)), (NSMaxX(rect), NSMinY(rect)), (NSMinX(rect), NSMaxY(rect)), (NSMaxX(rect), NSMaxY(rect))]
                .map { transform.transform(CGPoint(x: $0, y: $1)) }
            let x = corners.map(\.x).sorted(), y = corners.map(\.y).sorted()
            bounds = NSMakeRect(x[0], y[0], x[3] - x[0], y[3] - y[0])
        }
        let pureIntShift = inverse.m11 == 1 && inverse.m12 == 0 && inverse.m21 == 0 && inverse.m22 == 1
            && inverse.tX == floor(inverse.tX) && inverse.tY == floor(inverse.tY)
        return Picture(bounds, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let pixel: Sample = { x, y in
                let p = inverse.transform(CGPoint(x: x, y: y))
                return source.pixel(p.x, p.y)
            }
            if pureIntShift {
                let tx = inverse.tX, ty = inverse.tY
                return Sampler(pixel: pixel) { xs, y, count, buffer in
                    if case let .pixels(origin, offset) = xs {
                        source.row(.pixels(origin: origin + tx, offset: offset), y + ty, count, &buffer)
                    } else {
                        for i in 0..<count {
                            let p = inverse.transform(CGPoint(x: xs.at(i), y: y))
                            buffer[i] = source.pixel(p.x, p.y)
                        }
                    }
                }
            }
            return Sampler(pixel: pixel)
        }
    }

    func resized(to size: CGSize) -> PlatformPicture {
        guard !NSEqualSizes(size, extent.size) else { return self }
        let bounds = CGRect(origin: CGPoint(), size: size)
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0,
              extent.size.width != 0, extent.size.height != 0, !extent.isUnbounded else { return Self.unavailable(bounds) }
        let sourceRect = extent.normalized
        let sx = sourceRect.size.width / size.width, sy = sourceRect.size.height / size.height
        return Picture(bounds, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let pixel: Sample = { x, y in
                guard x >= 0, y >= 0, x < size.width, y < size.height else { return .zero }
                return source.pixel(sourceRect.origin.x + x * sx, sourceRect.origin.y + y * sy)
            }
            var scratch = [Ink]()
            return Sampler(pixel: pixel) { xs, y, count, buffer in
                guard y >= 0, y < size.height else { zeroRange(&buffer, 0, count); return }
                if case let .pixels(origin, offset) = xs {
                    var lo = 0
                    while lo < count, origin + CGFloat(offset + lo) + 0.5 < 0 { lo += 1 }
                    var hi = count
                    while hi > lo, origin + CGFloat(offset + hi - 1) + 0.5 >= size.width { hi -= 1 }
                    zeroRange(&buffer, 0, lo)
                    zeroRange(&buffer, hi, count)
                    let spanCount = hi - lo
                    if spanCount > 0 {
                        let syY = sourceRect.origin.y + y * sy
                        if lo == 0 {
                            source.row(.scaledPixels(sourceOrigin: sourceRect.origin.x, origin: origin, offset: offset, scale: sx), syY, spanCount, &buffer)
                        } else {
                            if scratch.count < spanCount { scratch = [Ink](repeating: .zero, count: spanCount) }
                            source.row(.scaledPixels(sourceOrigin: sourceRect.origin.x, origin: origin, offset: offset + lo, scale: sx), syY, spanCount, &scratch)
                            for i in 0..<spanCount { buffer[lo + i] = scratch[i] }
                        }
                    }
                    return
                }
                let syY = sourceRect.origin.y + y * sy
                for i in 0..<count {
                    let x = xs.at(i)
                    buffer[i] = x >= 0 && x < size.width ? source.pixel(sourceRect.origin.x + x * sx, syY) : .zero
                }
            }
        }
    }

    func cropped(to rect: CGRect) -> PlatformPicture {
        let bounds = extent.clipped(to: rect)
        return Picture(bounds, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let pixel: Sample = { x, y in bounds.covers(CGPoint(x: x, y: y)) ? source.pixel(x, y) : .zero }
            let minX = bounds.origin.x, maxX = NSMaxX(bounds), minY = bounds.origin.y, maxY = NSMaxY(bounds)
            var scratch = [Ink]()
            return Sampler(pixel: pixel) { xs, y, count, buffer in
                guard y >= minY, y < maxY else { zeroRange(&buffer, 0, count); return }
                var lo = 0
                while lo < count, xs.at(lo) < minX { lo += 1 }
                var hi = count
                while hi > lo, xs.at(hi - 1) >= maxX { hi -= 1 }
                if lo == 0, hi == count {
                    source.row(xs, y, count, &buffer)
                    return
                }
                zeroRange(&buffer, 0, lo)
                zeroRange(&buffer, hi, count)
                let spanCount = hi - lo
                if spanCount > 0 {
                    if lo == 0 {
                        source.row(xs, y, spanCount, &buffer)
                    } else {
                        if scratch.count < spanCount { scratch = [Ink](repeating: .zero, count: spanCount) }
                        source.row(xs.shifted(by: lo), y, spanCount, &scratch)
                        for i in 0..<spanCount { buffer[lo + i] = scratch[i] }
                    }
                }
            }
        }
    }

    private func combine(_ other: PlatformPicture, _ blend: @escaping (Ink, Ink) -> Ink, rowBlend: @escaping (inout [Ink], [Ink], Int) -> Void) -> Picture {
        let bounds = extent.combined(with: other.extent)
        guard let base = other as? Picture else { return Self.unavailable(bounds) }
        return Picture(bounds, cost: cost + base.cost + 1) { [prepare] space in
            guard let a = prepare(space), let b = base.prepare(space) else { return nil }
            var scratch = [Ink]()
            return Sampler(pixel: { x, y in blend(a.pixel(x, y), b.pixel(x, y)) }) { xs, y, count, buffer in
                if scratch.count < count { scratch = [Ink](repeating: .zero, count: count) }
                a.row(xs, y, count, &buffer)
                b.row(xs, y, count, &scratch)
                rowBlend(&buffer, scratch, count)
            }
        }
    }

    func composited(over base: PlatformPicture) -> PlatformPicture {
        combine(base, { a, b in a + b * (1 - a.w) }) { dst, src, count in
            #if compiler(>=6.4)
            if #available(macOS 26.0, *) {
                var d = dst.mutableSpan
                let s = src.span
                for i in 0..<count {
                    let a = d[i]
                    d[i] = a + s[i] * (1 - a.w)
                }
                return
            }
            #endif
            for i in 0..<count {
                let a = dst[i]
                dst[i] = a + src[i] * (1 - a.w)
            }
        }
    }

    private func mapped(inSRGB: Bool = false, _ transform: @escaping (Ink, Bool) -> Ink) -> Picture {
        Picture(extent, cost: cost + 1) { [prepare] space in
            guard let source = prepare(space) else { return nil }
            let convert = inSRGB && space.linear && space.output == .displayP3
            let linear = space.linear
            let pixel: Sample = { x, y in
                let p = source.pixel(x, y)
                guard p.w > 0 else { return .zero }
                let color = p.w == 1 ? p : p / p.w
                guard convert else {
                    let out = transform(color, linear)
                    return p.w == 1 ? out : out * p.w
                }
                let rgb = PictureSpace.Conversion.toSRGB.apply(color.x, color.y, color.z)
                let result = transform(rgb, linear)
                let out = PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                return p.w == 1 ? out : out * p.w
            }
            return Sampler(pixel: pixel) { xs, y, count, buffer in
                source.row(xs, y, count, &buffer)
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    for i in 0..<count {
                        let p = d[i]
                        guard p.w > 0 else { d[i] = .zero; continue }
                        let color = p.w == 1 ? p : p / p.w
                        if convert {
                            let rgb = PictureSpace.Conversion.toSRGB.apply(color.x, color.y, color.z)
                            let result = transform(rgb, linear)
                            let out = PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                            d[i] = p.w == 1 ? out : out * p.w
                        } else {
                            let out = transform(color, linear)
                            d[i] = p.w == 1 ? out : out * p.w
                        }
                    }
                    return
                }
                #endif
                for i in 0..<count {
                    let p = buffer[i]
                    guard p.w > 0 else { buffer[i] = .zero; continue }
                    let color = p.w == 1 ? p : p / p.w
                    if convert {
                        let rgb = PictureSpace.Conversion.toSRGB.apply(color.x, color.y, color.z)
                        let result = transform(rgb, linear)
                        let out = PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                        buffer[i] = p.w == 1 ? out : out * p.w
                    } else {
                        let out = transform(color, linear)
                        buffer[i] = p.w == 1 ? out : out * p.w
                    }
                }
            }
        }
    }

    private func channels(_ curve: @escaping (Float) -> Float) -> Picture {
        mapped { color, _ in Ink(curve(color.x), curve(color.y), curve(color.z), 1) }
    }

    private func blurred(_ sigma: CGFloat) -> Picture {
        guard sigma != 0 else { return self }
        let bounds = extent.normalized, minX = bounds.origin.x, minY = bounds.origin.y, maxX = NSMaxX(bounds), maxY = NSMaxY(bounds)
        guard !NSIsEmptyRect(bounds), !bounds.isUnbounded, [minX, maxX, minY, maxY].allSatisfy(\.isFinite) else { return Self.unavailable(extent) }
        guard let width = Int(exactly: ceil(bounds.size.width)), let height = Int(exactly: ceil(bounds.size.height)),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels else { return Self.unavailable(extent) }
        return Picture(extent, cost: cost + 1) { [prepare, cost] space in
            guard let kernel = PictureGaussian(width: width, height: height, sigma: sigma, cost: cost, reserve: space.reserveFilter),
                  let source = prepare(space) else { return nil }
            let lastClamped = minX + CGFloat(width - 1) + 0.5 >= maxX
            let rowCount = lastClamped ? width - 1 : width
            let pixels = kernel.apply(sourceWidth: width, sourceHeight: height) { row, buf in
                let sy = min(maxY.nextDown, minY + CGFloat(row) + 0.5)
                if rowCount > 0 { source.row(.pixels(origin: minX), sy, rowCount, &buf) }
                if lastClamped { buf[width - 1] = source.pixel(maxX.nextDown, sy) }
            }
            let step = CGFloat(kernel.step), border = CGFloat(kernel.border)
            let columns = kernel.width, rows = kernel.height
            let pixel: Sample = { x, y in
                guard bounds.covers(CGPoint(x: x, y: y)) else { return .zero }
                return sampleGrid((x - minX) / step + border, (y - minY) / step + border,
                                  width: columns, height: rows) { pixels[$1 * columns + $0] }
            }
            let integerMin = minX == floor(minX) && minY == floor(minY) && abs(minX) < 1e12 && abs(minY) < 1e12
            return Sampler(pixel: pixel) { xs, y, count, buffer in
                guard y >= minY, y < maxY else { zeroRange(&buffer, 0, count); return }
                let gy = (y - minY) / step + border
                guard gy >= 0, gy < CGFloat(rows) else { zeroRange(&buffer, 0, count); return }
                let v = max(0, gy - 0.5)
                let bottom = Int(v)
                let top = min(bottom + 1, rows - 1)
                let dy = Float(v - CGFloat(bottom))
                let botRow = bottom * columns
                if kernel.step == 1, dy == 0, integerMin, case let .pixels(origin, offset) = xs, origin == floor(origin), abs(origin) < 1e12 {
                    let startCol = Int(origin - minX) + offset
                    var lo = max(0, -startCol)
                    var hi = min(count, columns - startCol)
                    while lo < hi, origin + CGFloat(offset + lo) + 0.5 < minX { lo += 1 }
                    while hi > lo, origin + CGFloat(offset + hi - 1) + 0.5 >= maxX { hi -= 1 }
                    zeroRange(&buffer, 0, min(lo, count))
                    zeroRange(&buffer, max(hi, 0), count)
                    if lo < hi {
                        #if compiler(>=6.4)
                        if #available(macOS 26.0, *) {
                            let s = pixels.span
                            var d = buffer.mutableSpan
                            for i in lo..<hi { d[i] = s[botRow + startCol + i] }
                            return
                        }
                        #endif
                        for i in lo..<hi { buffer[i] = pixels[botRow + startCol + i] }
                    }
                    return
                }
                let topRow = top * columns
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    Self.sampleBlurRowSpan(pixels.span, columns: columns, botRow: botRow, topRow: topRow, dy: dy, minX: minX, maxX: maxX, step: step, border: border, xs: xs, count: count, into: &d)
                    return
                }
                #endif
                Self.sampleBlurRowArray(pixels, columns: columns, botRow: botRow, topRow: topRow, dy: dy, minX: minX, maxX: maxX, step: step, border: border, xs: xs, count: count, into: &buffer)
            }
        }
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func sampleBlurRowSpan(
        _ pixels: Span<Ink>, columns: Int, botRow: Int, topRow: Int, dy: Float,
        minX: CGFloat, maxX: CGFloat, step: CGFloat, border: CGFloat,
        xs: RowX, count: Int, into dst: inout MutableSpan<Ink>
    ) {
        let limit = CGFloat(columns), maxCol = columns - 1
        for i in 0..<count {
            let x = xs.at(i)
            guard x >= minX, x < maxX else { dst[i] = .zero; continue }
            let gx = (x - minX) / step + border
            guard gx >= 0, gx < limit else { dst[i] = .zero; continue }
            let u = max(0, gx - 0.5)
            let left = Int(u)
            let right = min(left + 1, maxCol)
            let dx = Float(u - CGFloat(left))
            let a = pixels[botRow + left]
            if dx == 0, dy == 0 {
                dst[i] = a
            } else {
                dst[i] = mix(mix(a, pixels[botRow + right], dx), mix(pixels[topRow + left], pixels[topRow + right], dx), dy)
            }
        }
    }
    #endif

    private static func sampleBlurRowArray(
        _ pixels: [Ink], columns: Int, botRow: Int, topRow: Int, dy: Float,
        minX: CGFloat, maxX: CGFloat, step: CGFloat, border: CGFloat,
        xs: RowX, count: Int, into dst: inout [Ink]
    ) {
        let limit = CGFloat(columns), maxCol = columns - 1
        for i in 0..<count {
            let x = xs.at(i)
            guard x >= minX, x < maxX else { dst[i] = .zero; continue }
            let gx = (x - minX) / step + border
            guard gx >= 0, gx < limit else { dst[i] = .zero; continue }
            let u = max(0, gx - 0.5)
            let left = Int(u)
            let right = min(left + 1, maxCol)
            let dx = Float(u - CGFloat(left))
            let a = pixels[botRow + left]
            if dx == 0, dy == 0 {
                dst[i] = a
            } else {
                dst[i] = mix(mix(a, pixels[botRow + right], dx), mix(pixels[topRow + left], pixels[topRow + right], dx), dy)
            }
        }
    }

    func applying(_ effect: PlatformPictureEffect) -> PlatformPicture {
        switch effect {
        case .blur(let sigma): return blurred(sigma)
        case .encodeSRGB: return channels(PictureSpace.encode)
        case .decodeSRGB: return channels(PictureSpace.decode)
        case let .vignetteAndGrain(vignette, grain):
            guard vignette.isFinite, grain.isFinite else { return Self.unavailable(extent) }
            if vignette == 0, grain <= 0 { return self }
            return Picture(extent, cost: cost + 1) { [prepare, extent] space in
                guard var filter = PictureVignetteAndGrain(extent: extent, vignette: vignette, grain: grain),
                      let source = prepare(space) else { return nil }
                var rowFilter = filter
                return Sampler(pixel: { x, y in filter.apply(source.pixel(x, y), x, y) }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    for i in 0..<count { buffer[i] = rowFilter.apply(buffer[i], xs.at(i), y) }
                }
            }
        case let .temperature(neutral, target):
            guard let balance = PictureWhiteBalance(neutral: neutral, target: target) else { return Self.unavailable(extent) }
            if neutral == target { return self }
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard let source = prepare(space) else { return nil }
                let convert = space.linear && space.output == .displayP3
                let linear = space.linear
                return Sampler(pixel: { x, y in
                    let p = source.pixel(x, y)
                    guard p.w > 0 else { return .zero }
                    let c = p.w == 1 ? p : p / p.w
                    guard convert else {
                        let out = balance.apply(c, linear: linear)
                        return p.w == 1 ? out : out * p.w
                    }
                    let rgb = PictureSpace.Conversion.toSRGB.apply(c.x, c.y, c.z)
                    let result = balance.apply(rgb, linear: linear)
                    let out = PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                    return p.w == 1 ? out : out * p.w
                }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    balance.applyRow(&buffer, count: count, linear: linear, convertP3: convert)
                }
            }
        case let .highlightShadow(highlights, shadows):
            guard highlights.isFinite, shadows.isFinite else { return Self.unavailable(extent) }
            let light = Float(min(1, max(0, highlights))), shade = Float(min(1, max(-1, shadows)))
            if light == 1, shade == 0 { return self }
            let filter = PictureHighlightsAndShadows(highlights: light, shadows: shade)
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard let source = prepare(space) else { return nil }
                let convert = space.linear && space.output == .displayP3
                let linear = space.linear
                return Sampler(pixel: { x, y in
                    let p = source.pixel(x, y)
                    guard p.w > 0 else { return .zero }
                    let c = p.w == 1 ? p : p / p.w
                    guard convert else {
                        let out = filter.apply(c, linear: linear)
                        return p.w == 1 ? out : out * p.w
                    }
                    let rgb = PictureSpace.Conversion.toSRGB.apply(c.x, c.y, c.z)
                    let result = filter.apply(rgb, linear: linear)
                    let out = PictureSpace.Conversion.toP3.apply(result.x, result.y, result.z)
                    return p.w == 1 ? out : out * p.w
                }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    filter.applyRow(&buffer, count: count, linear: linear, convertP3: convert)
                }
            }
        case let .toneCurve(values):
            var points: [Float] = [0, 0.25, 0.5, 0.75, 1]
            for (index, value) in values.prefix(5).enumerated() {
                guard (0...1).contains(value) else { return Self.unavailable(extent) }
                points[index] = Float(value)
            }
            if points == [0, 0.25, 0.5, 0.75, 1] { return self }
            let curve = PictureCurve(points[0], points[1], points[2], points[3], points[4])
            func adjust(_ c: Float) -> Float {
                PictureSpace.decode(min(1, max(0, curve.value(PictureSpace.encode(c)))))
            }
            return mapped(inSRGB: true) { c, _ in Ink(adjust(c.x), adjust(c.y), adjust(c.z), 1) }
        case .adjustments(let values):
            if values.isNeutral { return self }
            return Picture(extent, cost: cost + 1) { [prepare, extent] space in
                guard let filter = PictureAdjustmentFilter(extent: extent, values), let source = prepare(space) else { return nil }
                return Sampler(pixel: { x, y in filter.apply(source.pixel(x, y), x, y) }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    for i in 0..<count { buffer[i] = filter.apply(buffer[i], xs.at(i), y) }
                }
            }
        case let .polynomial(a, b, c, d):
            let (a, b, c, d) = (Float(a), Float(b), Float(c), Float(d))
            guard a.isFinite, b.isFinite, c.isFinite, d.isFinite else { return Self.unavailable(extent) }
            func poly(_ x: Float) -> Float { min(1, max(0, ((d * x + c) * x + b) * x + a)) }
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard let source = prepare(space) else { return nil }
                return Sampler(pixel: { x, y in
                    let p = source.pixel(x, y)
                    guard p.w > 0 else { return .zero }
                    let col = p.w == 1 ? p : p / p.w
                    let out = Ink(poly(col.x), poly(col.y), poly(col.z), 1)
                    return p.w == 1 ? out : out * p.w
                }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    #if compiler(>=6.4)
                    if #available(macOS 26.0, *) {
                        var buf = buffer.mutableSpan
                        for i in 0..<count {
                            let p = buf[i]
                            guard p.w > 0 else { buf[i] = .zero; continue }
                            let col = p.w == 1 ? p : p / p.w
                            let out = Ink(poly(col.x), poly(col.y), poly(col.z), 1)
                            buf[i] = p.w == 1 ? out : out * p.w
                        }
                        return
                    }
                    #endif
                    for i in 0..<count {
                        let p = buffer[i]
                        guard p.w > 0 else { buffer[i] = .zero; continue }
                        let col = p.w == 1 ? p : p / p.w
                        let out = Ink(poly(col.x), poly(col.y), poly(col.z), 1)
                        buffer[i] = p.w == 1 ? out : out * p.w
                    }
                }
            }
        case let .colorControls(brightness, contrast, saturation):
            let lift = Float(brightness), gain = Float(contrast), amount = Float(saturation)
            guard lift.isFinite, gain.isFinite, amount.isFinite else { return Self.unavailable(extent) }
            if lift == 0, gain == 1, amount == 1 { return self }
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard let source = prepare(space) else { return nil }
                let linear = space.linear
                func adjust(_ value: Float, _ gray: Float) -> Float {
                    let saturated = gray + (value - gray) * amount
                    let adjusted = (saturated - 0.5) * gain + 0.5 + lift
                    if linear, adjusted.isFinite { return adjusted }
                    return min(1, max(0, adjusted))
                }
                return Sampler(pixel: { x, y in
                    let p = source.pixel(x, y)
                    guard p.w > 0 else { return .zero }
                    let c = p.w == 1 ? p : p / p.w
                    let gray = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
                    let out = Ink(adjust(c.x, gray), adjust(c.y, gray), adjust(c.z, gray), 1)
                    return p.w == 1 ? out : out * p.w
                }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    #if compiler(>=6.4)
                    if #available(macOS 26.0, *) {
                        var buf = buffer.mutableSpan
                        for i in 0..<count {
                            let p = buf[i]
                            guard p.w > 0 else { buf[i] = .zero; continue }
                            let c = p.w == 1 ? p : p / p.w
                            let gray = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
                            let out = Ink(adjust(c.x, gray), adjust(c.y, gray), adjust(c.z, gray), 1)
                            buf[i] = p.w == 1 ? out : out * p.w
                        }
                        return
                    }
                    #endif
                    for i in 0..<count {
                        let p = buffer[i]
                        guard p.w > 0 else { buffer[i] = .zero; continue }
                        let c = p.w == 1 ? p : p / p.w
                        let gray = 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
                        let out = Ink(adjust(c.x, gray), adjust(c.y, gray), adjust(c.z, gray), 1)
                        buffer[i] = p.w == 1 ? out : out * p.w
                    }
                }
            }
        case let .colorCube(data, dimension):
            return Picture(extent, cost: cost + 1) { [prepare] space in
                guard space.reserveFilter(bytes: data.count, samples: data.count / 16),
                      let cube = PictureColorCube(data, dimension: dimension), let source = prepare(space) else { return nil }
                return Sampler(pixel: { x, y in
                    let pixel = source.pixel(x, y)
                    guard pixel.w > 0 else { return .zero }
                    return cube.lookup(pixel / pixel.w) * pixel.w
                }) { xs, y, count, buffer in
                    source.row(xs, y, count, &buffer)
                    cube.applyRow(&buffer, count: count)
                }
            }
        case let .dissolve(target, amount) where amount.isFinite:
            let t = Float(min(1, max(0, amount)))
            return combine(target, { mix($0, $1, t) }) { dst, src, count in
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = dst.mutableSpan
                    let s = src.span
                    for i in 0..<count { d[i] = mix(d[i], s[i], t) }
                    return
                }
                #endif
                for i in 0..<count { dst[i] = mix(dst[i], src[i], t) }
            }
        case let .maximum(other):
            return combine(other, { a, b in Ink(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w)) }) { dst, src, count in
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = dst.mutableSpan
                    let s = src.span
                    for i in 0..<count {
                        let a = d[i], b = s[i]
                        d[i] = Ink(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w))
                    }
                    return
                }
                #endif
                for i in 0..<count {
                    let a = dst[i], b = src[i]
                    dst[i] = Ink(max(a.x, b.x), max(a.y, b.y), max(a.z, b.z), max(a.w, b.w))
                }
            }
        case let .masked(mask, background, byAlpha):
            let bounds = extent.combined(with: background.extent)
            guard let mask = mask as? Picture, let base = background as? Picture else { return Self.unavailable(bounds) }
            return Picture(bounds, cost: cost + base.cost + mask.cost + 1) { [prepare] space in
                guard let front = prepare(space), let back = base.prepare(space), let coverage = mask.prepare(space) else { return nil }
                var maskBuf = [Ink]()
                var otherBuf = [Ink]()
                return Sampler(pixel: { x, y in
                    let m = coverage.pixel(x, y)
                    let t = byAlpha ? m.w : 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
                    if t <= 0 { return back.pixel(x, y) }
                    if t >= 1 { return front.pixel(x, y) }
                    return mix(back.pixel(x, y), front.pixel(x, y), t)
                }) { xs, y, count, buffer in
                    if maskBuf.count < count { maskBuf = [Ink](repeating: .zero, count: count) }
                    coverage.row(xs, y, count, &maskBuf)
                    var anyFront = false, anyBack = false
                    for i in 0..<count {
                        let m = maskBuf[i]
                        let t = byAlpha ? m.w : 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
                        if t > 0 { anyFront = true }
                        if t < 1 { anyBack = true }
                        if anyFront && anyBack { break }
                    }
                    if !anyFront {
                        back.row(xs, y, count, &buffer)
                        return
                    }
                    if !anyBack {
                        front.row(xs, y, count, &buffer)
                        return
                    }
                    if otherBuf.count < count { otherBuf = [Ink](repeating: .zero, count: count) }
                    back.row(xs, y, count, &buffer)
                    front.row(xs, y, count, &otherBuf)
                    #if compiler(>=6.4)
                    if #available(macOS 26.0, *) {
                        var d = buffer.mutableSpan
                        let mSpan = maskBuf.span, fSpan = otherBuf.span
                        for i in 0..<count {
                            let m = mSpan[i]
                            let t = byAlpha ? m.w : 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
                            if t >= 1 {
                                d[i] = fSpan[i]
                            } else if t > 0 {
                                d[i] = mix(d[i], fSpan[i], t)
                            }
                        }
                        return
                    }
                    #endif
                    for i in 0..<count {
                        let m = maskBuf[i]
                        let t = byAlpha ? m.w : 0.2126 * m.x + 0.7152 * m.y + 0.0722 * m.z
                        if t >= 1 {
                            buffer[i] = otherBuf[i]
                        } else if t > 0 {
                            buffer[i] = mix(buffer[i], otherBuf[i], t)
                        }
                    }
                }
            }
        default: return Self.unavailable(extent)
        }
    }

    private final class Enhancement: PlatformPictureEnhancer {
        private let correction: PictureEnhancement

        init(_ correction: PictureEnhancement) { self.correction = correction }

        func enhance(_ picture: PlatformPicture) -> PlatformPicture {
            guard let source = picture as? Picture else { return picture }
            return source.mapped { [correction] color, _ in correction.apply(color) }
        }
    }

    func enhancer() -> PlatformPictureEnhancer? {
        let size = extent.size
        guard !extent.isUnbounded, size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        let scale = min(1, CGFloat(PictureEnhancement.sampleSide) / max(size.width, size.height))
        let sample = resized(to: CGSize(width: max(1, (size.width * scale).rounded()), height: max(1, (size.height * scale).rounded())))
        let renderer = PictureRenderer(output: .sRGB, linear: false)
        guard let image = renderer.image(sample, in: sample.extent),
              let correction = PictureEnhancement(image, encode: PictureSpace.encode, decode: PictureSpace.decode) else { return nil }
        return Enhancement(correction)
    }

    func render(in rect: CGRect, space: PictureSpace) -> PlatformImage? {
        guard rect.size.width > 0, rect.size.height > 0, !rect.isUnbounded,
              rect.origin.x.isFinite, rect.origin.y.isFinite, NSMaxX(rect).isFinite, NSMaxY(rect).isFinite else { return nil }
        let bounds = NSIntegralRect(rect)
        guard let width = Int(exactly: bounds.size.width), let height = Int(exactly: bounds.size.height),
              (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height),
              width * height <= Self.maximumPixels, width * height <= Self.maximumSamples / cost,
              let source = prepare(space) else { return nil }
        var line = [Ink](repeating: .zero, count: width)
        let rowX = RowX.pixels(origin: bounds.origin.x)
        let topY = NSMaxY(bounds)
        let linear = space.linear
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var output = Data(count: width * height * 4)
            do {
                var dst = output.mutableSpan
                var raw = dst.mutableBytes
                let bucketLo = PictureSpace.encodeBucketLo.span
                let threshold = PictureSpace.encodeThreshold.span
                let encodeBounds = PictureSpace.encodeBounds.span
                for row in 0..<height {
                    source.row(rowX, topY - CGFloat(row) - 0.5, width, &line)
                    PictureSpace.quantizeRowSpan(line.span, width: width, linear: linear, bucketLo: bucketLo, threshold: threshold, bounds: encodeBounds, into: &raw, offset: row * width * 4)
                }
            }
            return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: output, colorSpace: space.output))
        }
        #endif
        var output = [UInt8](repeating: 0, count: width * height * 4)
        let bucketLo = PictureSpace.encodeBucketLo
        let threshold = PictureSpace.encodeThreshold
        let encodeBounds = PictureSpace.encodeBounds
        for row in 0..<height {
            source.row(rowX, topY - CGFloat(row) - 0.5, width, &line)
            PictureSpace.quantizeRowArray(line, width: width, linear: linear, bucketLo: bucketLo, threshold: threshold, bounds: encodeBounds, into: &output, offset: row * width * 4)
        }
        return PlatformImage(width: width, height: height, pixels: PlatformPixels(premultipliedRGBA: Data(output), colorSpace: space.output))
    }
}

private final class PictureRenderer: PlatformPictureRenderer {
    let output: PlatformColorSpace
    let linear: Bool

    init(output: PlatformColorSpace, linear: Bool) {
        self.output = output
        self.linear = linear
    }

    func image(_ picture: PlatformPicture, in rect: CGRect) -> PlatformImage? {
        (picture as? Picture)?.render(in: rect, space: PictureSpace(output: output, linear: linear))
    }

    func draw(_ picture: PlatformPicture, into nativeBuffer: AnyObject) -> Bool { false }
}

extension PlatformPixels {
    func converted(to target: PlatformColorSpace) -> PlatformPixels? {
        if colorSpace == target { return self }
        let space = PictureSpace(output: target, linear: true)
        guard let conversion = space.conversion(from: colorSpace), premultipliedRGBA.count <= Self.byteLimit,
              premultipliedRGBA.count.isMultiple(of: 4) else { return nil }
        if conversion == .unchanged { return PlatformPixels(premultipliedRGBA: premultipliedRGBA, colorSpace: target) }
        #if compiler(>=6.4) && _endian(little)
        if #available(macOS 26.0, *) {
            var output = Data(count: premultipliedRGBA.count)
            do {
                var dst = output.mutableSpan
                Self.convertSpan(premultipliedRGBA.span, conversion: conversion, unit: PictureSpace.unit.span, decoded: PictureSpace.decoded.span, bucketLo: PictureSpace.encodeBucketLo.span, threshold: PictureSpace.encodeThreshold.span, bounds: PictureSpace.encodeBounds.span, into: &dst)
            }
            return PlatformPixels(premultipliedRGBA: output, colorSpace: target)
        }
        #endif
        let source = [UInt8](premultipliedRGBA)
        var output = [UInt8](repeating: 0, count: source.count)
        Self.convertArray(source, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded, bucketLo: PictureSpace.encodeBucketLo, threshold: PictureSpace.encodeThreshold, bounds: PictureSpace.encodeBounds, into: &output)
        return PlatformPixels(premultipliedRGBA: Data(output), colorSpace: target)
    }

    func averageColor(in target: PlatformColorSpace) -> PlatformColor? {
        let count = premultipliedRGBA.count / 4
        guard count > 0, premultipliedRGBA.count <= Self.byteLimit, premultipliedRGBA.count.isMultiple(of: 4) else { return nil }
        let space = PictureSpace(output: target, linear: true)
        guard let conversion = space.conversion(from: colorSpace) else { return nil }
        let sums: (Int, Int, Int)
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            sums = Self.averageSpan(premultipliedRGBA.span, count: count, conversion: conversion, unit: PictureSpace.unit.span, decoded: PictureSpace.decoded.span, bucketLo: PictureSpace.encodeBucketLo.span, threshold: PictureSpace.encodeThreshold.span, bounds: PictureSpace.encodeBounds.span)
        } else {
            let source = [UInt8](premultipliedRGBA)
            sums = Self.averageArray(source, count: count, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded, bucketLo: PictureSpace.encodeBucketLo, threshold: PictureSpace.encodeThreshold, bounds: PictureSpace.encodeBounds)
        }
        #else
        let source = [UInt8](premultipliedRGBA)
        sums = Self.averageArray(source, count: count, conversion: conversion, unit: PictureSpace.unit, decoded: PictureSpace.decoded, bucketLo: PictureSpace.encodeBucketLo, threshold: PictureSpace.encodeThreshold, bounds: PictureSpace.encodeBounds)
        #endif
        return PlatformColor(space: target, components: [CGFloat(sums.0 / count) / 255, CGFloat(sums.1 / count) / 255, CGFloat(sums.2 / count) / 255, 1])
    }

    #if compiler(>=6.4) && _endian(little)
    @available(macOS 26.0, *)
    private static func convertSpan(
        _ src: Span<UInt8>, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>, bucketLo: Span<UInt8>, threshold: Span<UInt32>, bounds: Span<Float>,
        into dst: inout MutableSpan<UInt8>
    ) {
        var raw = dst.mutableBytes
        let count = src.count
        var i = 0
        if conversion == .toSRGB {
            while i < count {
                let a = src[i + 3]
                if a == 255 {
                    let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                    let br = PictureSpace.encodeOpaqueByteSpan(1.22494018 * r - 0.22494018 * g, bucketLo: bucketLo, threshold: threshold)
                    let bg = PictureSpace.encodeOpaqueByteSpan(-0.04205695 * r + 1.04205695 * g, bucketLo: bucketLo, threshold: threshold)
                    let bb = PictureSpace.encodeOpaqueByteSpan(-0.01963755 * r - 0.07863605 * g + 1.09827360 * b, bucketLo: bucketLo, threshold: threshold)
                    raw.storeBytes(of: UInt32(br) | (UInt32(bg) << 8) | (UInt32(bb) << 16) | 0xff00_0000, toByteOffset: i, as: UInt32.self)
                } else if a > 0 {
                    let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                    let af = unit[Int(a)]
                    let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                    let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                    let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                    let scale = af * 255
                    let orByte = PictureSpace.encodeScaledByteSpan(1.22494018 * r - 0.22494018 * g, scale, bounds: bounds)
                    let ogByte = PictureSpace.encodeScaledByteSpan(-0.04205695 * r + 1.04205695 * g, scale, bounds: bounds)
                    let obByte = PictureSpace.encodeScaledByteSpan(-0.01963755 * r - 0.07863605 * g + 1.09827360 * b, scale, bounds: bounds)
                    raw.storeBytes(of: UInt32(orByte) | (UInt32(ogByte) << 8) | (UInt32(obByte) << 16) | (UInt32(a) << 24), toByteOffset: i, as: UInt32.self)
                }
                i += 4
            }
            return
        }
        while i < count {
            let a = src[i + 3]
            if a == 255 {
                let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                let br = PictureSpace.encodeOpaqueByteSpan(0.82246197 * r + 0.17753803 * g, bucketLo: bucketLo, threshold: threshold)
                let bg = PictureSpace.encodeOpaqueByteSpan(0.03319420 * r + 0.96680580 * g, bucketLo: bucketLo, threshold: threshold)
                let bb = PictureSpace.encodeOpaqueByteSpan(0.01708263 * r + 0.07239744 * g + 0.91051993 * b, bucketLo: bucketLo, threshold: threshold)
                raw.storeBytes(of: UInt32(br) | (UInt32(bg) << 8) | (UInt32(bb) << 16) | 0xff00_0000, toByteOffset: i, as: UInt32.self)
            } else if a > 0 {
                let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                let af = unit[Int(a)]
                let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                let scale = af * 255
                let orByte = PictureSpace.encodeScaledByteSpan(0.82246197 * r + 0.17753803 * g, scale, bounds: bounds)
                let ogByte = PictureSpace.encodeScaledByteSpan(0.03319420 * r + 0.96680580 * g, scale, bounds: bounds)
                let obByte = PictureSpace.encodeScaledByteSpan(0.01708263 * r + 0.07239744 * g + 0.91051993 * b, scale, bounds: bounds)
                raw.storeBytes(of: UInt32(orByte) | (UInt32(ogByte) << 8) | (UInt32(obByte) << 16) | (UInt32(a) << 24), toByteOffset: i, as: UInt32.self)
            }
            i += 4
        }
    }
    #endif

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func averageSpan(
        _ src: Span<UInt8>, count: Int, conversion: PictureSpace.Conversion,
        unit: Span<Float>, decoded: Span<Float>, bucketLo: Span<UInt8>, threshold: Span<UInt32>, bounds: Span<Float>
    ) -> (Int, Int, Int) {
        var sr = count / 2, sg = count / 2, sb = count / 2
        let length = src.count
        var i = 0
        if conversion == .unchanged {
            while i < length {
                let a = src[i + 3]
                sr &+= Int(min(src[i], a))
                sg &+= Int(min(src[i + 1], a))
                sb &+= Int(min(src[i + 2], a))
                i += 4
            }
            return (sr, sg, sb)
        }
        if conversion == .toSRGB {
            while i < length {
                let a = src[i + 3]
                if a == 255 {
                    let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                    sr &+= Int(PictureSpace.encodeOpaqueByteSpan(1.22494018 * r - 0.22494018 * g, bucketLo: bucketLo, threshold: threshold))
                    sg &+= Int(PictureSpace.encodeOpaqueByteSpan(-0.04205695 * r + 1.04205695 * g, bucketLo: bucketLo, threshold: threshold))
                    sb &+= Int(PictureSpace.encodeOpaqueByteSpan(-0.01963755 * r - 0.07863605 * g + 1.09827360 * b, bucketLo: bucketLo, threshold: threshold))
                } else if a > 0 {
                    let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                    let af = unit[Int(a)]
                    let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                    let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                    let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                    let scale = af * 255
                    sr &+= Int(min(PictureSpace.encodeScaledByteSpan(1.22494018 * r - 0.22494018 * g, scale, bounds: bounds), a))
                    sg &+= Int(min(PictureSpace.encodeScaledByteSpan(-0.04205695 * r + 1.04205695 * g, scale, bounds: bounds), a))
                    sb &+= Int(min(PictureSpace.encodeScaledByteSpan(-0.01963755 * r - 0.07863605 * g + 1.09827360 * b, scale, bounds: bounds), a))
                }
                i += 4
            }
            return (sr, sg, sb)
        }
        while i < length {
            let a = src[i + 3]
            if a == 255 {
                let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                sr &+= Int(PictureSpace.encodeOpaqueByteSpan(0.82246197 * r + 0.17753803 * g, bucketLo: bucketLo, threshold: threshold))
                sg &+= Int(PictureSpace.encodeOpaqueByteSpan(0.03319420 * r + 0.96680580 * g, bucketLo: bucketLo, threshold: threshold))
                sb &+= Int(PictureSpace.encodeOpaqueByteSpan(0.01708263 * r + 0.07239744 * g + 0.91051993 * b, bucketLo: bucketLo, threshold: threshold))
            } else if a > 0 {
                let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                let af = unit[Int(a)]
                let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                let scale = af * 255
                sr &+= Int(min(PictureSpace.encodeScaledByteSpan(0.82246197 * r + 0.17753803 * g, scale, bounds: bounds), a))
                sg &+= Int(min(PictureSpace.encodeScaledByteSpan(0.03319420 * r + 0.96680580 * g, scale, bounds: bounds), a))
                sb &+= Int(min(PictureSpace.encodeScaledByteSpan(0.01708263 * r + 0.07239744 * g + 0.91051993 * b, scale, bounds: bounds), a))
            }
            i += 4
        }
        return (sr, sg, sb)
    }
    #endif

    private static func convertArray(
        _ src: [UInt8], conversion: PictureSpace.Conversion,
        unit: [Float], decoded: [Float], bucketLo: [UInt8], threshold: [UInt32], bounds: [Float],
        into dst: inout [UInt8]
    ) {
        let count = src.count
        let toSRGB = conversion == .toSRGB
        var i = 0
        while i < count {
            let a = src[i + 3]
            if a == 255 {
                let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                let outR, outG, outB: Float
                if toSRGB {
                    outR = 1.22494018 * r - 0.22494018 * g
                    outG = -0.04205695 * r + 1.04205695 * g
                    outB = -0.01963755 * r - 0.07863605 * g + 1.09827360 * b
                } else {
                    outR = 0.82246197 * r + 0.17753803 * g
                    outG = 0.03319420 * r + 0.96680580 * g
                    outB = 0.01708263 * r + 0.07239744 * g + 0.91051993 * b
                }
                dst[i] = PictureSpace.encodeOpaqueByte(outR, bucketLo: bucketLo, threshold: threshold)
                dst[i + 1] = PictureSpace.encodeOpaqueByte(outG, bucketLo: bucketLo, threshold: threshold)
                dst[i + 2] = PictureSpace.encodeOpaqueByte(outB, bucketLo: bucketLo, threshold: threshold)
                dst[i + 3] = 255
            } else if a > 0 {
                let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                let af = unit[Int(a)]
                let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                let outR, outG, outB: Float
                if toSRGB {
                    outR = 1.22494018 * r - 0.22494018 * g
                    outG = -0.04205695 * r + 1.04205695 * g
                    outB = -0.01963755 * r - 0.07863605 * g + 1.09827360 * b
                } else {
                    outR = 0.82246197 * r + 0.17753803 * g
                    outG = 0.03319420 * r + 0.96680580 * g
                    outB = 0.01708263 * r + 0.07239744 * g + 0.91051993 * b
                }
                let scale = af * 255
                dst[i] = PictureSpace.encodeScaledByte(outR, scale, bounds: bounds)
                dst[i + 1] = PictureSpace.encodeScaledByte(outG, scale, bounds: bounds)
                dst[i + 2] = PictureSpace.encodeScaledByte(outB, scale, bounds: bounds)
                dst[i + 3] = a
            }
            i += 4
        }
    }

    private static func averageArray(
        _ src: [UInt8], count: Int, conversion: PictureSpace.Conversion,
        unit: [Float], decoded: [Float], bucketLo: [UInt8], threshold: [UInt32], bounds: [Float]
    ) -> (Int, Int, Int) {
        var sr = count / 2, sg = count / 2, sb = count / 2
        let length = src.count
        var i = 0
        if conversion == .unchanged {
            while i < length {
                let a = src[i + 3]
                sr &+= Int(min(src[i], a))
                sg &+= Int(min(src[i + 1], a))
                sb &+= Int(min(src[i + 2], a))
                i += 4
            }
            return (sr, sg, sb)
        }
        let toSRGB = conversion == .toSRGB
        while i < length {
            let a = src[i + 3]
            if a == 255 {
                let r = decoded[Int(src[i])], g = decoded[Int(src[i + 1])], b = decoded[Int(src[i + 2])]
                let outR, outG, outB: Float
                if toSRGB {
                    outR = 1.22494018 * r - 0.22494018 * g
                    outG = -0.04205695 * r + 1.04205695 * g
                    outB = -0.01963755 * r - 0.07863605 * g + 1.09827360 * b
                } else {
                    outR = 0.82246197 * r + 0.17753803 * g
                    outG = 0.03319420 * r + 0.96680580 * g
                    outB = 0.01708263 * r + 0.07239744 * g + 0.91051993 * b
                }
                sr &+= Int(PictureSpace.encodeOpaqueByte(outR, bucketLo: bucketLo, threshold: threshold))
                sg &+= Int(PictureSpace.encodeOpaqueByte(outG, bucketLo: bucketLo, threshold: threshold))
                sb &+= Int(PictureSpace.encodeOpaqueByte(outB, bucketLo: bucketLo, threshold: threshold))
            } else if a > 0 {
                let rb = min(src[i], a), gb = min(src[i + 1], a), bb = min(src[i + 2], a)
                let af = unit[Int(a)]
                let r = rb == 0 ? 0 : (rb == a ? decoded[255] : PictureSpace.decode(unit[Int(rb)] / af))
                let g = gb == 0 ? 0 : (gb == a ? decoded[255] : PictureSpace.decode(unit[Int(gb)] / af))
                let b = bb == 0 ? 0 : (bb == a ? decoded[255] : PictureSpace.decode(unit[Int(bb)] / af))
                let outR, outG, outB: Float
                if toSRGB {
                    outR = 1.22494018 * r - 0.22494018 * g
                    outG = -0.04205695 * r + 1.04205695 * g
                    outB = -0.01963755 * r - 0.07863605 * g + 1.09827360 * b
                } else {
                    outR = 0.82246197 * r + 0.17753803 * g
                    outG = 0.03319420 * r + 0.96680580 * g
                    outB = 0.01708263 * r + 0.07239744 * g + 0.91051993 * b
                }
                let scale = af * 255
                sr &+= Int(min(PictureSpace.encodeScaledByte(outR, scale, bounds: bounds), a))
                sg &+= Int(min(PictureSpace.encodeScaledByte(outG, scale, bounds: bounds), a))
                sb &+= Int(min(PictureSpace.encodeScaledByte(outB, scale, bounds: bounds), a))
            }
            i += 4
        }
        return (sr, sg, sb)
    }
}

public extension PlatformColor {
    func convertedToSRGB() -> PlatformColor? { PictureSpace.standardRGB(self) }
}

final class HeadlessPictures: PlatformPictures {
    func picture(_ image: PlatformImage) -> PlatformPicture {
        Picture(NSMakeRect(0, 0, CGFloat(image.width), CGFloat(image.height))) { space in
            guard let bitmap = PictureBitmap(image, space: space) else { return nil }
            return bitmap.sampler()
        }
    }

    func picture(ofNative source: AnyObject) -> PlatformPicture? { PlatformImage(memory: source).map(picture) }

    func color(_ color: PlatformColor) -> PlatformPicture {
        Picture(.unbounded) { space in
            guard let ink = space.color(color) else { return nil }
            return Sampler(pixel: { _, _ in ink }) { _, _, count, buffer in
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    for i in 0..<count { d[i] = ink }
                    return
                }
                #endif
                for i in 0..<count { buffer[i] = ink }
            }
        }
    }

    func linearGradient(_ colors: (PlatformColor, PlatformColor), from start: CGPoint, to end: CGPoint) -> PlatformPicture {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = hypot(dx, dy)
        guard length.isFinite, length > 0 else { return Picture.unavailable(.unbounded) }
        let nx = dx / length, ny = dy / length
        return Picture(.unbounded) { space in
            guard let a = space.color(colors.0), let b = space.color(colors.1) else { return nil }
            let delta = b - a
            return Sampler(pixel: { x, y in
                let f = ((x - start.x) * nx + (y - start.y) * ny) / length
                return a + delta * Float(min(1, max(0, f)))
            }) { xs, y, count, buffer in
                let yTerm = (y - start.y) * ny
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    if case let .pixels(origin, offset) = xs {
                        for i in 0..<count {
                            let f = (((origin + CGFloat(offset + i) + 0.5) - start.x) * nx + yTerm) / length
                            d[i] = a + delta * Float(min(1, max(0, f)))
                        }
                    } else {
                        for i in 0..<count {
                            let f = ((xs.at(i) - start.x) * nx + yTerm) / length
                            d[i] = a + delta * Float(min(1, max(0, f)))
                        }
                    }
                    return
                }
                #endif
                for i in 0..<count {
                    let f = ((xs.at(i) - start.x) * nx + yTerm) / length
                    buffer[i] = a + delta * Float(min(1, max(0, f)))
                }
            }
        }
    }

    func radialGradient(_ colors: (PlatformColor, PlatformColor), center: CGPoint, radii: (CGFloat, CGFloat)) -> PlatformPicture {
        guard center.x.isFinite, center.y.isFinite, radii.0 >= 0, radii.1.isFinite, radii.1 > radii.0 else {
            return Picture.unavailable(.unbounded)
        }
        let span = radii.1 - radii.0
        return Picture(.unbounded) { space in
            guard let a = space.color(colors.0), let b = space.color(colors.1) else { return nil }
            let delta = b - a
            return Sampler(pixel: { x, y in
                let f = (hypot(x - center.x, y - center.y) - radii.0) / span
                return a + delta * Float(min(1, max(0, f)))
            }) { xs, y, count, buffer in
                let dy = y - center.y
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    if case let .pixels(origin, offset) = xs {
                        for i in 0..<count {
                            let f = (hypot((origin + CGFloat(offset + i) + 0.5) - center.x, dy) - radii.0) / span
                            d[i] = a + delta * Float(min(1, max(0, f)))
                        }
                    } else {
                        for i in 0..<count {
                            let f = (hypot(xs.at(i) - center.x, dy) - radii.0) / span
                            d[i] = a + delta * Float(min(1, max(0, f)))
                        }
                    }
                    return
                }
                #endif
                for i in 0..<count {
                    let f = (hypot(xs.at(i) - center.x, dy) - radii.0) / span
                    buffer[i] = a + delta * Float(min(1, max(0, f)))
                }
            }
        }
    }

    func roundedRect(_ rect: CGRect, radius: CGFloat, color: PlatformColor) -> PlatformPicture {
        Picture(rect) { space in
            let rect = rect.normalized
            guard let ink = space.color(color), !NSIsEmptyRect(rect), !rect.isUnbounded, radius.isFinite, radius >= 0 else { return nil }
            let r = min(radius, min(rect.size.width, rect.size.height) / 2)
            let w = rect.size.width / 2 - r, h = rect.size.height / 2 - r
            let midX = NSMidX(rect), midY = NSMidY(rect)
            let minX = rect.origin.x, maxX = NSMaxX(rect), minY = rect.origin.y, maxY = NSMaxY(rect)
            let innerLimit = r - 0.5
            return Sampler(pixel: { x, y in
                guard rect.covers(CGPoint(x: x, y: y)) else { return .zero }
                let dx = abs(x - midX) - w, dy = abs(y - midY) - h
                if (dx <= 0 || dy <= 0) && max(dx, dy) <= innerLimit { return ink }
                let distance = hypot(max(dx, 0), max(dy, 0)) + min(max(dx, dy), 0) - r
                return ink * Float(min(1, max(0, 0.5 - distance)))
            }) { xs, y, count, buffer in
                guard y >= minY, y < maxY else { zeroRange(&buffer, 0, count); return }
                let dy = abs(y - midY) - h
                let dyInside = dy <= innerLimit
                let dyNonPos = dy <= 0
                let dyPos = max(dy, 0)
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var d = buffer.mutableSpan
                    if case let .pixels(origin, offset) = xs {
                        for i in 0..<count {
                            let x = origin + CGFloat(offset + i) + 0.5
                            guard x >= minX, x < maxX else { d[i] = .zero; continue }
                            let dx = abs(x - midX) - w
                            if (dx <= 0 || dyNonPos) && dx <= innerLimit && dyInside {
                                d[i] = ink
                            } else {
                                let distance = hypot(max(dx, 0), dyPos) + min(max(dx, dy), 0) - r
                                d[i] = ink * Float(min(1, max(0, 0.5 - distance)))
                            }
                        }
                    } else {
                        for i in 0..<count {
                            let x = xs.at(i)
                            guard x >= minX, x < maxX else { d[i] = .zero; continue }
                            let dx = abs(x - midX) - w
                            if (dx <= 0 || dyNonPos) && dx <= innerLimit && dyInside {
                                d[i] = ink
                            } else {
                                let distance = hypot(max(dx, 0), dyPos) + min(max(dx, dy), 0) - r
                                d[i] = ink * Float(min(1, max(0, 0.5 - distance)))
                            }
                        }
                    }
                    return
                }
                #endif
                for i in 0..<count {
                    let x = xs.at(i)
                    guard x >= minX, x < maxX else { buffer[i] = .zero; continue }
                    let dx = abs(x - midX) - w
                    if (dx <= 0 || dyNonPos) && dx <= innerLimit && dyInside {
                        buffer[i] = ink
                    } else {
                        let distance = hypot(max(dx, 0), dyPos) + min(max(dx, dy), 0) - r
                        buffer[i] = ink * Float(min(1, max(0, 0.5 - distance)))
                    }
                }
            }
        }
    }

    func renderer(managesColor: Bool, keepsIntermediates: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: .sRGB, linear: managesColor)
    }

    func renderer(matching image: PlatformImage, blendsInLinearLight: Bool) -> PlatformPictureRenderer {
        PictureRenderer(output: image.pixels?.colorSpace ?? .sRGB, linear: blendsInLinearLight)
    }
}
