import Foundation
import IsolatedXPC
import ModelPreviewCore
import ModelPreviewGLTF
import ModelPreviewReaders
import PlatformRasterMac
import PlatformServices

public enum ModelPreviewImportService {
    public static func run() -> Never { XPCIsolatedHelper.run(.modelPreview, messageWork: answer) }

    static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode> {
        guard let trust = ModelPreviewTrust(request.operation), let format = trust.format(of: request.message) else { return .failure(.malformedInput) }
        let limits = trust.limits
        do {
            let model = try autoreleasepool {
                try payload(from: read(request.attachments.files[0], maximumBytes: limits.maxFileSize), format: format, limits: limits)
            }
            _ = try ModelPreviewSummary(model, limits: limits)
            guard model.count <= limits.maximumReplyBytes, let reply = IsolatedMessage(bulk: model) else { return .failure(.resourceLimit) }
            return .success(reply)
        } catch let error as ModelReaderError {
            return .failure(error.failureCode)
        } catch ModelPreviewPayloadError.limitExceeded {
            return .failure(.resourceLimit)
        } catch {
            return .failure(.malformedInput)
        }
    }

    static func payload(from data: Data, format: String, limits: ModelPreviewLimits) throws -> Data {
        if ModelPreviewFormat.gltfExtensions.contains(format) {
            return try ModelPreviewGLTF.payload(data: data, limits: limits)
        }
        return try ModelReader.payload(from: data, format: format, limits: limits, resources: ModelReaderResources(texture: { image, side in
            MacRaster.thumbnail(of: image, maximumDimension: side).map { ($0.width, $0.height, $0.pixels) }
        }))
    }

    private static func read(_ file: FileHandle, maximumBytes: Int64) throws -> Data {
        let files = Platform.current.regularFiles
        guard let size = files.readOnlySize(file, maximumBytes: maximumBytes) else { throw ModelReaderError.malformed }
        var data = Data(capacity: Int(size))
        guard files.readChunks(file, size: size, consume: { data.append(contentsOf: $0) }) else { throw ModelReaderError.malformed }
        return data
    }
}

private extension ModelReaderError {
    var failureCode: IsolatedFailureCode {
        switch self {
        case .unsupportedFormat: return .unsupportedInput
        case .tooLarge, .tooComplex: return .resourceLimit
        case .emptyModel, .malformed: return .malformedInput
        }
    }
}
