import Foundation
import ModelPreviewCore
import ModelPreviewGLTF
import ModelPreviewReaders
import PlatformRasterMac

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
        let data = try read(url, limits: limits)
        let resources = ModelReaderResources(file: ModelReaderResources.files(in: url.deletingLastPathComponent()),
                                             texture: texture)
        do {
            return try ModelReader.payload(from: data, format: ext, limits: limits, resources: resources)
        } catch let error as ModelReaderError {
            switch error {
            case .unsupportedFormat:
                throw ModelPreviewImportError.unsupportedFormat
            case .tooLarge:
                throw ModelPreviewImportError.tooLarge
            case .emptyModel:
                throw ModelPreviewImportError.emptyModel
            case .tooComplex:
                throw ModelPreviewImportError.tooComplex
            case .malformed:
                throw ModelPreviewImportError.failed
            }
        }
    }

    static func importGLTF(url: URL, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        try importGLTF(data: read(url, limits: limits), limits: limits)
    }

    static func importGLTF(data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        try ModelPreviewGLTF.payload(data: data, limits: limits)
    }

    private static func texture(from data: Data, maximumDimension: Int) -> ModelPreviewPayload.Texture? {
        MacRaster.thumbnail(of: data, maximumDimension: maximumDimension).map { ModelPreviewPayload.Texture(width: $0.width, height: $0.height, pixels: $0.pixels) }
    }

    private static func read(_ url: URL, limits: ModelPreviewLimits) throws -> Data {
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
        return data
    }
}
