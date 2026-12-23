package func boxBlurPass(_ pixels: [UInt8], width: Int, height: Int, rowBytes: Int, boxSize: Int) -> [UInt8]? {
    guard width > 0, height > 0, width <= rowBytes / 4, height <= pixels.count / rowBytes,
          boxSize > 0, boxSize % 2 == 1, UInt64(boxSize) <= UInt64.max / 256 / UInt64(boxSize) else {
        return nil
    }
    let half = boxSize / 2
    let divisor = UInt64(boxSize) * UInt64(boxSize)
    func firstSum(_ count: Int, value: (Int) -> UInt64) -> UInt64 {
        let end = min(half + 1, count)
        var sum = value(0) * UInt64(half + 1)
        for index in 1 ..< end {
            sum += value(index)
        }
        return sum + value(count - 1) * UInt64(half + 1 - end)
    }

    var columns = (0 ..< width * 4).map { offset in
        firstSum(height) { UInt64(pixels[$0 * rowBytes + offset]) }
    }
    var output = pixels
    for y in 0 ..< height {
        let row = y * rowBytes
        for channel in 0 ..< 4 {
            var sum = firstSum(width) { columns[$0 * 4 + channel] }
            for x in 0 ..< width {
                output[row + x * 4 + channel] = UInt8((sum + divisor / 2) / divisor)
                let leaving = max(x - half, 0) * 4 + channel
                let entering = min(x + half + 1, width - 1) * 4 + channel
                sum = sum - columns[leaving] + columns[entering]
            }
        }
        if y + 1 < height {
            let leaving = max(y - half, 0) * rowBytes
            let entering = min(y + half + 1, height - 1) * rowBytes
            for offset in columns.indices {
                columns[offset] = columns[offset] - UInt64(pixels[leaving + offset]) + UInt64(pixels[entering + offset])
            }
        }
    }
    return output
}
