import Foundation
import SwiftSignalKit
import libwebp

private func scaledImage(_ image: CGImage, side: Int, inset: Int = 0) -> (image: CGImage, colorSpace: CGColorSpace)? {
    let scale = CGFloat(side - inset * 2) / CGFloat(max(1, max(image.width, image.height)))
    let width = max(1, Int((CGFloat(image.width) * scale).rounded()))
    let height = max(1, Int((CGFloat(image.height) * scale).rounded()))
    guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width + inset * 2, height: height + inset * 2, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        return nil
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: inset, y: inset, width: width, height: height))
    return context.makeImage().map { ($0, colorSpace) }
}

public func stickerWebP(from image: CGImage) -> (data: Data, size: CGSize)? {
    guard let scaled = scaledImage(image, side: 512)?.image, let data = convertToWebP(scaled, 90) else {
        return nil
    }
    return (data: data, size: CGSize(width: scaled.width, height: scaled.height))
}

@available(macOS 14.0, *)
public extension TextRecognizing {

    struct Subject {
        public let image: CGImage
        public let rect: CGRect
        
        public func stickerImage(outline: Bool = false) -> CGImage? {
            let inset = outline ? 10 : 0
            guard let (scaled, colorSpace) = scaledImage(image, side: 512, inset: inset) else {
                return nil
            }
            return outline ? Subject.outlined(scaled, width: CGFloat(inset), colorSpace: colorSpace) : scaled
        }

        public func stickerData(outline: Bool = false) -> Data? {
            guard let image = stickerImage(outline: outline) else {
                return nil
            }
            return convertToWebP(image, 90)
        }

        private static func dilateAlpha(_ alpha: [UInt8], width: Int, height: Int, radius: Int) -> [UInt8] {
            var dilated = [UInt8](repeating: 0, count: width * height)
            var rowHasAlpha = [Bool](repeating: false, count: height)
            for y in 0 ..< height {
                let rowStart = y * width
                for x in 0 ..< width where alpha[rowStart + x] != 0 {
                    rowHasAlpha[y] = true
                    break
                }
            }
            var offsetsByHalfWidth: [Int: [Int]] = [:]
            let radiusSquared = radius * radius
            for dy in -radius ... radius {
                let halfWidth = Int(Double(radiusSquared - dy * dy).squareRoot().rounded(.down))
                offsetsByHalfWidth[halfWidth, default: []].append(dy)
            }
            var prefix = [UInt8](repeating: 0, count: width)
            var suffix = [UInt8](repeating: 0, count: width)
            var rowMax = [UInt8](repeating: 0, count: width)
            for (halfWidth, verticalOffsets) in offsetsByHalfWidth {
                if halfWidth == 0 {
                    for sy in 0 ..< height where rowHasAlpha[sy] {
                        let sourceStart = sy * width
                        for dy in verticalOffsets {
                            let ty = sy + dy
                            if ty < 0 || ty >= height { continue }
                            let targetStart = ty * width
                            for x in 0 ..< width {
                                let value = alpha[sourceStart + x]
                                if value > dilated[targetStart + x] {
                                    dilated[targetStart + x] = value
                                }
                            }
                        }
                    }
                    continue
                }
                let window = halfWidth * 2 + 1
                for sy in 0 ..< height where rowHasAlpha[sy] {
                    let sourceStart = sy * width
                    var running: UInt8 = 0
                    for x in 0 ..< width {
                        let value = alpha[sourceStart + x]
                        if x % window == 0 {
                            running = value
                        } else if value > running {
                            running = value
                        }
                        prefix[x] = running
                    }
                    running = 0
                    for x in stride(from: width - 1, through: 0, by: -1) {
                        let value = alpha[sourceStart + x]
                        if x == width - 1 || (x + 1) % window == 0 {
                            running = value
                        } else if value > running {
                            running = value
                        }
                        suffix[x] = running
                    }
                    for x in 0 ..< width {
                        let left = max(0, x - halfWidth)
                        let right = min(width - 1, x + halfWidth)
                        if left / window == right / window {
                            rowMax[x] = left % window == 0 ? prefix[right] : suffix[left]
                        } else {
                            let leftMax = suffix[left]
                            let rightMax = prefix[right]
                            rowMax[x] = leftMax >= rightMax ? leftMax : rightMax
                        }
                    }
                    for dy in verticalOffsets {
                        let ty = sy + dy
                        if ty < 0 || ty >= height { continue }
                        let targetStart = ty * width
                        for x in 0 ..< width {
                            let value = rowMax[x]
                            if value > dilated[targetStart + x] {
                                dilated[targetStart + x] = value
                            }
                        }
                    }
                }
            }
            return dilated
        }

