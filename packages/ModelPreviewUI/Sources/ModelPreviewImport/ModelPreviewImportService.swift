import Foundation
import IsolatedXPC
import ModelPreviewCore
import PlatformServices

public enum ModelPreviewImportService {
    private static let workDirectory = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("model-preview-import", isDirectory: true)

    public static func run() -> Never {
        XPCIsolatedHelper.run(.modelPreview, prepare: { try? FileManager.default.removeItem(at: workDirectory) }, messageWork: answer)
    }

    static func answer(_ request: IsolatedHelperRequest, isCancelled: () -> Bool) -> Result<IsolatedMessage, IsolatedFailureCode> {
        guard let trust = ModelPreviewTrust(request.operation), let format = trust.format(of: request.message) else { return .failure(.malformedInput) }
        return payload(of: request.attachments.files[0], format: format, limits: trust.limits)
            .mapError(\.failureCode)
            .flatMap { IsolatedMessage(bulk: $0).map(Result.success) ?? .failure(.resourceLimit) }
    }

    static func payload(of file: FileHandle, format: String, limits: ModelPreviewLimits) -> Result<Data, ModelPreviewImportError> {
        let directory = workDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: directory)
        }
        let url = directory.appendingPathComponent("model").appendingPathExtension(format)
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: nil)
            try copy(file, to: url, maximumSize: limits.maxFileSize)
        } catch let error as ModelPreviewImportError {
            return .failure(error)
        } catch {
            return .failure(.failed)
        }

        do {
            let payload = try autoreleasepool {
                try ModelPreviewImporter.importPayload(url: url, limits: limits)
            }
            try payload.validate(limits: limits)
            let data = payload.encoded()
            let maxBytes = min(limits.maxPayloadBytes, ModelPreviewAdmission.maximumReplyBytesPerRequest)
            guard data.count <= maxBytes else { return .failure(.tooComplex) }
            return .success(data)
        } catch let error as ModelPreviewImportError {
            return .failure(error)
        } catch ModelPreviewPayloadError.limitExceeded {
            return .failure(.tooComplex)
        } catch {
            return .failure(.failed)
        }
    }

    private static func copy(_ file: FileHandle, to url: URL, maximumSize: Int64) throws {
        guard ModelPreviewFileDescriptor.acceptable(file.fileDescriptor, maximumSize: maximumSize) else {
            throw ModelPreviewImportError.failed
        }
        guard FileManager.default.createFile(atPath: url.path, contents: nil, attributes: nil), let output = FileHandle(forWritingAtPath: url.path) else {
            throw ModelPreviewImportError.failed
        }
        defer {
            output.closeFile()
        }
        file.seek(toFileOffset: 0)
        var total: Int64 = 0
        while true {
            let done: Bool = try autoreleasepool {
                let chunk = file.readData(ofLength: 1 << 20)
                if chunk.isEmpty {
                    return true
                }
                total += Int64(chunk.count)
                guard total <= maximumSize else {
                    throw ModelPreviewImportError.tooLarge
                }
                output.write(chunk)
                return false
            }
            if done {
                break
            }
        }
    }
}

private extension ModelPreviewImportError {
    var failureCode: IsolatedFailureCode {
        switch self {
        case .unsupportedFormat: return .unsupportedInput
        case .tooLarge, .tooComplex: return .resourceLimit
        case .emptyModel, .failed: return .malformedInput
        }
    }
}
