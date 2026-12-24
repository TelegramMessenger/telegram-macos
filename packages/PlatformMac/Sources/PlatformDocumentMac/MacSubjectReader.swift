import BoundedMemory
import MacPixels
import PlatformServices
import Vision

@available(macOS 14.0, *)
public final class MacSubjectReader {
    public typealias Mask = (instances: IndexSet, width: Int, height: Int, label: (Int, Int) -> Int)
    public typealias Pixels = (width: Int, height: Int, bytesPerRow: Int, copy: () -> Data?)

    private let handler: VNImageRequestHandler
    private let request = VNGenerateForegroundInstanceMaskRequest()
    private let byte: (CVPixelBuffer, Int, Int) -> Int32

    public init(image: CGImage, byte: @escaping (CVPixelBuffer, Int, Int) -> Int32) {
        handler = VNImageRequestHandler(cgImage: image, options: [:])
        self.byte = byte
    }

    public convenience init?(image: PlatformImage, byte: @escaping (CVPixelBuffer, Int, Int) -> Int32) {
        guard let cgImage = image.cgImage else { return nil }
        self.init(image: cgImage, byte: byte)
    }

    public func cancel() { request.cancel() }

    public func read() throws -> Mask? {
        try handler.perform([request])
        return request.results?.first.map { observation in
            let mask = observation.instanceMask
            return (observation.allInstances, CVPixelBufferGetWidth(mask), CVPixelBufferGetHeight(mask), { [byte] x, y in Int(byte(mask, y, x)) })
        }
    }

    public func pixels(of instances: IndexSet) throws -> Pixels? {
        guard let observation = request.results?.first else { return nil }
        let buffer = try observation.generateMaskedImage(ofInstances: instances, from: handler, croppedToInstancesExtent: false)
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, let surface = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() as IOSurface? else { return nil }
        return (surface.width, surface.height, surface.bytesPerRow, {
            withExtendedLifetime(buffer) { SurfaceBytes.copy(surface, offset: 0, count: surface.bytesPerRow * surface.height) }
        })
    }
}
