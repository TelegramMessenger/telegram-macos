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
            let reader = WindowsTextReader(host: WindowsSystemTextHost())
            control.whenCancelled { reader.cancel() }
            defer { control.whenCancelled(nil) }
            do {
                return try reader.read(image).map {
                    DocumentRecognition(kind: .text, text: $0.text, topLeft: $0.topLeft, topRight: $0.topRight,
                                        bottomLeft: $0.bottomLeft, bottomRight: $0.bottomRight, boundingBox: $0.boundingBox)
                }
            } catch WindowsTextReader.Failure.cancelled {
                throw IsolatedFailureCode.cancelled
            } catch WindowsTextReader.Failure.picture {
                throw IsolatedFailureCode.unsupportedInput
            }
        }
    }
}
