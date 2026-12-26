import DocumentXPC
import Foundation
import PlatformServices
import PlatformWindows

final class WindowsRecognitionService {
    private let lock = NSLock()

    func prepare() {}

    func read(_ surface: DocumentSurface, control: IsolatedRequestControl, reportsProgress _: Bool) throws -> [DocumentRecognition] {
        guard let image = DocumentLimits.image(surface) else { throw IsolatedFailureCode.malformedInput }
        return try lock.withLock {
            let reader = WindowsTextReader(host: WindowsSystemTextHost()), session = reader.open(image)
            control.whenCancelled { reader.cancellations.forEach { $0() } }
            defer { control.whenCancelled(nil) }
            do {
                try reader.read(in: session)
            } catch WindowsTextReader.Failure.cancelled {
                throw IsolatedFailureCode.cancelled
            } catch WindowsTextReader.Failure.picture {
                throw IsolatedFailureCode.unsupportedInput
            }
            return (reader.texts ?? []).compactMap { line in
                line.text.map {
                    DocumentRecognition(kind: .text, text: $0, topLeft: line.topLeft, topRight: line.topRight,
                                        bottomLeft: line.bottomLeft, bottomRight: line.bottomRight, boundingBox: line.boundingBox)
                }
            }
        }
    }
}
