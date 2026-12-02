import Cocoa
import CoreText
import Accelerate
import TGUIKit

enum ChatListTimerBadge {
    static let imagePrefix = "chatlist-timer:"
    private static let blurDimension = 16
    private static let matrixDivisor: Int32 = 0x1000
    private static let colorMatrix: [Int16] = makeColorMatrix(saturation: 1.7, brightness: 0.94, divisor: matrixDivisor)

    enum Content {
        case color(NSColor)
        case image(CGImage)
    }

    static func render(content: Content, size: CGSize, text: String, scale: CGFloat) -> CGImage? {
        guard size.width > 0, size.height > 0 else { return nil }
        guard let blurredImage = blurredBackground(for: content, size: size) else { return nil }

        return generateImage(size, scale: scale, rotatedContext: { size, context in
            let bounds = CGRect(origin: .zero, size: size)
            context.clear(bounds)

            context.setBlendMode(.copy)
            context.setFillColor(NSColor.black.cgColor)
            context.fillEllipse(in: bounds)

            context.setBlendMode(.sourceIn)
            context.draw(blurredImage, in: bounds)

            context.setBlendMode(.normal)
            drawCenteredLabel(text, in: context, size: size)
            drawProgressRing(in: context, size: size)
        })
    }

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

    private static func blurredBackground(for content: Content, size: CGSize) -> CGImage? {
        let blurredSize = CGSize(width: CGFloat(blurDimension), height: CGFloat(blurDimension))
        let blurredContext = DrawingContext(size: blurredSize, scale: 1.0)
        blurredContext.withContext { context in
            let rect = CGRect(origin: .zero, size: blurredSize)
            switch content {
            case let .color(color):
                context.setFillColor(color.cgColor)
                context.fill(rect)
            case let .image(image):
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
        }

        var buffer = vImage_Buffer(
            data: blurredContext.bytes,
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
        return blurredContext.generateImage()
    }

    private static func drawCenteredLabel(_ text: String, in context: CGContext, size: CGSize) {
        let maxWidth = size.width - 10.0
        var fontSize = floor(size.height * 0.48)
        while true {
            let string: NSAttributedString = .initialize(string: text, color: .white, font: .bold(fontSize))
            let line = CTLineCreateWithAttributedString(string)
            let stringBounds = CTLineGetBoundsWithOptions(line, [.excludeTypographicLeading])
            if stringBounds.width <= maxWidth || fontSize <= 2.0 {
                context.saveGState()
                context.textMatrix = CGAffineTransform(scaleX: 1.0, y: -1.0)
                context.textPosition = CGPoint(
                    x: stringBounds.minX + floor((size.width - stringBounds.width) / 2.0),
                    y: stringBounds.maxY + floor((size.height - stringBounds.height) / 2.0)
                )
                CTLineDraw(line, context)
                context.restoreGState()
                return
            }
            fontSize -= 1.0
        }
    }

    private static func drawProgressRing(in context: CGContext, size: CGSize) {
        let lineWidth: CGFloat = 1.5
        let lineInset: CGFloat = 2.0
        let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
        let lineRadius = size.width * 0.5 - lineInset - lineWidth * 0.5
        context.setLineWidth(lineWidth)
        context.setStrokeColor(NSColor.white.cgColor)
        context.setLineCap(.round)

        context.addArc(center: center, radius: lineRadius, startAngle: CGFloat.pi * 0.5, endAngle: -CGFloat.pi * 0.5, clockwise: false)
        context.strokePath()

        let sectionAngle: CGFloat = CGFloat.pi / 11.0
        for i in stride(from: 1, to: 10, by: 2) {
            let startAngle = CGFloat.pi * 0.5 - CGFloat(i) * sectionAngle - sectionAngle * 0.15
            let endAngle = startAngle - sectionAngle * 0.75
            context.addArc(center: center, radius: lineRadius, startAngle: startAngle, endAngle: endAngle, clockwise: true)
            context.strokePath()
        }
    }
}
