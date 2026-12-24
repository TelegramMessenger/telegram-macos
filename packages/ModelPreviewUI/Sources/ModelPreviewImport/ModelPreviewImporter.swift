import Foundation
import ModelPreviewCore
import ModelPreviewGLTF
import PlatformModelMac

typealias ModelPreviewImportError = ModelPreviewGLTF.Failure

enum ModelPreviewImporter {
    static func importPayload(url: URL, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        let ext = url.pathExtension.lowercased()
        guard ModelPreviewFormat.importExtensions.contains(ext) else {
            throw ModelPreviewImportError.unsupportedFormat
        }
        if ModelPreviewFormat.gltfExtensions.contains(ext) {
            return try importGLTF(url: url, limits: limits)
        }
        do {
            return try MacModelImporter.importPayload(
                url: url,
                limits: limits,
                sceneKitExtensions: ModelPreviewFormat.sceneKitExtensions,
                supportedExtensions: ModelPreviewFormat.supportedExtensions
            )
        } catch let error as MacModelImportError {
            switch error {
            case .unsupportedFormat:
                throw ModelPreviewImportError.unsupportedFormat
            case .emptyModel:
                throw ModelPreviewImportError.emptyModel
            case .tooComplex:
                throw ModelPreviewImportError.tooComplex
            case .failed:
                throw ModelPreviewImportError.failed
            }
        }
    }

    static func importGLTF(url: URL, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        let handle: FileHandle
        do {
            handle = try FileHandle(forReadingFrom: url)
        } catch {
            throw ModelPreviewImportError.failed
        }
        defer { handle.closeFile() }
        let data = handle.readData(ofLength: Int(clamping: limits.maxFileSize) + 1)
        guard Int64(data.count) <= limits.maxFileSize else {
            throw ModelPreviewImportError.tooLarge
        }
        return try importGLTF(data: data, limits: limits)
    }

    static func importGLTF(data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        try ModelPreviewGLTF.payload(data: data, limits: limits)
    }
}
