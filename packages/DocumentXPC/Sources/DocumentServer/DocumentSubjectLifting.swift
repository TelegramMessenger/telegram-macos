import Foundation
import DocumentXPC
import DocumentImportCore
import DocumentNative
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
            makeSurface(subject: subject, rgba: rgba).map { Output(subject: subject, surface: $0) }
        }
    }

    static func reply(surface: DocumentSurface, colorSpace: PlatformColorSpace, point: CGPoint?, register: (([() -> Void]) -> Void)? = nil) -> (metadata: Data, surface: DocumentSurface?)? {
        guard let image = DocumentSurfaceImage.make(surface, colorSpace: colorSpace),
              let reader = MacSubjectReader(image: image, byte: document_pixel_buffer_byte) else { return nil }
        return DocumentSubjectLift.reply(reader, at: point, register: register, surface: makeSurface)
    }

    private static func makeSurface(subject: DocumentSubject, rgba: Data) -> DocumentSurface? {
        let row = subject.width * 4
        guard let surface = DocumentLimits.makeSurface(width: subject.width, height: subject.height, clear: true),
              surface.writeRows(rgba, from: 0, sourceRow: row, rowBytes: row, rows: subject.height, at: 0, targetRow: surface.bytesPerRow) else { return nil }
        return surface
    }
}
