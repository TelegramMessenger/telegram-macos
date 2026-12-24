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
        var result: [UInt8] = [], offset = 0
        for plane in 0 ..< (format == .videoRangeAlpha ? 3 : 2) {
            func halved(_ value: Int) -> Int { plane == 1 ? (value + 1) / 2 : value }
            let width = halved(self.width), height = halved(self.height), columns = halved(outputWidth), rows = halved(outputHeight), element = plane == 1 ? 2 : 1
            let grid = max(1, Int((Double(width * height) / Double(columns * rows)).squareRoot().rounded()))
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
            offset += width * height * element
        }
        guard let planes = MediaPlaneBuffer(format: format, width: outputWidth, height: outputHeight, bytes: result) else { return nil }
        planes.color = color
        let reply = MediaDecodeReply(.picture, values: [0, MediaDecodeWire.word(Double(size.width)), MediaDecodeWire.word(Double(size.height))])
        return MediaDecodeAnswer(reply, surface: MediaPlaneBuffer(format: .bgra, width: outputWidth, height: outputHeight, bytes: planes.bgra()))
    }
}
