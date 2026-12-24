import Foundation

private struct Stripe8 {
    var v0, v1, v2, v3, v4, v5, v6, v7: SIMD4<Float>
    static let zero = Stripe8(v0: .zero, v1: .zero, v2: .zero, v3: .zero, v4: .zero, v5: .zero, v6: .zero, v7: .zero)
}

struct PictureGaussian {
    let width: Int
    let height: Int
    let step: Int
    let border: Int
    let weights: [Float]

    init?(width: Int, height: Int, sigma: CGFloat, cost: Int, reserve: (Int, Int) -> Bool) {
        guard sigma > 0, sigma <= 128 else { return nil }
        func padding(_ step: Int) -> Int {
            step == 1 ? 0 : (step == 2 ? 1 : 2)
        }
        func fits(_ step: Int) -> Bool {
            let scaled = sigma / CGFloat(step)
            guard scaled <= 64, step == 1 || scaled >= 1.5 else { return false }
            let edges = 2 * padding(step)
            let columns = (width + step - 1) / step + edges
            let rows = (height + step - 1) / step + edges
            let count = rows * columns
            let samples = step == 1 ? count : (rows + 1) * (columns + 1) * step * step
            let work = samples * cost + count * 2 * (1 + Int(ceil(3 * scaled)))
            return reserve(count * MemoryLayout<SIMD4<Float>>.stride, work)
        }
        guard let step = [1, 2, 4, 8, 16].first(where: fits) else { return nil }
        self.step = step
        border = padding(step)
        self.width = (width + step - 1) / step + 2 * border
        self.height = (height + step - 1) / step + 2 * border
        let resamplingVariance = Double(4 * step * step - 1) / 12
        let scaled = step == 1 ? Double(sigma) : sqrt(Double(sigma * sigma) - resamplingVariance) / Double(step)
        let radius = Int(ceil(3 * scaled))
        let taps = (0...radius).map { offset in
            let x = Double(offset) / scaled
            return exp(-0.5 * x * x)
        }
        let total = 1 + 2 * taps.dropFirst().reduce(0, +)
        weights = taps.map { Float($0 / total) }
    }

    func apply(pixel: (Int, Int) -> SIMD4<Float>) -> [SIMD4<Float>] {
        let radius = weights.count - 1
        var output = [SIMD4<Float>](repeating: .zero, count: width * height)
        var line = [SIMD4<Float>](repeating: .zero, count: width + 2 * radius)
        if step > 1 { downsample(pixel: pixel, into: &output) }
        for y in 0..<height {
            if step == 1 {
                for x in 0..<width { line[radius + x] = pixel(x, y) }
            } else {
                copyRange(output, srcOffset: y * width, into: &line, dstOffset: radius, count: width)
            }
            let leftEdge = line[radius], rightEdge = line[radius + width - 1]
            for i in 0..<radius {
                line[i] = leftEdge
                line[radius + width + i] = rightEdge
            }
            filterHorizontal(line, dest: y * width, into: &output)
        }
        convolveVertical(&output)
        return output
    }

    func apply(sourceWidth: Int, sourceHeight: Int, fillRow: (Int, inout [SIMD4<Float>]) -> Void) -> [SIMD4<Float>] {
        let radius = weights.count - 1
        var output = [SIMD4<Float>](repeating: .zero, count: width * height)
        var line = [SIMD4<Float>](repeating: .zero, count: width + 2 * radius)
        var srcRow = [SIMD4<Float>](repeating: .zero, count: sourceWidth)
        if step > 1 {
            downsampleRows(sourceWidth: sourceWidth, sourceHeight: sourceHeight, fillRow: fillRow, scratch: &srcRow, into: &output)
        }
        for y in 0..<height {
            if step == 1 {
                fillRow(y, &srcRow)
                copyRange(srcRow, srcOffset: 0, into: &line, dstOffset: radius, count: width)
            } else {
                copyRange(output, srcOffset: y * width, into: &line, dstOffset: radius, count: width)
            }
            let leftEdge = line[radius], rightEdge = line[radius + width - 1]
            for i in 0..<radius {
                line[i] = leftEdge
                line[radius + width + i] = rightEdge
            }
            filterHorizontal(line, dest: y * width, into: &output)
        }
        convolveVertical(&output)
        return output
    }

