package func boxBlurPass(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int, boxSize: Int) -> [UInt8]? {
    guard isValidBoxBlur(pixelsCount: pixels.count, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize) else { return nil }
    if boxSize == 1 { return pixels }
    var output = makeBlurOutput(from: pixels, width: width, height: height, rowBytes: rowBytes)
    if boxSize <= maxFastBoxSize {
        var columns = ContiguousArray<SIMD4<UInt32>>(repeating: .zero, count: width)
        boxBlurPassFast(pixels, into: &output, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize)
    } else {
        var columns = ContiguousArray<SIMD4<UInt64>>(repeating: .zero, count: width)
        boxBlurPassWide(pixels, into: &output, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize)
    }
    return output
}

let maxFastBoxSize = 1023

func isValidBoxBlur(pixelsCount: Int, width: Int, height: Int, rowBytes: Int, boxSize: Int) -> Bool {
    width > 0 && height > 0 && width <= rowBytes / 4 && height <= pixelsCount / rowBytes
        && boxSize > 0 && boxSize % 2 == 1 && UInt64(boxSize) <= UInt64.max / 256 / UInt64(boxSize)
}

func makeBlurOutput(from pixels: [UInt8], width: Int, height: Int, rowBytes: Int) -> [UInt8] {
    if rowBytes == width * 4 && pixels.count == height * rowBytes {
        return [UInt8](repeating: 0, count: pixels.count)
    }
    return pixels
}

@inline(__always)
private func loadPixel32(_ pixels: [UInt8], _ offset: Int) -> SIMD4<UInt32> {
    SIMD4(UInt32(pixels[offset]), UInt32(pixels[offset + 1]), UInt32(pixels[offset + 2]), UInt32(pixels[offset + 3]))
}

@inline(__always)
private func loadPixel64(_ pixels: [UInt8], _ offset: Int) -> SIMD4<UInt64> {
    SIMD4(UInt64(pixels[offset]), UInt64(pixels[offset + 1]), UInt64(pixels[offset + 2]), UInt64(pixels[offset + 3]))
}

@inline(__always)
private func storePixel(_ output: inout [UInt8], _ offset: Int, _ value: SIMD4<UInt8>) {
    output[offset] = value[0]
    output[offset + 1] = value[1]
    output[offset + 2] = value[2]
    output[offset + 3] = value[3]
}

@inline(__always)
private func quantizePixel(_ sum: SIMD4<UInt32>, _ rounding: SIMD4<UInt32>, _ recip: SIMD4<UInt64>, shift: Int) -> SIMD4<UInt8> {
    let n = SIMD4<UInt64>(truncatingIfNeeded: sum &+ rounding)
    let q: SIMD4<UInt64> = shift == 32 ? (n &* recip) &>> 32 : (shift == 40 ? (n &* recip) &>> 40 : (n &* recip) &>> 48)
    return SIMD4<UInt8>(truncatingIfNeeded: q)
}

@inline(__always)
func reciprocal32(boxSize: Int) -> (recip: UInt32, shift: Int) {
    let divisor = UInt64(boxSize) &* UInt64(boxSize)
    let shift = boxSize <= 63 ? 32 : (boxSize <= 255 ? 40 : 48)
    let recip = ((UInt64(1) &<< UInt64(shift)) &+ divisor &- 1) / divisor
    return (UInt32(recip), shift)
}

