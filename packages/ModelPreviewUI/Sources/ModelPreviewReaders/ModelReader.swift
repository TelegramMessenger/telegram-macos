import Foundation
import LoomModelPayload
import TelegramRust

public enum ModelReader {
    private static let codes: [String: UInt64] = ["obj": 0, "stl": 1, "ply": 2, "usdz": 3, "usd": 4, "usda": 5, "usdc": 6]
    public static let formats = Set(codes.keys)

    public static func payload(from data: Data, format: String, limits: ModelPreviewLimits = .standard,
                               resources: ModelReaderResources = ModelReaderResources()) throws -> Data {
        guard let code = codes[format] else { throw ModelReaderError.unsupportedFormat }
        guard Int64(data.count) <= limits.maxFileSize else { throw ModelReaderError.tooLarge }
        guard !data.isEmpty else { throw ModelReaderError.emptyModel }
        return try rustPayload(data: data, format: code, limits: limits, resources: resources)
    }

    package static func picture(from image: Data, limits: ModelPreviewLimits) -> ModelReaderResources.Picture? {
        let input = request(image, limits: limits)
        guard let answer = telegram_model_picture(0, input, input.count).bytes, answer.count >= 16 else { return nil }
        return (Int(readU64(answer, 0)), Int(readU64(answer, 8)), Data(answer[16...]))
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

    private static func rustPayload(data: Data, format: UInt64, limits: ModelPreviewLimits, resources: ModelReaderResources) throws -> Data {
        guard limits.maxFileSize >= 0 else { throw ModelReaderError.tooLarge }
        let input = request(data, limits: limits)
        guard let initial = telegram_models_read(format, input, input.count).bytes, let tag = initial.first else {
            throw ModelReaderError.malformed
        }
        if tag != 2 {
            return try decodeAnswer(initial)
        }
        guard let session = telegram_models_start(format, input, input.count).object else {
            throw ModelReaderError.malformed
        }
        defer { _ = loom_bridge_free(session) }
        var reply: [UInt8] = []
        while true {
            guard let response = telegram_models_step(session, reply, reply.count).bytes, let stepTag = response.first else {
                throw ModelReaderError.malformed
            }
            switch stepTag {
            case 0, 1:
                return try decodeAnswer(response)
            case 3:
                guard response.count >= 9 else { throw ModelReaderError.malformed }
                let maxBytes = Int(readU64(response, 1))
                let path = String(decoding: response[9...], as: UTF8.self)
                if let fileData = resources.file(path, maxBytes), fileData.count <= maxBytes {
                    reply = [1]
                    reply.reserveCapacity(1 + fileData.count)
                    reply.append(contentsOf: fileData)
                } else {
                    reply = [0]
                }
            case 4:
                guard response.count >= 9 else { throw ModelReaderError.malformed }
                let maxDim = Int(readU64(response, 1))
                if let texture = resources.texture(Data(response[9...]), maxDim),
                   texture.width >= 1, texture.height >= 1, texture.width <= maxDim, texture.height <= maxDim,
                   texture.pixels.count == texture.width * texture.height * 4 {
                    reply = [1]
                    reply.reserveCapacity(9 + texture.pixels.count)
                    reply.append(littleEndian: UInt32(texture.width))
                    reply.append(littleEndian: UInt32(texture.height))
                    reply.append(contentsOf: texture.pixels)
                } else {
                    reply = [0]
                }
            default:
                throw ModelReaderError.malformed
            }
        }
    }

    private static func decodeAnswer(_ raw: [UInt8]) throws -> Data {
        guard let tag = raw.first else { throw ModelReaderError.malformed }
        if tag == 0 {
            switch raw.dropFirst().first {
            case 0: throw ModelReaderError.unsupportedFormat
            case 1: throw ModelReaderError.tooLarge
            case 2: throw ModelReaderError.emptyModel
            case 3: throw ModelReaderError.tooComplex
            default: throw ModelReaderError.malformed
            }
        }
        guard tag == 1 else { throw ModelReaderError.malformed }
        return Data(raw.dropFirst())
    }

    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }
}