    private func copyRange(_ src: [SIMD4<Float>], srcOffset: Int, into dst: inout [SIMD4<Float>], dstOffset: Int, count: Int) {
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var d = dst.mutableSpan
            Self.copySpan(src.span, srcOffset: srcOffset, into: &d, dstOffset: dstOffset, count: count)
            return
        }
        #endif
        for x in 0..<count { dst[dstOffset + x] = src[srcOffset + x] }
    }

    private func filterHorizontal(_ line: [SIMD4<Float>], dest: Int, into output: inout [SIMD4<Float>]) {
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var out = output.mutableSpan
            Self.filterHorizontalSpan(line.span, weights: weights.span, length: width, dest: dest, center: weights.count - 1, into: &out)
            return
        }
        #endif
        Self.filterHorizontalArray(line, weights: weights, length: width, dest: dest, center: weights.count - 1, into: &output)
    }

    private func convolveVertical(_ output: inout [SIMD4<Float>]) {
        let radius = weights.count - 1
        let window = 2 * radius + 1
        var stripes = [Stripe8](repeating: .zero, count: 2 * window)
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var out = output.mutableSpan
            var r = stripes.mutableSpan
            Self.convolveVerticalSpan(width: width, height: height, radius: radius, window: window, weights: weights.span, ring: &r, output: &out)
            return
        }
        #endif
        Self.convolveVerticalArray(width: width, height: height, radius: radius, window: window, weights: weights, ring: &stripes, output: &output)
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func copySpan(_ src: Span<SIMD4<Float>>, srcOffset: Int, into dst: inout MutableSpan<SIMD4<Float>>, dstOffset: Int, count: Int) {
        var i = 0
        while i < count {
            dst[dstOffset + i] = src[srcOffset + i]
            i += 1
        }
    }

    @available(macOS 26.0, *)
    private static func filterHorizontalSpan(
        _ source: Span<SIMD4<Float>>, weights: Span<Float>,
        length: Int, dest: Int, center: Int, into output: inout MutableSpan<SIMD4<Float>>
    ) {
        let radius = weights.count - 1
        let w0 = weights[0]
        var i = 0
        while i + 8 <= length {
            let c = center + i
            var a0 = source[c] * w0, a1 = source[c + 1] * w0, a2 = source[c + 2] * w0, a3 = source[c + 3] * w0
            var a4 = source[c + 4] * w0, a5 = source[c + 5] * w0, a6 = source[c + 6] * w0, a7 = source[c + 7] * w0
            let loSpan = source.extracting((c - radius) ..< (c + 7))
            let hiSpan = source.extracting((c + 1) ..< (c + radius + 8))
            for k in 1...radius {
                let w = weights[k]
                let l = radius - k, r = k - 1
                a0 += (loSpan[l] + hiSpan[r]) * w
                a1 += (loSpan[l + 1] + hiSpan[r + 1]) * w
                a2 += (loSpan[l + 2] + hiSpan[r + 2]) * w
                a3 += (loSpan[l + 3] + hiSpan[r + 3]) * w
                a4 += (loSpan[l + 4] + hiSpan[r + 4]) * w
                a5 += (loSpan[l + 5] + hiSpan[r + 5]) * w
                a6 += (loSpan[l + 6] + hiSpan[r + 6]) * w
                a7 += (loSpan[l + 7] + hiSpan[r + 7]) * w
            }
            let d = dest + i
            output[d] = a0; output[d + 1] = a1; output[d + 2] = a2; output[d + 3] = a3
            output[d + 4] = a4; output[d + 5] = a5; output[d + 6] = a6; output[d + 7] = a7
            i += 8
        }
        while i < length {
            let c = center + i
            var color = source[c] * w0
            for k in 1...radius {
                color += (source[c - k] + source[c + k]) * weights[k]
            }
            output[dest + i] = color
            i += 1
        }
    }

    @available(macOS 26.0, *)
    private static func convolveVerticalSpan(
        width: Int, height: Int, radius: Int, window: Int,
        weights: Span<Float>, ring: inout MutableSpan<Stripe8>, output: inout MutableSpan<SIMD4<Float>>
    ) {
        let w0 = weights[0]
        var start = 0
        while start + 8 <= width {
            for t in -radius...radius {
                let row = min(height - 1, max(0, t))
                let slot = t < 0 ? t + window : t
                let s = row * width + start
                let v = Stripe8(v0: output[s], v1: output[s + 1], v2: output[s + 2], v3: output[s + 3],
                                v4: output[s + 4], v5: output[s + 5], v6: output[s + 6], v7: output[s + 7])
                ring[slot] = v
                ring[slot + window] = v
            }
            var slot = 0
            for y in 0..<height {
                if y > 0 {
                    let t = y + radius
                    let row = min(height - 1, t)
                    let target = t % window
                    let s = row * width + start
                    let v = Stripe8(v0: output[s], v1: output[s + 1], v2: output[s + 2], v3: output[s + 3],
                                    v4: output[s + 4], v5: output[s + 5], v6: output[s + 6], v7: output[s + 7])
                    ring[target] = v
                    ring[target + window] = v
                }
                let c = slot + (slot < radius ? window : 0)
                let span = ring.span
                let loSpan = span.extracting((c - radius) ..< c)
                let hiSpan = span.extracting((c + 1) ..< (c + radius + 1))
                let cur = span[c]
                var a0 = cur.v0 * w0, a1 = cur.v1 * w0, a2 = cur.v2 * w0, a3 = cur.v3 * w0
                var a4 = cur.v4 * w0, a5 = cur.v5 * w0, a6 = cur.v6 * w0, a7 = cur.v7 * w0
                for k in 1...radius {
                    let w = weights[k]
                    let l = loSpan[radius - k], r = hiSpan[k - 1]
                    a0 += (l.v0 + r.v0) * w; a1 += (l.v1 + r.v1) * w
                    a2 += (l.v2 + r.v2) * w; a3 += (l.v3 + r.v3) * w
                    a4 += (l.v4 + r.v4) * w; a5 += (l.v5 + r.v5) * w
                    a6 += (l.v6 + r.v6) * w; a7 += (l.v7 + r.v7) * w
                }
                let d = y * width + start
                output[d] = a0; output[d + 1] = a1; output[d + 2] = a2; output[d + 3] = a3
                output[d + 4] = a4; output[d + 5] = a5; output[d + 6] = a6; output[d + 7] = a7
                slot += 1
                if slot == window { slot = 0 }
            }
            start += 8
        }
        let rem = width - start
        if rem > 0 {
            var tail = [SIMD4<Float>](repeating: .zero, count: 2 * window * rem)
            var tSpan = tail.mutableSpan
            let wrap = window * rem
            for t in -radius...radius {
                let row = min(height - 1, max(0, t))
                let slot = t < 0 ? t + window : t
                let target = slot * rem, src = row * width + start
                for x in 0..<rem {
                    let v = output[src + x]
                    tSpan[target + x] = v
                    tSpan[target + wrap + x] = v
                }
            }
            var slot = 0
            for y in 0..<height {
                if y > 0 {
                    let t = y + radius
                    let row = min(height - 1, t)
                    let target = (t % window) * rem, src = row * width + start
                    for x in 0..<rem {
                        let v = output[src + x]
                        tSpan[target + x] = v
                        tSpan[target + wrap + x] = v
                    }
                }
                let center = (slot + (slot < radius ? window : 0)) * rem
                let dest = y * width + start
                for i in 0..<rem {
                    let c = center + i
                    var color = tSpan[c] * w0
                    var offset = rem
                    for k in 1...radius {
                        color += (tSpan[c - offset] + tSpan[c + offset]) * weights[k]
                        offset += rem
                    }
                    output[dest + i] = color
                }
                slot += 1
                if slot == window { slot = 0 }
            }
        }
    }
    #endif

    private static func filterHorizontalArray(
        _ source: [SIMD4<Float>], weights: [Float],
        length: Int, dest: Int, center: Int, into output: inout [SIMD4<Float>]
    ) {
        let radius = weights.count - 1
        let w0 = weights[0]
        var i = 0
        while i + 8 <= length {
            let c = center + i
            var a0 = source[c] * w0, a1 = source[c + 1] * w0, a2 = source[c + 2] * w0, a3 = source[c + 3] * w0
            var a4 = source[c + 4] * w0, a5 = source[c + 5] * w0, a6 = source[c + 6] * w0, a7 = source[c + 7] * w0
            for k in 1...radius {
                let w = weights[k]
                let l = c - k, r = c + k
                a0 += (source[l] + source[r]) * w
                a1 += (source[l + 1] + source[r + 1]) * w
                a2 += (source[l + 2] + source[r + 2]) * w
                a3 += (source[l + 3] + source[r + 3]) * w
                a4 += (source[l + 4] + source[r + 4]) * w
                a5 += (source[l + 5] + source[r + 5]) * w
                a6 += (source[l + 6] + source[r + 6]) * w
                a7 += (source[l + 7] + source[r + 7]) * w
            }
            let d = dest + i
            output[d] = a0; output[d + 1] = a1; output[d + 2] = a2; output[d + 3] = a3
            output[d + 4] = a4; output[d + 5] = a5; output[d + 6] = a6; output[d + 7] = a7
            i += 8
        }
        while i < length {
            let c = center + i
            var color = source[c] * w0
            for k in 1...radius {
                color += (source[c - k] + source[c + k]) * weights[k]
            }
            output[dest + i] = color
            i += 1
        }
    }

    private static func convolveVerticalArray(
        width: Int, height: Int, radius: Int, window: Int,
        weights: [Float], ring: inout [Stripe8], output: inout [SIMD4<Float>]
    ) {
        let w0 = weights[0]
        var start = 0
        while start + 8 <= width {
            for t in -radius...radius {
                let row = min(height - 1, max(0, t))
                let slot = t < 0 ? t + window : t
                let s = row * width + start
                let v = Stripe8(v0: output[s], v1: output[s + 1], v2: output[s + 2], v3: output[s + 3],
                                v4: output[s + 4], v5: output[s + 5], v6: output[s + 6], v7: output[s + 7])
                ring[slot] = v
                ring[slot + window] = v
            }
            var slot = 0
            for y in 0..<height {
                if y > 0 {
                    let t = y + radius
                    let row = min(height - 1, t)
                    let target = t % window
                    let s = row * width + start
                    let v = Stripe8(v0: output[s], v1: output[s + 1], v2: output[s + 2], v3: output[s + 3],
                                    v4: output[s + 4], v5: output[s + 5], v6: output[s + 6], v7: output[s + 7])
                    ring[target] = v
                    ring[target + window] = v
                }
                let c = slot + (slot < radius ? window : 0)
                let cur = ring[c]
                var a0 = cur.v0 * w0, a1 = cur.v1 * w0, a2 = cur.v2 * w0, a3 = cur.v3 * w0
                var a4 = cur.v4 * w0, a5 = cur.v5 * w0, a6 = cur.v6 * w0, a7 = cur.v7 * w0
                for k in 1...radius {
                    let w = weights[k]
                    let l = ring[c - k], r = ring[c + k]
                    a0 += (l.v0 + r.v0) * w; a1 += (l.v1 + r.v1) * w
                    a2 += (l.v2 + r.v2) * w; a3 += (l.v3 + r.v3) * w
                    a4 += (l.v4 + r.v4) * w; a5 += (l.v5 + r.v5) * w
                    a6 += (l.v6 + r.v6) * w; a7 += (l.v7 + r.v7) * w
                }
                let d = y * width + start
                output[d] = a0; output[d + 1] = a1; output[d + 2] = a2; output[d + 3] = a3
                output[d + 4] = a4; output[d + 5] = a5; output[d + 6] = a6; output[d + 7] = a7
                slot += 1
                if slot == window { slot = 0 }
            }
            start += 8
        }
        let rem = width - start
        if rem > 0 {
            var tail = [SIMD4<Float>](repeating: .zero, count: 2 * window * rem)
            let wrap = window * rem
            for t in -radius...radius {
                let row = min(height - 1, max(0, t))
                let slot = t < 0 ? t + window : t
                let target = slot * rem, src = row * width + start
                for x in 0..<rem {
                    let v = output[src + x]
                    tail[target + x] = v
                    tail[target + wrap + x] = v
                }
            }
            var slot = 0
            for y in 0..<height {
                if y > 0 {
                    let t = y + radius
                    let row = min(height - 1, t)
                    let target = (t % window) * rem, src = row * width + start
                    for x in 0..<rem {
                        let v = output[src + x]
                        tail[target + x] = v
                        tail[target + wrap + x] = v
                    }
                }
                let center = (slot + (slot < radius ? window : 0)) * rem
                let dest = y * width + start
                for i in 0..<rem {
                    let c = center + i
                    var color = tail[c] * w0
                    var offset = rem
                    for k in 1...radius {
                        color += (tail[c - offset] + tail[c + offset]) * weights[k]
                        offset += rem
                    }
                    output[dest + i] = color
                }
                slot += 1
                if slot == window { slot = 0 }
            }
        }
    }

    func downsample(pixel: (Int, Int) -> SIMD4<Float>, into output: inout [SIMD4<Float>]) {
        let ramp = (0..<step).map { Float(2 * $0 + 1) / Float(2 * step * step) }
        for row in -1..<height {
            for dy in 0..<step {
                let y = (row - border) * step + step / 2 + dy
                var carry = SIMD4<Float>.zero
                for column in -1..<width {
                    let left = (column - border) * step + step / 2
                    var sum = carry
                    carry = .zero
                    for dx in 0..<step {
                        let sample = pixel(left + dx, y)
                        sum += sample * ramp[step - 1 - dx]
                        carry += sample * ramp[dx]
                    }
                    guard column >= 0 else { continue }
                    if row >= 0 { output[row * width + column] += sum * ramp[step - 1 - dy] }
                    if row + 1 < height { output[(row + 1) * width + column] += sum * ramp[dy] }
                }
            }
        }
    }

    private func downsampleRows(
        sourceWidth: Int, sourceHeight: Int,
        fillRow: (Int, inout [SIMD4<Float>]) -> Void,
        scratch: inout [SIMD4<Float>], into output: inout [SIMD4<Float>]
    ) {
        let ramp = (0..<step).map { Float(2 * $0 + 1) / Float(2 * step * step) }
        let maxCol = sourceWidth - 1
        var cachedY = -1
        for row in -1..<height {
            for dy in 0..<step {
                let rawY = (row - border) * step + step / 2 + dy
                let clampedY = max(0, min(sourceHeight - 1, rawY))
                if clampedY != cachedY {
                    fillRow(clampedY, &scratch)
                    cachedY = clampedY
                }
                let wTop = ramp[step - 1 - dy], wBot = ramp[dy]
                #if compiler(>=6.4)
                if #available(macOS 26.0, *) {
                    var out = output.mutableSpan
                    Self.downsampleLineSpan(scratch.span, maxCol: maxCol, step: step, border: border, width: width, height: height, row: row, ramp: ramp.span, wTop: wTop, wBot: wBot, into: &out)
                    continue
                }
                #endif
                Self.downsampleLineArray(scratch, maxCol: maxCol, step: step, border: border, width: width, height: height, row: row, ramp: ramp, wTop: wTop, wBot: wBot, into: &output)
            }
        }
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func downsampleLineSpan(
        _ src: Span<SIMD4<Float>>, maxCol: Int, step: Int, border: Int,
        width: Int, height: Int, row: Int, ramp: Span<Float>,
        wTop: Float, wBot: Float, into output: inout MutableSpan<SIMD4<Float>>
    ) {
        var carry = SIMD4<Float>.zero
        let hasTop = row >= 0, hasBot = row + 1 < height
        let topBase = row * width, botBase = (row + 1) * width
        for column in -1..<width {
            let left = (column - border) * step + step / 2
            var sum = carry
            carry = .zero
            for dx in 0..<step {
                let sample = src[max(0, min(maxCol, left + dx))]
                sum += sample * ramp[step - 1 - dx]
                carry += sample * ramp[dx]
            }
            guard column >= 0 else { continue }
            if hasTop { output[topBase + column] += sum * wTop }
            if hasBot { output[botBase + column] += sum * wBot }
        }
    }
    #endif

    private static func downsampleLineArray(
        _ src: [SIMD4<Float>], maxCol: Int, step: Int, border: Int,
        width: Int, height: Int, row: Int, ramp: [Float],
        wTop: Float, wBot: Float, into output: inout [SIMD4<Float>]
    ) {
        var carry = SIMD4<Float>.zero
        let hasTop = row >= 0, hasBot = row + 1 < height
        let topBase = row * width, botBase = (row + 1) * width
        for column in -1..<width {
            let left = (column - border) * step + step / 2
            var sum = carry
            carry = .zero
            for dx in 0..<step {
                let sample = src[max(0, min(maxCol, left + dx))]
                sum += sample * ramp[step - 1 - dx]
                carry += sample * ramp[dx]
            }
            guard column >= 0 else { continue }
            if hasTop { output[topBase + column] += sum * wTop }
            if hasBot { output[botBase + column] += sum * wBot }
        }
    }
}

