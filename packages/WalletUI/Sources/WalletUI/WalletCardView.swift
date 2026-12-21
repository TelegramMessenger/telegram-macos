import QuartzCore
import CoreText
import Metal
import MetalEngine
import WalletContext

#if arch(arm64)
func walletDiamondRefractionTexture(_ image: CGImage) -> MTLTexture? {
    let width = image.width
    let height = image.height
    guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue) else {
        return nil
    }
    context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    guard let drawn = context.makeImage()?.dataProvider?.data as Data?, drawn.count == width * height * 4 else {
        return nil
    }
    let bytes = [UInt8](drawn)
    let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
    descriptor.usage = .shaderRead
    guard let texture = MetalEngine.shared.device.makeTexture(descriptor: descriptor) else {
        return nil
    }
    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, withBytes: bytes, bytesPerRow: width * 4)
    return texture
}
#endif
