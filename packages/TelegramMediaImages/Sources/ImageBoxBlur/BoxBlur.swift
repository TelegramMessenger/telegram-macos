package func boxBlurPass(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int, boxSize: Int) -> [UInt8]? {
    guard width > 0, height > 0, width <= rowBytes / 4, height <= pixels.count / rowBytes,
          boxSize > 0, boxSize % 2 == 1, UInt64(boxSize) <= UInt64.max / 256 / UInt64(boxSize) else {
        return nil
    }
    let half = boxSize / 2
    let divisor = UInt64(boxSize) * UInt64(boxSize)
    let round = divisor / 2
    let stride = width * 4
    let firstScale = UInt64(half + 1)
    let vEnd = min(half + 1, height)
    let vTail = UInt64(half + 1 - vEnd)
    let vLastRow = (height - 1) * rowBytes
    var columns = [UInt64](repeating: 0, count: stride)
    for offset in 0 ..< stride {
        var sum = UInt64(pixels[offset]) * firstScale
        for y in 1 ..< vEnd {
            sum &+= UInt64(pixels[y * rowBytes + offset])
        }
        if vTail > 0 {
            sum &+= UInt64(pixels[vLastRow + offset]) * vTail
        }
        columns[offset] = sum
    }

    let hEnd = min(half + 1, width)
    let hTail = UInt64(half + 1 - hEnd)
    let hLastCol = (width - 1) * 4

    // For boxSize <= 255 (divisor <= 65025), max numerator n = 255*d + d/2 < 256*d,
    // so n*(d - 1) < 256*65025*65024 < 2^40 and ((n * ceil(2^40 / d)) >> 40) == n / d exactly.
    let shift: UInt64 = 40
    let recip: UInt64 = divisor <= 65_025 ? ((UInt64(1) << shift) + divisor - 1) / divisor : 0

    var output = pixels
    for y in 0 ..< height {
        let row = y * rowBytes
        var s0 = columns[0] * firstScale
        var s1 = columns[1] * firstScale
        var s2 = columns[2] * firstScale
        var s3 = columns[3] * firstScale
        for x in 1 ..< hEnd {
            let index = x * 4
            s0 &+= columns[index]
            s1 &+= columns[index + 1]
            s2 &+= columns[index + 2]
            s3 &+= columns[index + 3]
        }
        if hTail > 0 {
            s0 &+= columns[hLastCol] * hTail
            s1 &+= columns[hLastCol + 1] * hTail
            s2 &+= columns[hLastCol + 2] * hTail
            s3 &+= columns[hLastCol + 3] * hTail
        }
        if recip != 0 {
            for x in 0 ..< width {
                let out = row + x * 4
                output[out] = UInt8(((s0 &+ round) &* recip) >> shift)
                output[out + 1] = UInt8(((s1 &+ round) &* recip) >> shift)
                output[out + 2] = UInt8(((s2 &+ round) &* recip) >> shift)
                output[out + 3] = UInt8(((s3 &+ round) &* recip) >> shift)
                let leaving = max(x - half, 0) * 4
                let entering = min(x + half + 1, width - 1) * 4
                s0 = s0 &- columns[leaving] &+ columns[entering]
                s1 = s1 &- columns[leaving + 1] &+ columns[entering + 1]
                s2 = s2 &- columns[leaving + 2] &+ columns[entering + 2]
                s3 = s3 &- columns[leaving + 3] &+ columns[entering + 3]
            }
        } else {
            for x in 0 ..< width {
                let out = row + x * 4
                output[out] = UInt8((s0 + round) / divisor)
                output[out + 1] = UInt8((s1 + round) / divisor)
                output[out + 2] = UInt8((s2 + round) / divisor)
                output[out + 3] = UInt8((s3 + round) / divisor)
                let leaving = max(x - half, 0) * 4
                let entering = min(x + half + 1, width - 1) * 4
                s0 = s0 &- columns[leaving] &+ columns[entering]
                s1 = s1 &- columns[leaving + 1] &+ columns[entering + 1]
                s2 = s2 &- columns[leaving + 2] &+ columns[entering + 2]
                s3 = s3 &- columns[leaving + 3] &+ columns[entering + 3]
            }
        }
        if y + 1 < height {
            let leaving = max(y - half, 0) * rowBytes
            let entering = min(y + half + 1, height - 1) * rowBytes
            for offset in 0 ..< stride {
                columns[offset] = columns[offset] &- UInt64(pixels[leaving + offset]) &+ UInt64(pixels[entering + offset])
            }
        }
    }
    return output
}