        private static func outlined(_ image: CGImage, width: CGFloat, colorSpace: CGColorSpace) -> CGImage? {
            let radius = Int(width.rounded())
            guard radius > 0 else {
                return image
            }
            let pixelWidth = image.width
            let pixelHeight = image.height
            let sourceBytesPerRow = image.bytesPerRow
            guard pixelWidth > 0, pixelHeight > 0, image.bitsPerComponent == 8, image.bitsPerPixel == 32, sourceBytesPerRow >= pixelWidth * 4, let rawData = image.dataProvider?.data as Data?, rawData.count >= pixelHeight * sourceBytesPerRow else {
                return nil
            }
            let source = [UInt8](rawData)
            var alpha = [UInt8](repeating: 0, count: pixelWidth * pixelHeight)
            for y in 0 ..< pixelHeight {
                let sourceRow = y * sourceBytesPerRow
                let alphaRow = y * pixelWidth
                for x in 0 ..< pixelWidth {
                    alpha[alphaRow + x] = source[sourceRow + x * 4 + 3]
                }
            }
            let dilated = dilateAlpha(alpha, width: pixelWidth, height: pixelHeight, radius: radius)
            let outputBytesPerRow = pixelWidth * 4
            var output = [UInt8](repeating: 0, count: pixelHeight * outputBytesPerRow)
            for y in 0 ..< pixelHeight {
                let sourceRow = y * sourceBytesPerRow
                let alphaRow = y * pixelWidth
                let outputRow = y * outputBytesPerRow
                for x in 0 ..< pixelWidth {
                    let dilatedAlpha = Int(dilated[alphaRow + x])
                    if dilatedAlpha == 0 { continue }
                    let sourceIndex = sourceRow + x * 4
                    let outputIndex = outputRow + x * 4
                    let sourceAlpha = Int(source[sourceIndex + 3])
                    if sourceAlpha == 255 {
                        output[outputIndex] = source[sourceIndex]
                        output[outputIndex + 1] = source[sourceIndex + 1]
                        output[outputIndex + 2] = source[sourceIndex + 2]
                        output[outputIndex + 3] = 255
                    } else if sourceAlpha == 0 {
                        let byte = UInt8(dilatedAlpha)
                        output[outputIndex] = byte
                        output[outputIndex + 1] = byte
                        output[outputIndex + 2] = byte
                        output[outputIndex + 3] = byte
                    } else {
                        let border = (dilatedAlpha * (255 - sourceAlpha) + 127) / 255
                        output[outputIndex] = UInt8(min(255, Int(source[sourceIndex]) + border))
                        output[outputIndex + 1] = UInt8(min(255, Int(source[sourceIndex + 1]) + border))
                        output[outputIndex + 2] = UInt8(min(255, Int(source[sourceIndex + 2]) + border))
                        output[outputIndex + 3] = UInt8(min(255, sourceAlpha + border))
                    }
                }
            }
            let outputData = Data(output)
            guard let provider = CGDataProvider(data: outputData as CFData) else {
                return nil
            }
            return CGImage(width: pixelWidth, height: pixelHeight, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: outputBytesPerRow, space: colorSpace, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private static let subjectQueue = Queue(name: "org.telegram.Vision.subject", qos: .userInitiated)
    
    static func prewarmSubjectLifting() {
        documentClient.prewarmSubjectLifting()
    }

    static func liftSubject(_ cgImage: CGImage, at point: CGPoint?) -> Signal<Subject?, NoError> {
        return Signal { subscriber in
            let cgImage = limitedImage(cgImage, maxSide: 2560)
            let request = documentClient.liftSubject(image: cgImage, point: point, completion: { result in
                subscriber.putNext(result.map { Subject(image: $0.image, rect: $0.rect) })
                subscriber.putCompletion()
            })
            return ActionDisposable {
                request.cancel()
            }
        } |> runOn(subjectQueue)
    }

    private static func limitedImage(_ image: CGImage, maxSide: Int) -> CGImage {
        let side = max(image.width, image.height)
        guard side > maxSide else {
            return image
        }
        return scaledImage(image, side: maxSide)?.image ?? image
    }
}
