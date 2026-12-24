import Foundation
import LoomGLTF
import ModelPreviewMessages
import ModelPreviewReaders
import PlatformServices

extension ModelPreviewGLTF {
    package static func host() -> IsolatedChannelHost {
        IsolatedChannelHost(limits: ModelPreviewRequest.messages, maximumChannels: 2) { channel, kind, body in
            guard kind == ModelPreviewRequest.open, let request = ModelPreviewRequest.read(body) else { return nil }
            let session = ImportSession(request)
            return IsolatedChannel.Handlers(onMessage: { [weak channel] message in
                guard let channel, channel.isOpen else { return }
                guard let reply = message.reply, message.attachments.isEmpty,
                      let result = session.answer(message.kind, message.body) else { return channel.close() }
                reply(result)
            }, onEnd: {})
        }
    }
}

private final class ImportSession {
    private let request: ModelPreviewRequest
    private var input: ModelPreviewPages?
    private var output = Data()
    private var offset = 0

    init(_ request: ModelPreviewRequest) {
        self.request = request
        input = ModelPreviewPages(inputCount: request.count)
    }

    func answer(_ kind: UInt16, _ body: Data) -> Data? {
        switch kind {
        case ModelPreviewRequest.upload:
            guard input?.append(body) == true else { return nil }
            guard let data = input?.complete else { return Data() }
            input = nil
            guard let payload = Self.payload(data, format: request.format, limits: request.trust.limits) else { return nil }
            output = payload.encoded()
            guard output.count <= request.trust.maximumReplyBytes else { return nil }
        case ModelPreviewRequest.download:
            guard input == nil, IsolatedReader.read(body, { try $0.integer(UInt32.self) }) == UInt32(offset) else { return nil }
        default:
            return nil
        }
        guard offset < output.count else { return nil }
        let page = ModelPreviewPages.page(output, at: offset)
        offset += min(ModelPreviewPages.size, output.count - offset)
        return page
    }

    private static func payload(_ data: Data, format: String, limits: ModelPreviewLimits) -> ModelPreviewPayload? {
        if ModelPreviewTrust.gltfFormats.contains(format) {
            guard GLTFImporter.isGLB(data) == (format == "glb") else { return nil }
            return try? ModelPreviewGLTF.payload(data: data, limits: limits)
        }
        let resources = ModelReaderResources(texture: { image, _ in ModelPreviewGLTF.texture(image, limits: limits) })
        return try? ModelReader.payload(from: data, format: format, limits: limits, resources: resources)
    }
}