struct PictureColorCube {
    let colors: [SIMD4<Float>]
    let dimension: Int

    init?(_ data: Data, dimension: Int) {
        guard (2...128).contains(dimension), data.count == dimension * dimension * dimension * 16 else { return nil }
        let total = dimension * dimension * dimension
        var entries = [SIMD4<Float>](repeating: .zero, count: total)
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var dst = entries.mutableSpan
            guard Self.decodeSpan(data.span, into: &dst) else { return nil }
            self.dimension = dimension
            colors = entries
            return
        }
        #endif
        let bytes = [UInt8](data)
        guard Self.decodeArray(bytes, into: &entries) else { return nil }
        self.dimension = dimension
        colors = entries
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func decodeSpan(_ src: Span<UInt8>, into dst: inout MutableSpan<SIMD4<Float>>) -> Bool {
        func read(_ i: Int) -> Float {
            let low = UInt32(src[i]) | (UInt32(src[i + 1]) << 8)
            let high = (UInt32(src[i + 2]) << 16) | (UInt32(src[i + 3]) << 24)
            return Float(bitPattern: low | high)
        }
        var o = 0, i = 0
        let count = src.count
        while i < count {
            let r = read(i), g = read(i + 4), b = read(i + 8), a = read(i + 12)
            guard (0...1).contains(a), (0...a).contains(r), (0...a).contains(g), (0...a).contains(b) else { return false }
            dst[o] = SIMD4(r, g, b, a)
            o += 1; i += 16
        }
        return true
    }
    #endif

