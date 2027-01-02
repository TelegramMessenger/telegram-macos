import Foundation
import LoomModelPayload
import ModelPreviewCore
import TelegramRust

public enum ModelReader {
    public typealias Picture = (width: Int, height: Int, pixels: Data)

    static let codes: [String: UInt64] = ["obj": 0, "stl": 1, "ply": 2, "usdz": 3, "usd": 4, "usda": 5, "usdc": 6]

    public static func payload(from data: Data, format: String, limits: ModelPreviewLimits = .standard,
                               texture: (_ data: Data, _ maximumDimension: Int) -> Picture?) throws -> Data {
        guard let code = codes[format] else { throw ModelReaderError.unsupportedFormat }
        guard Int64(data.count) <= limits.maxFileSize else { throw ModelReaderError.tooLarge }
        guard !data.isEmpty else { throw ModelReaderError.emptyModel }
        return try rustPayload(data: data, format: code, limits: limits, texture: texture)
    }

    package static func picture(from image: Data, limits: ModelPreviewLimits) -> Picture? {
        guard let answer = ModelPreviewRules.ask(57, request(image, limits: limits)), answer.count >= 16 else { return nil }
        return (ModelPreviewRules.number(answer[0 ..< 8]), ModelPreviewRules.number(answer[8 ..< 16]), Data(answer[16...]))
    }

    private static func request(_ data: Data, limits: ModelPreviewLimits) -> [UInt8] {
        var input = [UInt8]()
        input.reserveCapacity(120 + data.count)
        input.append(littleEndian: UInt64(clamping: limits.maxFileSize))
        for limit in [limits.maxMeshes, limits.maxMaterials, limits.maxTextures, limits.maxVertices, limits.maxTriangles, limits.maxTextureDimension,
                      limits.maxTextureBytes, limits.maxPayloadBytes, limits.maxJoints, limits.maxAnimationClips, limits.maxKeyframesPerTrack,
                      limits.maxTotalKeyframes, limits.maxNameBytes] {
            input.append(littleEndian: UInt64(clamping: limit))
        }
        input.append(littleEndian: UInt64(limits.maxAnimationDuration.bitPattern))
        input.append(contentsOf: data)
        return input
    }

    private static func rustPayload(data: Data, format: UInt64, limits: ModelPreviewLimits, texture: (Data, Int) -> Picture?) throws -> Data {
        let input = request(data, limits: limits)
        let initial = telegram_models_read(format, input, input.count)
        if initial.length > 0 { return try decodeAnswer(initial.bytes) }
        guard let session = initial.object else { throw ModelReaderError.malformed }
        defer { _ = loom_bridge_free(session) }
        var reply: [UInt8] = []
        while let response = telegram_models_step(session, reply, reply.count).bytes {
            guard response.first == 4 else { return try decodeAnswer(response) }
            guard response.count >= 9 else { throw ModelReaderError.malformed }
            let maxDim = ModelPreviewRules.number(response[1 ..< 9])
            guard let image = texture(Data(response[9...]), maxDim),
                  image.width >= 1, image.height >= 1, image.width <= maxDim, image.height <= maxDim,
                  image.pixels.count == image.width * image.height * 4 else {
                reply = [0]
                continue
            }
            reply = [1]
            reply.reserveCapacity(9 + image.pixels.count)
            reply.append(littleEndian: UInt32(image.width))
            reply.append(littleEndian: UInt32(image.height))
            reply.append(contentsOf: image.pixels)
        }
        throw ModelReaderError.malformed
    }

    private static func decodeAnswer(_ raw: [UInt8]?) throws -> Data {
        guard let raw, let tag = raw.first else { throw ModelReaderError.malformed }
        if tag == 0, raw.count == 2 { throw ModelReaderError(rawValue: raw[1]) ?? .malformed }
        guard tag == 1 else { throw ModelReaderError.malformed }
        return Data(raw.dropFirst())
    }
}