func boxBlurPassFast(
    _ pixels: [UInt8],
    into output: inout [UInt8],
    columns: inout ContiguousArray<SIMD4<UInt32>>,
    width: Int,
    height: Int,
    rowBytes: Int,
    boxSize: Int
) {
    let (recipScalar, shift) = reciprocal32(boxSize: boxSize)
    let recip = SIMD4<UInt64>(repeating: UInt64(recipScalar))
    #if compiler(>=6.4)
    if #available(macOS 10.14.4, *), rowBytes & 3 == 0, pixels.count & 3 == 0, output.count & 3 == 0 {
        let rowPixels = rowBytes >> 2
        let src = Span<SIMD4<UInt8>>(viewing: pixels.span.bytes)
        var outSpan = output.mutableSpan
        var outBytes = outSpan.mutableBytes
        var dst = MutableSpan<SIMD4<UInt8>>(mutating: &outBytes)
        var cols = columns.mutableSpan
        if shift == 32 {
            boxBlurPassAlignedSpan(src, into: &dst, columns: &cols, width: width, height: height, rowPixels: rowPixels, boxSize: boxSize, recip: recip, shift: 32)
        } else if shift == 40 {
            boxBlurPassAlignedSpan(src, into: &dst, columns: &cols, width: width, height: height, rowPixels: rowPixels, boxSize: boxSize, recip: recip, shift: 40)
        } else {
            boxBlurPassAlignedSpan(src, into: &dst, columns: &cols, width: width, height: height, rowPixels: rowPixels, boxSize: boxSize, recip: recip, shift: 48)
        }
        return
    }
    #endif
    if shift == 32 {
        boxBlurPassArray(pixels, into: &output, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize, recip: recip, shift: 32)
    } else if shift == 40 {
        boxBlurPassArray(pixels, into: &output, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize, recip: recip, shift: 40)
    } else {
        boxBlurPassArray(pixels, into: &output, columns: &columns, width: width, height: height, rowBytes: rowBytes, boxSize: boxSize, recip: recip, shift: 48)
    }
}

#if compiler(>=6.4)
@available(macOS 10.14.4, *)
@inline(__always)
private func boxBlurPassAlignedSpan(
    _ src: Span<SIMD4<UInt8>>,
    into dst: inout MutableSpan<SIMD4<UInt8>>,
    columns: inout MutableSpan<SIMD4<UInt32>>,
    width: Int,
    height: Int,
    rowPixels: Int,
    boxSize: Int,
    recip: SIMD4<UInt64>,
    shift: Int
) {
    let half = boxSize >> 1
    let rounding = SIMD4<UInt32>(repeating: UInt32(boxSize * boxSize) >> 1)
    let initWeight = UInt32(half + 1)
    let firstRow = src.extracting(0 ..< width)
    for x in 0 ..< width { columns[x] = SIMD4<UInt32>(truncatingIfNeeded: firstRow[x]) &* initWeight }
    let vEnd = min(half + 1, height)
    for y in 1 ..< vEnd {
        let row = y * rowPixels
        let srcRow = src.extracting(row ..< (row + width))
        for x in 0 ..< width { columns[x] &+= SIMD4<UInt32>(truncatingIfNeeded: srcRow[x]) }
    }
    if vEnd < half + 1 {
        let lastRow = (height - 1) * rowPixels
        let tailWeight = UInt32(half + 1 - vEnd)
        let tailRow = src.extracting(lastRow ..< (lastRow + width))
        for x in 0 ..< width { columns[x] &+= SIMD4<UInt32>(truncatingIfNeeded: tailRow[x]) &* tailWeight }
    }
    let hEnd = min(half + 1, width)
    let hTailWeight = UInt32(half + 1 - hEnd)
    let lastX = width - 1
    let hasInterior = width > (half << 1) + 1
    let interiorEnd = width - half - 1
    let interiorCount = interiorEnd - half
    for y in 0 ..< height {
        let row = y * rowPixels
        do {
            let colRead = columns.span
            var sum = colRead[0] &* initWeight
            for x in 1 ..< hEnd { sum &+= colRead[x] }
            if hTailWeight > 0 { sum &+= colRead[lastX] &* hTailWeight }
            if hasInterior {
                let firstCol = colRead[0], lastCol = colRead[lastX]
                let enterLeft = colRead.extracting((half + 1) ..< (half + 1 + half))
                for x in 0 ..< half {
                    dst[row + x] = quantizePixel(sum, rounding, recip, shift: shift)
                    sum = sum &- firstCol &+ enterLeft[x]
                }
                let leaveMid = colRead.extracting(0 ..< interiorCount)
                let enterMid = colRead.extracting(boxSize ..< (boxSize + interiorCount))
                let midDst = row + half
                for i in 0 ..< interiorCount {
                    dst[midDst + i] = quantizePixel(sum, rounding, recip, shift: shift)
                    sum = sum &- leaveMid[i] &+ enterMid[i]
                }
                let rightCount = lastX - interiorEnd
                let leaveRight = colRead.extracting((interiorEnd - half) ..< (interiorEnd - half + rightCount))
                let rightDst = row + interiorEnd
                for i in 0 ..< rightCount {
                    dst[rightDst + i] = quantizePixel(sum, rounding, recip, shift: shift)
                    sum = sum &- leaveRight[i] &+ lastCol
                }
                dst[row + lastX] = quantizePixel(sum, rounding, recip, shift: shift)
            } else {
                for x in 0 ..< width {
                    dst[row + x] = quantizePixel(sum, rounding, recip, shift: shift)
                    if x + 1 < width {
                        let leaving = x > half ? x - half : 0
                        let entering = x + half + 1 < width ? x + half + 1 : lastX
                        sum = sum &- colRead[leaving] &+ colRead[entering]
                    }
                }
            }
        }
        if y + 1 < height {
            let leaveY = y >= half ? y - half : 0
            let enterY = y + half + 1 < height ? y + half + 1 : height - 1
            if leaveY != enterY {
                let leaveRow = leaveY * rowPixels, enterRow = enterY * rowPixels
                let leaveSpan = src.extracting(leaveRow ..< (leaveRow + width))
                let enterSpan = src.extracting(enterRow ..< (enterRow + width))
                for x in 0 ..< width {
                    columns[x] = columns[x] &- SIMD4<UInt32>(truncatingIfNeeded: leaveSpan[x]) &+ SIMD4<UInt32>(truncatingIfNeeded: enterSpan[x])
                }
            }
        }
    }
}
#endif

