import Foundation
import LoomGLTF
import ModelPreviewMessages

package enum ModelPreviewGLTF {
    package enum Failure: Error {
        case unsupportedFormat
        case tooLarge
        case emptyModel
        case tooComplex
        case failed
    }

    package static func payload(data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        do {
            return try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        } catch let error as GLTFError {
            switch error {
            case .notGLTF, .unsupported:
                throw Failure.unsupportedFormat
            case .limitExceeded:
                throw Failure.tooComplex
            case .malformed:
                throw Failure.failed
            }
        }
    }
}