    private static func decodeArray(_ src: [UInt8], into dst: inout [SIMD4<Float>]) -> Bool {
        func read(_ i: Int) -> Float {
            let low = UInt32(src[i]) | (UInt32(src[i + 1]) << 8)
            let high = (UInt32(src[i + 2]) << 16) | (UInt32(src[i + 3]) << 24)
            return Float(bitPattern: low | high)
        }
        var o = 0, i = 0
        let count = src.count
        while i < count {
            let r = read(i), g = read(i + 4), b = read(i + 8), a = read(i + 12)
            guard (0...1).contains(a), (0...a).contains(r), (0...a).contains(g), (0...a).contains(b) else { return false }
            dst[o] = SIMD4(r, g, b, a)
            o += 1; i += 16
        }
        return true
    }

    func lookup(_ pixel: SIMD4<Float>) -> SIMD4<Float> {
        let scale = Float(dimension - 1)
        let red = min(1, max(0, pixel.x)) * scale
        let green = min(1, max(0, pixel.y)) * scale
        let blue = min(1, max(0, pixel.z)) * scale
        let r = min(dimension - 2, Int(red)), g = min(dimension - 2, Int(green)), b = min(dimension - 2, Int(blue))
        let x = red - Float(r), y = green - Float(g), z = blue - Float(b)
        let index = (b * dimension + g) * dimension + r
        let nextRow = index + dimension
        let plane = index + dimension * dimension
        let first = colors[index] + (colors[index + 1] - colors[index]) * x
        let middle = first + (colors[nextRow] + (colors[nextRow + 1] - colors[nextRow]) * x - first) * y
        let low = colors[plane] + (colors[plane + 1] - colors[plane]) * x
        let high = low + (colors[plane + dimension] + (colors[plane + dimension + 1] - colors[plane + dimension]) * x - low) * y
        return middle + (high - middle) * z
    }

