import Foundation
import DocumentXPC
import DocumentNative
import BoundedMemory

@available(macOS 14.0, *)
struct DocumentSubjectLifting {
    let image: CGImage
    let point: CGPoint?

    struct Output {
        let subject: DocumentSubject
        let surface: IOSurface
    }

    static func lift(image: CGImage, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> Output?? {
        DocumentParser.liftSubject(Self(image: image, point: point), register: register)
    }

    static func reply(surface: IOSurface, colorSpace: CGColorSpace, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> (metadata: Data, surface: IOSurface?)? {
        guard let image = DocumentSurfaceImage.make(surface, colorSpace: colorSpace) else { return nil }
        switch lift(image: image, point: point, register: register) {
        case .none:
            return nil
        case .some(.none):
            return (Data(), nil)
        case let .some(.some(result)):
            guard let metadata = DocumentWire.encode(result.subject) else { return nil }
            return (metadata, result.surface)
        }
    }

    static func subject(_ buffer: CVPixelBuffer) -> Output?? {
        guard CVPixelBufferGetPixelFormatType(buffer) == kCVPixelFormatType_32BGRA, let source = CVPixelBufferGetIOSurface(buffer)?.takeUnretainedValue() as IOSurface? else {
            return nil
        }
        let width = source.width
        let height = source.height
        let rowBytes = source.bytesPerRow
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: rowBytes), let data = SurfaceBytes.copy(source, offset: 0, count: rowBytes * height) else {
            return nil
        }
        guard let (subject, rgba) = DocumentSubject.crop(bgra: data, width: width, height: height, bytesPerRow: rowBytes) else { return .some(nil) }
        let row = subject.width * 4
        guard let surface = DocumentLimits.makeSurface(width: subject.width, height: subject.height, clear: true),
              SurfaceBytes.writeRows(rgba, from: 0, sourceRow: row, rowBytes: row, rows: subject.height, to: surface, at: 0, targetRow: surface.bytesPerRow) else { return nil }
        return .some(Output(subject: subject, surface: surface))
    }
}
