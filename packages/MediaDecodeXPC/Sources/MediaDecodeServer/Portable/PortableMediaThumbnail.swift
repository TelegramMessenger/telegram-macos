import Foundation
import MediaDecodeXPC

extension MediaDecodePlanes {
    func thumbnail(_ info: MediaDecodeInfo, maximum: (width: Int, height: Int)) -> MediaDecodePortableReply? {
        guard let matrix = info.displayMatrix else { return nil }
        let aspectWidth = Double(info.width) * info.sampleAspectRatio
        let a = matrix.a * aspectWidth, b = matrix.b * aspectWidth
        let c = matrix.c * Double(info.height), d = matrix.d * Double(info.height)
        let width = abs(a) + abs(c), height = abs(b) + abs(d)
        let determinant = a * d - b * c
        guard width > 0, width <= 131072, height > 0, height <= 131072, determinant != 0 else { return nil }
        let left = min(0, a) + min(0, c), top = min(0, b) + min(0, d)
        let scale = min(1, Double(maximum.width) / width, Double(maximum.height) / height)
        let outputWidth = max(1, Int(width * scale)), outputHeight = max(1, Int(height * scale))
        guard let result = MediaDecodePlanes(width: outputWidth, height: outputHeight,
                                             alpha: layout.count == 3, tenBit: layout[0].bytesPerElement == 2, color: color, copy: { index, output in
            let input = self.layout[index]
            let source = Array(self.bytes[index])
            var result = [UInt8](repeating: 0, count: output.bytesPerRow * output.height)
            for row in 0 ..< output.height {
                let y = top + (Double(row) + 0.5) * height / Double(output.height)
                for column in 0 ..< output.width {
                    let x = left + (Double(column) + 0.5) * width / Double(output.width)
                    let u = (d * x - c * y) / determinant
                    let v = (a * y - b * x) / determinant
                    let to = row * output.bytesPerRow + column * output.bytesPerElement
                    guard (0 ..< 1).contains(u), (0 ..< 1).contains(v) else {
                        if index == 1 {
                            let sample = input.bytesPerElement / 2
                            result[to + sample - 1] = 128
                            result[to + sample * 2 - 1] = 128
                        }
                        continue
                    }
                    let sx = min(input.width - 1, Int(u * Double(input.width)))
                    let sy = min(input.height - 1, Int(v * Double(input.height)))
                    let from = sy * input.bytesPerRow + sx * input.bytesPerElement
                    for byte in 0 ..< input.bytesPerElement { result[to + byte] = source[from + byte] }
                }
            }
            return Data(result)
        }) else { return nil }
        return .init(MediaDecodeReply(.picture, values: [0, MediaDecodeWire.word(width), MediaDecodeWire.word(height)]), pixels: result)
    }
}