@inline(__always)
private func boxBlurPassArray(
    _ pixels: [UInt8],
    into output: inout [UInt8],
    columns: inout ContiguousArray<SIMD4<UInt32>>,
    width: Int,
    height: Int,
    rowBytes: Int,
    boxSize: Int,
    recip: SIMD4<UInt64>,
    shift: Int
) {
    let half = boxSize >> 1
    let rounding = SIMD4<UInt32>(repeating: UInt32(boxSize * boxSize) >> 1)
    let initWeight = UInt32(half + 1)
    for x in 0 ..< width { columns[x] = loadPixel32(pixels, x * 4) &* initWeight }
    let vEnd = min(half + 1, height)
    for y in 1 ..< vEnd {
        let row = y * rowBytes
        for x in 0 ..< width { columns[x] &+= loadPixel32(pixels, row + x * 4) }
    }
    if vEnd < half + 1 {
        let lastRow = (height - 1) * rowBytes
        let tailWeight = UInt32(half + 1 - vEnd)
        for x in 0 ..< width { columns[x] &+= loadPixel32(pixels, lastRow + x * 4) &* tailWeight }
    }
    let hEnd = min(half + 1, width), hTailWeight = UInt32(half + 1 - hEnd), lastX = width - 1
    let hasInterior = width > (half << 1) + 1, interiorEnd = width - half - 1
    for y in 0 ..< height {
        let row = y * rowBytes
        var sum = columns[0] &* initWeight
        for x in 1 ..< hEnd { sum &+= columns[x] }
        if hTailWeight > 0 { sum &+= columns[lastX] &* hTailWeight }
        if hasInterior {
            let firstCol = columns[0], lastCol = columns[lastX]
            for x in 0 ..< half {
                storePixel(&output, row + x * 4, quantizePixel(sum, rounding, recip, shift: shift))
                sum = sum &- firstCol &+ columns[x + half + 1]
            }
            for x in half ..< interiorEnd {
                storePixel(&output, row + x * 4, quantizePixel(sum, rounding, recip, shift: shift))
                sum = sum &- columns[x - half] &+ columns[x + half + 1]
            }
            for x in interiorEnd ..< lastX {
                storePixel(&output, row + x * 4, quantizePixel(sum, rounding, recip, shift: shift))
                sum = sum &- columns[x - half] &+ lastCol
            }
            storePixel(&output, row + lastX * 4, quantizePixel(sum, rounding, recip, shift: shift))
        } else {
            for x in 0 ..< width {
                storePixel(&output, row + x * 4, quantizePixel(sum, rounding, recip, shift: shift))
                if x + 1 < width {
                    let leaving = x > half ? x - half : 0
                    let entering = x + half + 1 < width ? x + half + 1 : lastX
                    sum = sum &- columns[leaving] &+ columns[entering]
                }
            }
        }
        if y + 1 < height {
            let leaveY = y >= half ? y - half : 0
            let enterY = y + half + 1 < height ? y + half + 1 : height - 1
            if leaveY != enterY {
                let leaveRow = leaveY * rowBytes, enterRow = enterY * rowBytes
                for x in 0 ..< width {
                    let p = x * 4
                    columns[x] = columns[x] &- loadPixel32(pixels, leaveRow + p) &+ loadPixel32(pixels, enterRow + p)
                }
            }
        }
    }
}

