import BoundedMemory
import IOSurface
import Vision

public typealias MacDocumentPixelBuffer = CVPixelBuffer

@available(macOS 10.15, *)
public final class MacDocumentReader {
    public typealias Reading = (text: String?, confidence: Float, topLeft: CGPoint, topRight: CGPoint, bottomLeft: CGPoint, bottomRight: CGPoint, boundingBox: CGRect)

    public enum Kind {
        case text, qr
    }

    public enum Picture {
        case image(CGImage), buffer(CVPixelBuffer)
    }

    public struct Session {
        fileprivate let handler: VNImageRequestHandler
    }

    let text = VNRecognizeTextRequest()
    let qr = VNDetectBarcodesRequest()

    public init() {
        text.preferBackgroundProcessing = true
        text.usesLanguageCorrection = true
        text.recognitionLevel = .accurate
        if #available(macOS 13.0, *) {
            text.revision = VNRecognizeTextRequestRevision3
            text.automaticallyDetectsLanguage = true
        }
        qr.preferBackgroundProcessing = true
        qr.symbologies = [.qr]
    }

    public var cancellations: [() -> Void] {
        [text, qr].map { request in { request.cancel() } }
    }

    public var texts: [Reading]? {
        text.results?.map { observation in
            let candidate = observation.topCandidates(1).first
            return Self.reading(observation, text: candidate?.string, confidence: candidate?.confidence ?? 0)
        }
    }

    public var codes: [Reading]? {
        qr.results?.map { Self.reading($0, text: $0.payloadStringValue, confidence: $0.confidence) }
    }

    public func report(_ progress: ((Double) -> Void)?) {
        if let progress {
            text.progressHandler = { _, fraction, _ in progress(fraction) }
        } else {
            text.setValue(nil, forKey: "progressHandler")
        }
    }

    public func open(_ picture: Picture) -> Session {
        switch picture {
        case let .image(image): return Session(handler: VNImageRequestHandler(cgImage: image))
        case let .buffer(buffer): return Session(handler: VNImageRequestHandler(cvPixelBuffer: buffer))
        }
    }

    public func read(_ kinds: [Kind], in session: Session) throws {
        try session.handler.perform(kinds.map { kind -> VNRequest in kind == .text ? text : qr })
    }

    public static func makePixelBuffer(_ surface: IOSurface) -> MacDocumentPixelBuffer? {
        guard surface.pixelFormat == kCVPixelFormatType_32RGBA || surface.pixelFormat == kCVPixelFormatType_32BGRA else { return nil }
        guard let buffer = SurfaceBytes.pixelBuffer(surface),
              CVPixelBufferGetWidth(buffer) == surface.width, CVPixelBufferGetHeight(buffer) == surface.height,
              CVPixelBufferGetBytesPerRow(buffer) == surface.bytesPerRow, CVPixelBufferGetPixelFormatType(buffer) == surface.pixelFormat else { return nil }
        CVBufferSetAttachment(buffer, kCVImageBufferCGColorSpaceKey, CGColorSpaceCreateDeviceRGB(), .shouldPropagate)
        CVBufferSetAttachment(buffer, kCVImageBufferAlphaChannelModeKey, kCVImageBufferAlphaChannelMode_PremultipliedAlpha, .shouldPropagate)
        return buffer
    }

    private static func reading(_ observation: VNRectangleObservation, text: String?, confidence: Float) -> Reading {
        (text, confidence, observation.topLeft, observation.topRight, observation.bottomLeft, observation.bottomRight, observation.boundingBox)
    }
}