    func applyRow(_ row: inout [SIMD4<Float>], count: Int) {
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var buf = row.mutableSpan
            Self.applyRowSpan(colors.span, dimension: dimension, row: &buf, count: count)
            return
        }
        #endif
        let dim = dimension, maxIndex = dim - 2, planeStride = dim * dim
        let scale = Float(dim - 1)
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            let c = pixel.w == 1 ? pixel : pixel / pixel.w
            let red = min(1, max(0, c.x)) * scale
            let green = min(1, max(0, c.y)) * scale
            let blue = min(1, max(0, c.z)) * scale
            let r = min(maxIndex, Int(red)), g = min(maxIndex, Int(green)), b = min(maxIndex, Int(blue))
            let x = red - Float(r), y = green - Float(g), z = blue - Float(b)
            let index = (b * dim + g) * dim + r
            let nextRow = index + dim
            let plane = index + planeStride
            let first = colors[index] + (colors[index + 1] - colors[index]) * x
            let middle = first + (colors[nextRow] + (colors[nextRow + 1] - colors[nextRow]) * x - first) * y
            let low = colors[plane] + (colors[plane + 1] - colors[plane]) * x
            let high = low + (colors[plane + dim] + (colors[plane + dim + 1] - colors[plane + dim]) * x - low) * y
            let out = middle + (high - middle) * z
            row[i] = pixel.w == 1 ? out : out * pixel.w
        }
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func applyRowSpan(_ colors: Span<SIMD4<Float>>, dimension dim: Int, row: inout MutableSpan<SIMD4<Float>>, count: Int) {
        let maxIndex = dim - 2, planeStride = dim * dim
        let scale = Float(dim - 1)
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            let c = pixel.w == 1 ? pixel : pixel / pixel.w
            let red = min(1, max(0, c.x)) * scale
            let green = min(1, max(0, c.y)) * scale
            let blue = min(1, max(0, c.z)) * scale
            let r = min(maxIndex, Int(red)), g = min(maxIndex, Int(green)), b = min(maxIndex, Int(blue))
            let x = red - Float(r), y = green - Float(g), z = blue - Float(b)
            let index = (b * dim + g) * dim + r
            let nextRow = index + dim
            let plane = index + planeStride
            let first = colors[index] + (colors[index + 1] - colors[index]) * x
            let middle = first + (colors[nextRow] + (colors[nextRow + 1] - colors[nextRow]) * x - first) * y
            let low = colors[plane] + (colors[plane + 1] - colors[plane]) * x
            let high = low + (colors[plane + dim] + (colors[plane + dim + 1] - colors[plane + dim]) * x - low) * y
            let out = middle + (high - middle) * z
            row[i] = pixel.w == 1 ? out : out * pixel.w
        }
    }
    #endif
}

