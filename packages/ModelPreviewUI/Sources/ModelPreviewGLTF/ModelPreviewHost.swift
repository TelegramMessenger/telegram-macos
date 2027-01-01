import Foundation
import LoomGLTF
import ModelPreviewMessages
import ModelPreviewReaders
import PlatformServices

extension ModelPreviewGLTF {
    public static func host() -> IsolatedChannelHost { host(reading: portablePayload) }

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

    private static func portablePayload(_ data: Data, format: String, limits: ModelPreviewLimits) throws -> Data {
        if ModelPreviewTrust.gltfFormats.contains(format) {
            guard GLTFImporter.isGLB(data) == (format == "glb") else { throw ModelReaderError.unsupportedFormat }
            return try payload(data: data, limits: limits)
        }
        let resources = ModelReaderResources(texture: { image, _ in ModelReader.picture(from: image, limits: limits) })
        return try ModelReader.payload(from: data, format: format, limits: limits, resources: resources)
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
                guard let payload = try? read(data, request.format, request.trust.limits), payload.count <= request.trust.maximumReplyBytes else { return nil }
                output = payload
            }
            guard input == nil, offset < output.count else { return nil }
            defer { offset += min(ModelPreviewPages.size, output.count - offset) }
            return ModelPreviewPages.page(output, at: offset)
        default:
            return nil
        }
    }
}
