import Foundation
import LoomGLTF
import ModelPreviewMessages
import ModelPreviewReaders

public enum ModelPreviewGLTF {
    package static func payload(data: Data, limits: ModelPreviewLimits) throws -> Data {
        do {
            return try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        } catch let error as GLTFError {
            switch error {
            case .notGLTF, .unsupported:
                throw ModelReaderError.unsupportedFormat
            case .limitExceeded:
                throw ModelReaderError.tooComplex
            case .malformed:
                throw ModelReaderError.malformed
            }
        }
    }
}