struct PictureCurve {
    private let s0, s1, s2, s3: SIMD4<Float>

    init(_ a: Float, _ b: Float, _ c: Float, _ d: Float, _ e: Float) {
        let left = a - 2 * b + c, middle = b - 2 * c + d, right = c - 2 * d + e
        let centre = (4 * middle - left - right) / 14
        let first = (left - centre) / 4, last = (right - centre) / 4
        s0 = SIMD4(a, b, 0, first)
        s1 = SIMD4(b, c, first, centre)
        s2 = SIMD4(c, d, centre, last)
        s3 = SIMD4(d, e, last, 0)
    }

    func value(_ input: Float) -> Float {
        let x = min(1, max(0, input)) * 4, index = min(3, Int(x))
        let p = index == 0 ? s0 : (index == 1 ? s1 : (index == 2 ? s2 : s3))
        let t = x - Float(index), u = 1 - t
        return u * (p.x + (u * u - 1) * p.z) + t * (p.y + (t * t - 1) * p.w)
    }
}

struct PictureHighlightsAndShadows {
    private let contrast: Float
    private let darken: Bool
    private let saturation: SIMD3<Float>
    private let upTable: [Float]
    private let weightTable: [Float]
    private let downTable: [Float]
    private let chromaTable: [Float]

    init(highlights: Float, shadows: Float) {
        func sample(_ position: Float, _ values: [Float]) -> Float {
            let x = position * Float(values.count - 1)
            let i = min(values.count - 2, Int(x))
            return values[i] + (values[i + 1] - values[i]) * (x - Float(i))
        }
        let lift = max(0, shadows)
        darken = shadows < 0
        contrast = sample(abs(shadows), [0, 0.003, 0.018, 0.037, 0.05, 0.0625, 0.075, 0.0875, 0.1])
        saturation = SIMD3(0.17, 0.083, 0.026) - SIMD3(0.115, 0.027, 0.026) * lift
        let black = darken ? 0 : contrast / 2
        let dark = sample(lift, [0, 0.008, 0.037, 0.084, 0.117, 0.154, 0.199, 0.233, 0.247])
        let middle = sample(lift, [0, 0.024, 0.092, 0.179, 0.238, 0.34, 0.457, 0.532, 0.552])
        let bright = sample(lift, [0, 0.039, 0.138, 0.241, 0.298, 0.397, 0.537, 0.65, 0.683])
        let shadow = PictureCurve(black, dark, middle, bright, bright)
        let blend = 0.27 - 0.09 * lift
        let gain = sample(highlights, [0.5712, 0.716, 0.8503, 0.9367, 0.9744, 0.9841, 0.9901, 0.9975, 1])
        let offset = max(0, (1 - highlights) * (0.07 - 0.1 * highlights))
        let weights: [Float] = [0, 0.0072, 0.0625, 0.1763, 0.3308, 0.4937, 0.6495, 0.8185, 1]
        var ups = [Float](repeating: 0, count: 257)
        var wts = [Float](repeating: 0, count: 257)
        var downs = [Float](repeating: 0, count: 257)
        var chromas = [Float](repeating: 0, count: 257)
        for index in 0...256 {
            let x = Float(index) / 256, toe = x * 16
            let up = toe < 1 ? black + (dark - black) * toe * (1 + 0.45 * lift * (1 - toe)) : shadow.value(x.squareRoot())
            ups[index] = up * (1 - x) * (1 - x)
            wts[index] = sample(x, weights)
            downs[index] = offset + x - gain * pow(x, 2 - highlights)
            chromas[index] = blend + (1 - blend) * pow(x, 0.9 - 0.43 * lift)
        }
        upTable = ups; weightTable = wts; downTable = downs; chromaTable = chromas
    }

    private static func lookup1(_ table: [Float], _ value: Float) -> Float {
        let x = min(1, max(0, value)) * 256, i = min(255, Int(x))
        return table[i] + (table[i + 1] - table[i]) * (x - Float(i))
    }