func boxBlurPassWide(
    _ pixels: [UInt8],
    into output: inout [UInt8],
    columns: inout ContiguousArray<SIMD4<UInt64>>,
    width: Int,
    height: Int,
    rowBytes: Int,
    boxSize: Int
) {
    let half = boxSize >> 1
    let divisor = UInt64(boxSize) &* UInt64(boxSize)
    let rounding = SIMD4<UInt64>(repeating: divisor >> 1)
    let initWeight = UInt64(half + 1)
    for x in 0 ..< width { columns[x] = loadPixel64(pixels, x * 4) &* initWeight }
    let vEnd = min(half + 1, height)
    for y in 1 ..< vEnd {
        let row = y * rowBytes
        for x in 0 ..< width { columns[x] &+= loadPixel64(pixels, row + x * 4) }
    }
    if vEnd < half + 1 {
        let lastRow = (height - 1) * rowBytes
        let tailWeight = UInt64(half + 1 - vEnd)
        for x in 0 ..< width { columns[x] &+= loadPixel64(pixels, lastRow + x * 4) &* tailWeight }
    }
    let hEnd = min(half + 1, width), hTailWeight = UInt64(half + 1 - hEnd), lastX = width - 1
    for y in 0 ..< height {
        let row = y * rowBytes
        var sum = columns[0] &* initWeight
        for x in 1 ..< hEnd { sum &+= columns[x] }
        if hTailWeight > 0 { sum &+= columns[lastX] &* hTailWeight }
        for x in 0 ..< width {
            let rounded = sum &+ rounding
            storePixel(&output, row + x * 4, SIMD4<UInt8>(
                UInt8(truncatingIfNeeded: rounded[0] / divisor),
                UInt8(truncatingIfNeeded: rounded[1] / divisor),
                UInt8(truncatingIfNeeded: rounded[2] / divisor),
                UInt8(truncatingIfNeeded: rounded[3] / divisor)
            ))
            if x + 1 < width {
                let leaving = x > half ? x - half : 0
                let entering = x + half + 1 < width ? x + half + 1 : lastX
                sum = sum &- columns[leaving] &+ columns[entering]
            }
        }
        if y + 1 < height {
            let leaveY = y >= half ? y - half : 0
            let enterY = y + half + 1 < height ? y + half + 1 : height - 1
            if leaveY != enterY {
                let leaveRow = leaveY * rowBytes, enterRow = enterY * rowBytes
                for x in 0 ..< width {
                    let p = x * 4
                    columns[x] = columns[x] &- loadPixel64(pixels, leaveRow + p) &+ loadPixel64(pixels, enterRow + p)
                }
            }
        }
    }
}
