import Foundation
import LoomGLTF
import ModelPreviewCore
import PlatformServices

public enum ModelPreviewGLTF {
    public static func host() -> IsolatedChannelHost {
        host { data, format, limits in
            try payload(from: data, format: format, limits: limits) { image, _ in ModelReader.picture(from: image, limits: limits) }
        }
    }

    package static func host(reading read: @escaping (_ data: Data, _ format: String, _ limits: ModelPreviewLimits) throws -> Data) -> IsolatedChannelHost {
        IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 2) { channel, kind, body in
            guard kind == ModelPreviewRequest.open, let request = ModelPreviewRequest.read(body) else { return nil }
            let session = ImportSession(request, read)
            return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
                guard let channel, channel.isOpen else { return }
                guard let reply = message.reply, message.attachments.isEmpty,
                      let result = session.answer(message.kind, message.body) else { return channel.close() }
                reply(result)
            }, onEnd: {})
        }
    }

    static func payload(from data: Data, format: String, limits: ModelPreviewLimits, texture: (_ data: Data, _ maximumDimension: Int) -> ModelReader.Picture?) throws -> Data {
        let model: Data
        if ModelPreviewTrust.gltfFormats.contains(format) {
            model = try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
            guard GLTFImporter.isGLB(data) == (format == "glb") else { throw ModelReaderError.unsupportedFormat }
        } else {
            model = try ModelReader.payload(from: data, format: format, limits: limits, texture: texture)
        }
        _ = try ModelPreviewSummary(model, limits: limits)
        return model
    }
}

private final class ImportSession {
    private let request: ModelPreviewRequest
    private let read: (Data, String, ModelPreviewLimits) throws -> Data
    private var input: ModelPreviewPages?
    private var output = Data()
    private var offset = 0

    init(_ request: ModelPreviewRequest, _ read: @escaping (Data, String, ModelPreviewLimits) throws -> Data) {
        self.request = request
        self.read = read
        input = ModelPreviewPages(inputCount: request.count)
    }

    func answer(_ kind: UInt16, _ body: Data) -> Data? {
        switch kind {
        case ModelPreviewRequest.upload:
            guard input?.append(body) == true else { return nil }
            return Data()
        case ModelPreviewRequest.download:
            guard IsolatedReader.read(body, { try $0.integer(UInt32.self) }) == UInt32(offset) else { return nil }
            if let data = input?.complete {
                input = nil
                guard let payload = try? read(data, request.format, request.trust.limits), payload.count <= request.maximumReplyBytes else { return nil }
                output = payload
            }
            guard input == nil, let part = ModelPreviewPages.next(at: offset, done: offset, of: output.count) else { return nil }
            defer { offset += part.length }
            return ModelPreviewPages.page(output, at: offset)
        default:
            return nil
        }
    }
}