    func apply(_ color: SIMD4<Float>, linear: Bool) -> SIMD4<Float> {
        let peak = min(1, max(0, color.x, color.y, color.z))
        guard peak > 0 else { return SIMD4(0, 0, 0, 1) }
        let px = peak * 256, pi = min(255, Int(px)), pf = px - Float(pi)
        let wx = upTable[pi] + (upTable[pi + 1] - upTable[pi]) * pf
        let wy = weightTable[pi] + (weightTable[pi + 1] - weightTable[pi]) * pf
        func normalized(_ c: Float) -> Float { min(peak, max(0, c)) / peak }
        let rx = normalized(color.x), ry = normalized(color.y), rz = normalized(color.z)
        let bias = (SIMD3(rx, ry, rz) - 1) * saturation
        let shift = (bias.x + bias.y + bias.z) * min(1, peak * 32)
        let green = max(0, ry - 0.5 * rx - 0.25 * rz)
        let amount = darken ? min(contrast, 1.7 * peak) * (1 - 0.3 * green) : contrast
        func channel(_ c: Float, _ ratio: Float) -> Float {
            if linear && c < 0 { return c }
            let base = c - Self.lookup1(downTable, c) * wy
            let lift = wx * (Self.lookup1(chromaTable, ratio) + shift)
            let result = max(0, base + amount * (base - 0.5) + lift)
            return linear && result.isFinite ? result : min(1, result)
        }
        return SIMD4(channel(color.x, rx), channel(color.y, ry), channel(color.z, rz), 1)
    }

    func applyRow(_ row: inout [SIMD4<Float>], count: Int, linear: Bool, convertP3: Bool) {
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var buf = row.mutableSpan
            Self.applyRowSpan(up: upTable.span, weight: weightTable.span, down: downTable.span, chroma: chromaTable.span, contrast: contrast, darken: darken, saturation: saturation, row: &buf, count: count, linear: linear, convertP3: convertP3)
            return
        }
        #endif
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            var color = pixel.w == 1 ? pixel : pixel / pixel.w
            if convertP3 {
                color = SIMD4(1.22494018 * color.x - 0.22494018 * color.y,
                              -0.04205695 * color.x + 1.04205695 * color.y,
                              -0.01963755 * color.x - 0.07863605 * color.y + 1.09827360 * color.z, 1)
            }
            var result = apply(color, linear: linear)
            if convertP3 {
                result = SIMD4(0.82246197 * result.x + 0.17753803 * result.y,
                               0.03319420 * result.x + 0.96680580 * result.y,
                               0.01708263 * result.x + 0.07239744 * result.y + 0.91051993 * result.z, 1)
            }
            row[i] = pixel.w == 1 ? result : result * pixel.w
        }
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func applyRowSpan(
        up: Span<Float>, weight: Span<Float>, down: Span<Float>, chroma: Span<Float>,
        contrast: Float, darken: Bool, saturation: SIMD3<Float>,
        row: inout MutableSpan<SIMD4<Float>>, count: Int, linear: Bool, convertP3: Bool
    ) {
        func lookup1(_ table: Span<Float>, _ value: Float) -> Float {
            let x = min(1, max(0, value)) * 256, i = min(255, Int(x))
            return table[i] + (table[i + 1] - table[i]) * (x - Float(i))
        }
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            var color = pixel.w == 1 ? pixel : pixel / pixel.w
            if convertP3 {
                color = SIMD4(1.22494018 * color.x - 0.22494018 * color.y,
                              -0.04205695 * color.x + 1.04205695 * color.y,
                              -0.01963755 * color.x - 0.07863605 * color.y + 1.09827360 * color.z, 1)
            }
            let peak = min(1, max(0, color.x, color.y, color.z))
            var result: SIMD4<Float>
            if peak <= 0 {
                result = SIMD4(0, 0, 0, 1)
            } else {
                let px = peak * 256, pi = min(255, Int(px)), pf = px - Float(pi)
                let wx = up[pi] + (up[pi + 1] - up[pi]) * pf
                let wy = weight[pi] + (weight[pi + 1] - weight[pi]) * pf
                let rx = min(peak, max(0, color.x)) / peak
                let ry = min(peak, max(0, color.y)) / peak
                let rz = min(peak, max(0, color.z)) / peak
                let bias = (SIMD3(rx, ry, rz) - 1) * saturation
                let shift = (bias.x + bias.y + bias.z) * min(1, peak * 32)
                let green = max(0, ry - 0.5 * rx - 0.25 * rz)
                let amount = darken ? min(contrast, 1.7 * peak) * (1 - 0.3 * green) : contrast
                func channel(_ c: Float, _ ratio: Float) -> Float {
                    if linear && c < 0 { return c }
                    let base = c - lookup1(down, c) * wy
                    let lift = wx * (lookup1(chroma, ratio) + shift)
                    let value = max(0, base + amount * (base - 0.5) + lift)
                    return linear && value.isFinite ? value : min(1, value)
                }
                result = SIMD4(channel(color.x, rx), channel(color.y, ry), channel(color.z, rz), 1)
            }
            if convertP3 {
                result = SIMD4(0.82246197 * result.x + 0.17753803 * result.y,
                               0.03319420 * result.x + 0.96680580 * result.y,
                               0.01708263 * result.x + 0.07239744 * result.y + 0.91051993 * result.z, 1)
            }
            row[i] = pixel.w == 1 ? result : result * pixel.w
        }
    }
    #endif
}

