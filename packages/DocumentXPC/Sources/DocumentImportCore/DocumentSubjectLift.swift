import DocumentMessages
import DocumentRecords
import Foundation

public protocol DocumentSubjectReader {
    typealias Mask = (instances: IndexSet, width: Int, height: Int, label: (Int, Int) -> Int)
    typealias Pixels = (width: Int, height: Int, bytesPerRow: Int, copy: () -> Data?)
    func cancel()
    func read() throws -> Mask?
    func pixels(of instances: IndexSet) throws -> Pixels?
}

public enum DocumentSubjectLift {
    public static func lift<Reader: DocumentSubjectReader, Output>(_ reader: Reader, at point: CGPoint?, register: (([() -> Void]) -> Void)?, output: (DocumentSubject, Data) -> Output?) -> Output?? {
        register?([reader.cancel])
        defer { register?([]) }
        do {
            guard let mask = try reader.read() else { return .some(nil) }
            let instances = DocumentSubject.instances(mask.instances, at: point, width: mask.width, height: mask.height, label: mask.label)
            guard !instances.isEmpty else { return .some(nil) }
            guard let pixels = try reader.pixels(of: instances), DocumentLimits.validPixels(width: pixels.width, height: pixels.height, bytesPerRow: pixels.bytesPerRow),
                  let bgra = pixels.copy() else { return nil }
            guard let (subject, rgba) = DocumentSubject.crop(bgra: bgra, width: pixels.width, height: pixels.height, bytesPerRow: pixels.bytesPerRow) else { return .some(nil) }
            guard let result = output(subject, rgba) else { return nil }
            return .some(result)
        } catch {
            return .some(nil)
        }
    }

    public static func reply<Reader: DocumentSubjectReader, Surface>(_ reader: Reader, at point: CGPoint?, register: (([() -> Void]) -> Void)?,
                                                                     surface: (DocumentSubject, Data) -> Surface?) -> (metadata: Data, surface: Surface?)? {
        guard let lifted = lift(reader, at: point, register: register, output: { subject, rgba -> (Data, Surface)? in
            guard let metadata = DocumentRecordWire.encode(subject), let surface = surface(subject, rgba) else { return nil }
            return (metadata, surface)
        }) else { return nil }
        return lifted.map { ($0.0, $0.1) } ?? (Data(), nil)
    }
}
