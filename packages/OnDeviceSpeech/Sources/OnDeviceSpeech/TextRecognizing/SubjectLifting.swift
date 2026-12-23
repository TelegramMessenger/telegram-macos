#if os(macOS)
import Foundation; import LoomCore; import LoomUI
import SwiftSignalKit
import libwebp

private func scaledPicture(_ image: LoomPixelImage, side: Int, inset: CGFloat = 0) -> LoomPictureDrawing {
    let scale = (CGFloat(side) - inset * 2) / CGFloat(max(1, max(image.width, image.height)))
    let width = max(1, (CGFloat(image.width) * scale).rounded())
    let height = max(1, (CGFloat(image.height) * scale).rounded())
    var picture = LoomPictureDrawing(size: CGSize(width: width + inset * 2, height: height + inset * 2), space: LoomColorSpace(name: LoomColorSpace.sRGB))
    picture.draw(image, in: CGRect(x: inset, y: inset, width: width, height: height), quality: .high)
    return picture
}

public func stickerWebP(from image: CGImage) -> (data: Data, size: CGSize)? {
    guard let scaled = scaledPicture(image, side: 512).image(), let data = convertToWebP(scaled, 90) else {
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
            let picture = scaledPicture(image, side: 512, inset: CGFloat(inset))
            return outline ? picture.image { Subject.outline(&$0, width: $1, height: $2, bytesPerRow: $3, radius: inset) } : picture.image()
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

        private static func outline(_ pixels: inout [UInt8], width: Int, height: Int, bytesPerRow: Int, radius: Int) {
            var alpha = [UInt8](repeating: 0, count: width * height)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    alpha[y * width + x] = pixels[y * bytesPerRow + x * 4 + 3]
                }
            }
            let dilated = dilateAlpha(alpha, width: width, height: height, radius: radius)
            for y in 0 ..< height {
                for x in 0 ..< width {
                    let border = (Int(dilated[y * width + x]) * (255 - Int(alpha[y * width + x])) + 127) / 255
                    guard border > 0 else { continue }
                    let start = y * bytesPerRow + x * 4
                    for index in start ..< start + 4 {
                        pixels[index] = UInt8(min(255, Int(pixels[index]) + border))
                    }
                }
            }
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
        return scaledPicture(image, side: maxSide).image() ?? image
    }
}
#endif
