import CoreGraphics
import CoreVideo
import VideoToolbox

public final class MacVideoPictures {
    private let session: VTPixelTransferSession
    private let pool: CVPixelBufferPool

    public init?(width: Int, height: Int) {
        let attributes = [
            kCVPixelBufferWidthKey: width, kCVPixelBufferHeightKey: height,
            kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
            kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary
        ] as CFDictionary
        var session: VTPixelTransferSession?
        var pool: CVPixelBufferPool?
        guard width > 0, height > 0, VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &session) == noErr,
              CVPixelBufferPoolCreate(nil, nil, attributes, &pool) == kCVReturnSuccess, let session, let pool else { return nil }
        (self.session, self.pool) = (session, pool)
    }

    deinit { VTPixelTransferSessionInvalidate(session) }

    public func picture(of frame: CVPixelBuffer) -> CGImage? {
        var target: CVPixelBuffer?
        var picture: CGImage?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &target) == kCVReturnSuccess, let target,
              VTPixelTransferSessionTransferImage(session, from: frame, to: target) == noErr,
              VTCreateCGImageFromCVPixelBuffer(target, options: nil, imageOut: &picture) == noErr else { return nil }
        return picture
    }
}
