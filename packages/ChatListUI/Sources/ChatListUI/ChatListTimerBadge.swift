import Cocoa
import Accelerate

enum ChatListTimerBadge {
    static let imagePrefix = "chatlist-timer:"
    private static let blurDimension = 16
    private static let matrixDivisor: Int32 = 0x1000
    private static let colorMatrix: [Int16] = makeColorMatrix(saturation: 1.7, brightness: 0.94, divisor: matrixDivisor)

    private static func makeColorMatrix(saturation: CGFloat, brightness: CGFloat, divisor: Int32) -> [Int16] {
        let rwgt: CGFloat = 0.3086
        let gwgt: CGFloat = 0.6094
        let bwgt: CGFloat = 0.0820
        let inv = 1.0 - saturation
        let satMatrix: [CGFloat] = [
            inv * rwgt + saturation, inv * rwgt, inv * rwgt, 0,
            inv * gwgt, inv * gwgt + saturation, inv * gwgt, 0,
            inv * bwgt, inv * bwgt, inv * bwgt + saturation, 0,
            0, 0, 0, 1
        ]
        let brightnessMatrix: [CGFloat] = [
            brightness, 0, 0, 0,
            0, brightness, 0, 0,
            0, 0, brightness, 0,
            0, 0, 0, 1
        ]
        var result = [CGFloat](repeating: 0.0, count: 16)
        for row in 0..<4 {
            for col in 0..<4 {
                var sum: CGFloat = 0.0
                for k in 0..<4 {
                    sum += satMatrix[row + k * 4] * brightnessMatrix[k + col * 4]
                }
                result[row + col * 4] = sum
            }
        }
        return result.map { Int16($0 * CGFloat(divisor)) }
    }

    static func blurredBackground(for image: CGImage, size: CGSize) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        let blurredSize = CGSize(width: CGFloat(blurDimension), height: CGFloat(blurDimension))
        let blurredContext = CGContext.bitmap(size: blurredSize, scale: 1.0)
        blurredContext.withContext { context in
            let rect = CGRect(origin: .zero, size: blurredSize)
            context.setFillColor(NSColor.black.cgColor)
            context.fill(rect)
            context.scaleBy(x: blurredSize.width / size.width, y: blurredSize.height / size.height)
            let offsetFactor: CGFloat = 1.0 - 0.6
            let imageFrame = CGRect(
                origin: CGPoint(
                    x: size.width - image.size.width + offsetFactor * size.width,
                    y: size.height - image.size.height + offsetFactor * size.height
                ),
                size: image.size
            )
            context.draw(image, in: imageFrame)
        }

        var buffer = vImage_Buffer(
            data: blurredContext.data!,
            height: vImagePixelCount(blurDimension),
            width: vImagePixelCount(blurDimension),
            rowBytes: blurredContext.bytesPerRow
        )
        vImageBoxConvolve_ARGB8888(
            &buffer,
            &buffer,
            nil,
            0, 0,
            15,
            15,
            nil,
            vImage_Flags(kvImageTruncateKernel | kvImageDoNotTile)
        )
        vImageMatrixMultiply_ARGB8888(
            &buffer,
            &buffer,
            colorMatrix,
            matrixDivisor,
            nil,
            nil,
            vImage_Flags(kvImageDoNotTile)
        )
        return blurredContext.makeImage()
    }
}
