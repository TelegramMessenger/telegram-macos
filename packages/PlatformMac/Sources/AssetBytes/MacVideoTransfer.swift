import VideoToolbox

public final class MacVideoTransfer {
    private let session: VTPixelTransferSession

    public init?() {
        var created: VTPixelTransferSession?
        guard VTPixelTransferSessionCreate(allocator: nil, pixelTransferSessionOut: &created) == noErr, let created else { return nil }
        session = created
    }

    deinit { VTPixelTransferSessionInvalidate(session) }

    public func transfer(from source: AnyObject, to destination: AnyObject) -> Bool {
        guard source !== destination, CFGetTypeID(source) == CVPixelBufferGetTypeID(),
              CFGetTypeID(destination) == CVPixelBufferGetTypeID() else { return false }
        let target = destination as! CVPixelBuffer
        guard CVPixelBufferGetPixelFormatType(target) == kCVPixelFormatType_32BGRA else { return false }
        return VTPixelTransferSessionTransferImage(session, from: source as! CVPixelBuffer, to: target) == noErr
    }
}