struct PictureWhiteBalance {
    private let red, green, blue: SIMD4<Float>

    init?(neutral: Double, target: Double) {
        guard (1667...25000).contains(neutral), (1667...25000).contains(target) else { return nil }
        let ratio = Self.bradford(target) / Self.bradford(neutral)
        func adapt(_ cones: SIMD3<Double>) -> SIMD4<Float> {
            let v = cones * ratio
            let r = 2.53844798 * v.x - 1.29348257 * v.y - 0.04024325 * v.z
            let g = -0.14600037 * v.x + 1.11662241 * v.y - 0.02232852 * v.z
            let b = -0.04228838 * v.x - 0.07159007 * v.y + 1.02250731 * v.z
            return SIMD4(Float(r), Float(g), Float(b), 0)
        }
        red = adapt(SIMD3(0.42265804, 0.05569080, 0.02137924))
        green = adapt(SIMD3(0.49135664, 0.96155621, 0.08764392))
        blue = adapt(SIMD3(0.02736450, 0.02318937, 0.98074343))
    }

    private static func bradford(_ kelvin: Double) -> SIMD3<Double> {
        let t = 1000 / kelvin
        let x = kelvin <= 4000
            ? ((-0.2661239 * t - 0.2343589) * t + 0.8776956) * t + 0.179910
            : ((-3.0258469 * t + 2.1070379) * t + 0.2226347) * t + 0.24039
        let y: Double
        if kelvin <= 2222 { y = ((-1.1063814 * x - 1.34811020) * x + 2.18555832) * x - 0.20219683 }
        else if kelvin <= 4000 { y = ((-0.9549476 * x - 1.37418593) * x + 2.09137015) * x - 0.16748867 }
        else { y = ((3.0817580 * x - 5.8733867) * x + 3.75112997) * x - 0.37001483 }
        let a = x / y, b = (1 - x - y) / y
        return SIMD3(0.8951 * a + 0.2664 - 0.1614 * b, -0.7502 * a + 1.7135 + 0.0367 * b, 0.0389 * a - 0.0685 + 1.0296 * b)
    }

    func apply(_ color: SIMD4<Float>, linear: Bool) -> SIMD4<Float> {
        let result = red * color.x + green * color.y + blue * color.z
        func channel(_ c: Float) -> Float { linear && c.isFinite ? c : min(1, max(0, c)) }
        return SIMD4(channel(result.x), channel(result.y), channel(result.z), 1)
    }

    func applyRow(_ row: inout [SIMD4<Float>], count: Int, linear: Bool, convertP3: Bool) {
        #if compiler(>=6.4)
        if #available(macOS 26.0, *) {
            var buf = row.mutableSpan
            Self.applyRowSpan(red: red, green: green, blue: blue, row: &buf, count: count, linear: linear, convertP3: convertP3)
            return
        }
        #endif
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            var color = pixel.w == 1 ? pixel : pixel / pixel.w
            if convertP3 {
                color = SIMD4(1.22494018 * color.x - 0.22494018 * color.y,
                              -0.04205695 * color.x + 1.04205695 * color.y,
                              -0.01963755 * color.x - 0.07863605 * color.y + 1.09827360 * color.z, 1)
            }
            var result = apply(color, linear: linear)
            if convertP3 {
                result = SIMD4(0.82246197 * result.x + 0.17753803 * result.y,
                               0.03319420 * result.x + 0.96680580 * result.y,
                               0.01708263 * result.x + 0.07239744 * result.y + 0.91051993 * result.z, 1)
            }
            row[i] = pixel.w == 1 ? result : result * pixel.w
        }
    }

    #if compiler(>=6.4)
    @available(macOS 26.0, *)
    private static func applyRowSpan(
        red: SIMD4<Float>, green: SIMD4<Float>, blue: SIMD4<Float>,
        row: inout MutableSpan<SIMD4<Float>>, count: Int, linear: Bool, convertP3: Bool
    ) {
        func channel(_ c: Float) -> Float { linear && c.isFinite ? c : min(1, max(0, c)) }
        for i in 0..<count {
            let pixel = row[i]
            guard pixel.w > 0 else { row[i] = .zero; continue }
            var color = pixel.w == 1 ? pixel : pixel / pixel.w
            if convertP3 {
                color = SIMD4(1.22494018 * color.x - 0.22494018 * color.y,
                              -0.04205695 * color.x + 1.04205695 * color.y,
                              -0.01963755 * color.x - 0.07863605 * color.y + 1.09827360 * color.z, 1)
            }
            let r = red * color.x + green * color.y + blue * color.z
            var result = SIMD4(channel(r.x), channel(r.y), channel(r.z), 1)
            if convertP3 {
                result = SIMD4(0.82246197 * result.x + 0.17753803 * result.y,
                               0.03319420 * result.x + 0.96680580 * result.y,
                               0.01708263 * result.x + 0.07239744 * result.y + 0.91051993 * result.z, 1)
            }
            row[i] = pixel.w == 1 ? result : result * pixel.w
        }
    }
    #endif
}
