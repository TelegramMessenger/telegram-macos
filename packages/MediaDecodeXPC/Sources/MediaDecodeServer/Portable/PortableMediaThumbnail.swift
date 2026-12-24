import Foundation
import MediaDecodeValidation
import MediaDecodeXPC

extension MediaPlaneBuffer {
    func thumbnail(_ info: MediaDecodeInfo, maximum: CGSize) -> MediaDecodeAnswer? {
        guard let matrix = info.displayMatrix else { return nil }
        let aspectWidth = Double(info.width) * info.sampleAspectRatio
        let a = matrix.a * aspectWidth, b = matrix.b * aspectWidth
        let c = matrix.c * Double(info.height), d = matrix.d * Double(info.height)
        let left = min(0, a) + min(0, c), top = min(0, b) + min(0, d), determinant = a * d - b * c
        guard determinant != 0, let size = MediaDecodeFirstFrame.validatedSourceSize(CGSize(width: abs(a) + abs(c), height: abs(b) + abs(d))),
              let output = MediaDecodeFramePlan.fit(size, within: maximum)?.size else { return nil }
        let outputWidth = Int(output.width), outputHeight = Int(output.height)
        let turned = a == 0 && d == 0, separable = turned || b == 0 && c == 0
        func source(_ fraction: Double, _ length: Int, _ step: Int) -> Int { min(length - 1, Int(fraction * Double(length))) * step }
        var result: [UInt8] = [], offset = 0
        result.reserveCapacity(MediaPlaneBuffer.byteCount(format, width: outputWidth, height: outputHeight))
        for plane in 0 ..< (format == .videoRangeAlpha ? 3 : 2) {
            func halved(_ value: Int) -> Int { plane == 1 ? (value + 1) / 2 : value }
            let width = halved(self.width), height = halved(self.height), columns = halved(outputWidth), rows = halved(outputHeight), element = plane == 1 ? 2 : 1
            let grid = max(1, Int((Double(width * height) / Double(columns * rows)).squareRoot().rounded()))
            defer { offset += width * height * element }
            if separable {
                let across = (0 ..< columns * grid).map { sample -> Int in
                    let x = left + (Double(sample / grid) + (Double(sample % grid) + 0.5) / Double(grid)) * Double(size.width) / Double(columns)
                    return turned ? source((a * 0 - b * x) / determinant, height, width) : source((d * x - c * 0) / determinant, width, 1)
                }
                let down = (0 ..< rows * grid).map { sample -> Int in
                    let y = top + (Double(sample / grid) + (Double(sample % grid) + 0.5) / Double(grid)) * Double(size.height) / Double(rows)
                    return turned ? source((d * 0 - c * y) / determinant, width, 1) : source((a * y - b * 0) / determinant, height, width)
                }
                Self.average(bytes, from: offset, element: element, across: across, down: down, grid: grid, into: &result)
                continue
            }
            for row in 0 ..< rows {
                for column in 0 ..< columns {
                    var sums = [0, 0], count = 0
                    for sample in 0 ..< grid * grid {
                        let x = left + (Double(column) + (Double(sample % grid) + 0.5) / Double(grid)) * Double(size.width) / Double(columns)
                        let y = top + (Double(row) + (Double(sample / grid) + 0.5) / Double(grid)) * Double(size.height) / Double(rows)
                        let u = (d * x - c * y) / determinant, v = (a * y - b * x) / determinant
                        guard (0 ..< 1).contains(u), (0 ..< 1).contains(v) else { continue }
                        let from = offset + (min(height - 1, Int(v * Double(height))) * width + min(width - 1, Int(u * Double(width)))) * element
                        for index in 0 ..< element { sums[index] += Int(bytes[from + index]) }
                        count += 1
                    }
                    for index in 0 ..< element { result.append(count == 0 ? (plane == 1 ? 128 : 0) : UInt8((sums[index] + count / 2) / count)) }
                }
            }
        }
        guard let planes = MediaPlaneBuffer(format: format, width: outputWidth, height: outputHeight, bytes: result) else { return nil }
        planes.color = color
        let reply = MediaDecodeReply(.picture, values: [0, MediaDecodeWire.word(Double(size.width)), MediaDecodeWire.word(Double(size.height))])
        return MediaDecodeAnswer(reply, surface: MediaPlaneBuffer(format: .bgra, width: outputWidth, height: outputHeight, bytes: planes.bgra()))
    }

    private static func average(_ bytes: [UInt8], from offset: Int, element: Int, across: [Int], down: [Int], grid: Int, into result: inout [UInt8]) {
        let count = grid * grid
        var sums = [Int](repeating: 0, count: across.count / grid * element)
        for row in 0 ..< down.count / grid {
            for index in sums.indices { sums[index] = 0 }
            for line in down[row * grid ..< (row + 1) * grid] {
                for column in 0 ..< across.count / grid {
                    var first = 0, second = 0
                    for place in across[column * grid ..< (column + 1) * grid] {
                        let from = offset + (line + place) * element
                        first += Int(bytes[from])
                        if element == 2 { second += Int(bytes[from + 1]) }
                    }
                    sums[column * element] += first
                    if element == 2 { sums[column * element + 1] += second }
                }
            }
            for sum in sums { result.append(UInt8((sum + count / 2) / count)) }
        }
    }
}
