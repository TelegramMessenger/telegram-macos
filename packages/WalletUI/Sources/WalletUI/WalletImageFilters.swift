import Accelerate
import CoreGraphics
import Foundation

enum WalletImageFilters {
    static func alphaPlane(_ image: CGImage) -> [UInt8]? {
        let width = image.width
        let height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else {
            return nil
        }
        context.setBlendMode(.copy)
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var plane = [UInt8](repeating: 0, count: width * height)
        var source = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
        let error = plane.withUnsafeMutableBytes { bytes -> vImage_Error in
            var target = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
            return vImageExtractChannel_ARGB8888(&source, &target, 3, vImage_Flags(kvImageNoFlags))
        }
        return error == kvImageNoError ? plane : nil
    }

    static func dilate(_ plane: inout [UInt8], width: Int, height: Int, radius: CGFloat) -> Bool {
        let reach = radius < 5 ? radius.rounded(.down) : radius + 0.25
        let side = Int(reach) * 2 + 1
        guard side > 1, plane.count == width * height else {
            return plane.count == width * height
        }
        let center = side / 2
        var kernel = [UInt8](repeating: 255, count: side * side)
        for y in 0 ..< side {
            for x in 0 ..< side {
                let dx = CGFloat(x - center)
                let dy = CGFloat(y - center)
                if dx * dx + dy * dy <= reach * reach {
                    kernel[y * side + x] = 0
                }
            }
        }
        var output = [UInt8](repeating: 0, count: plane.count)
        let error = plane.withUnsafeMutableBytes { input -> vImage_Error in
            output.withUnsafeMutableBytes { result -> vImage_Error in
                var source = vImage_Buffer(data: input.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var target = vImage_Buffer(data: result.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                return vImageDilate_Planar8(&source, &target, 0, 0, kernel, vImagePixelCount(side), vImagePixelCount(side), vImage_Flags(kvImageNoFlags))
            }
        }
        guard error == kvImageNoError else {
            return false
        }
        plane = output
        return true
    }

    static func blur(_ plane: inout [UInt8], width: Int, height: Int, sigma: CGFloat, extendEdges: Bool) -> Bool {
        guard plane.count == width * height else {
            return false
        }
        guard sigma > 0.01 else {
            return true
        }
        let flags = vImage_Flags(extendEdges ? kvImageEdgeExtend : kvImageBackgroundColorFill)
        let count = plane.count
        var output = [UInt8](repeating: 0, count: count)
        let error = plane.withUnsafeMutableBytes { input -> vImage_Error in
            output.withUnsafeMutableBytes { result -> vImage_Error in
                var source = vImage_Buffer(data: input.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var target = vImage_Buffer(data: result.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                if sigma <= 5 {
                    let (kernel, divisor) = gaussianKernel(sigma: sigma)
                    let size = UInt32(kernel.count)
                    let error = vImageConvolve_Planar8(&source, &target, nil, 0, 0, kernel, 1, size, divisor, 0, flags)
                    guard error == kvImageNoError else {
                        return error
                    }
                    return vImageConvolve_Planar8(&target, &source, nil, 0, 0, kernel, size, 1, divisor, 0, flags)
                }
                let box = boxWidth(sigma: sigma)
                for pass in 0 ..< 3 {
                    let error = pass % 2 == 0
                        ? vImageBoxConvolve_Planar8(&source, &target, nil, 0, 0, box, box, 0, flags)
                        : vImageBoxConvolve_Planar8(&target, &source, nil, 0, 0, box, box, 0, flags)
                    guard error == kvImageNoError else {
                        return error
                    }
                }
                memcpy(source.data, target.data, count)
                return kvImageNoError
            }
        }
        return error == kvImageNoError
    }

    private static let invertTable: [Pixel_8] = (0 ... 255).map { Pixel_8(255 - $0) }

    static func invert(_ plane: inout [UInt8], width: Int, height: Int) -> Bool {
        guard plane.count == width * height, width > 0, height > 0 else {
            return false
        }
        let error = plane.withUnsafeMutableBytes { bytes -> vImage_Error in
            var buffer = vImage_Buffer(data: bytes.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
            return vImageTableLookUp_Planar8(&buffer, &buffer, invertTable, vImage_Flags(kvImageDoNotTile))
        }
        return error == kvImageNoError
    }

    static func image(alpha plane: [UInt8], width: Int, height: Int, white: Bool) -> CGImage? {
        guard width > 0, height > 0, plane.count == width * height, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let data = context.data else {
            return nil
        }
        var zero = [UInt8](repeating: 0, count: white ? 0 : plane.count)
        var alpha = plane
        let error = alpha.withUnsafeMutableBytes { alphaBytes -> vImage_Error in
            zero.withUnsafeMutableBytes { zeroBytes -> vImage_Error in
                var alphaBuffer = vImage_Buffer(data: alphaBytes.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var colorBuffer = white ? alphaBuffer : vImage_Buffer(data: zeroBytes.baseAddress, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width)
                var target = vImage_Buffer(data: data, height: vImagePixelCount(height), width: vImagePixelCount(width), rowBytes: width * 4)
                return vImageConvert_Planar8toARGB8888(&colorBuffer, &colorBuffer, &colorBuffer, &alphaBuffer, &target, vImage_Flags(kvImageNoFlags))
            }
        }
        return error == kvImageNoError ? context.makeImage() : nil
    }

    private static func boxWidth(sigma: CGFloat) -> UInt32 {
        let ideal = (4 * sigma * sigma + 1).squareRoot()
        var width = max(1, Int(ideal.rounded()))
        if width % 2 == 0 {
            width += ideal >= CGFloat(width) ? 1 : -1
        }
        return UInt32(max(1, width))
    }

    private static func gaussianKernel(sigma: CGFloat) -> ([Int16], Int32) {
        let radius = max(1, Int(ceil(sigma * 3)))
        let weights = (-radius ... radius).map { exp(-CGFloat($0 * $0) / (2 * sigma * sigma)) }
        let total = weights.reduce(0, +)
        let divisor: Int32 = 1 << 14
        var kernel = weights.map { Int16(($0 / total * CGFloat(divisor)).rounded()) }
        let sum = kernel.reduce(Int32(0)) { $0 + Int32($1) }
        kernel[radius] += Int16(divisor - sum)
        return (kernel, divisor)
    }
}
