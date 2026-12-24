import Foundation
import DocumentXPC
import DocumentImportCore
import DocumentNative
import BoundedMemory
import PlatformDocumentMac
import PlatformServices

@available(macOS 14.0, *)
extension MacSubjectReader: @retroactive DocumentSubjectReader {}

@available(macOS 14.0, *)
enum DocumentSubjectLifting {
    struct Output {
        let subject: DocumentSubject
        let surface: DocumentSurface
    }

    static func lift(image: PlatformImage, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> Output?? {
        guard let reader = MacSubjectReader(image: image, byte: document_pixel_buffer_byte) else { return nil }
        return DocumentSubjectLift.lift(reader, at: point, register: register) { subject, rgba in
            let row = subject.width * 4
            guard let surface = DocumentLimits.makeSurface(width: subject.width, height: subject.height, clear: true),
                  SurfaceBytes.writeRows(rgba, from: 0, sourceRow: row, rowBytes: row, rows: subject.height, to: surface, at: 0, targetRow: surface.bytesPerRow) else { return nil }
            return Output(subject: subject, surface: surface)
        }
    }

    static func reply(surface: DocumentSurface, colorSpace: PlatformColorSpace, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> (metadata: Data, surface: DocumentSurface?)? {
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
}
