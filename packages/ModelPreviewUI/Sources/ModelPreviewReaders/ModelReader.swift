import Foundation
import LoomModelPayload
import TelegramRust

public enum ModelReader {
    public static let formats: Set<String> = ["usdz", "usd", "usda", "usdc", "obj", "stl", "ply"]

    public static func payload(from data: Data, format: String, limits: ModelPreviewLimits = .standard,
                               resources: ModelReaderResources = ModelReaderResources()) throws -> ModelPreviewPayload {
        guard formats.contains(format) else { throw ModelReaderError.unsupportedFormat }
        guard Int64(data.count) <= limits.maxFileSize else { throw ModelReaderError.tooLarge }
        guard !data.isEmpty else { throw ModelReaderError.emptyModel }
        switch format {
        case "obj": return try rustPayload(data: data, format: 0, limits: limits, resources: resources)
        case "stl": return try rustPayload(data: data, format: 1, limits: limits, resources: resources)
        case "ply": return try rustPayload(data: data, format: 2, limits: limits, resources: resources)
        default:
            let bytes = [UInt8](data)
            let assembly = ModelAssembly(limits: limits, resources: resources)
            return try USDReader.payload(bytes, assembly: assembly)
        }
    }

    private static func rustPayload(data: Data, format: UInt64, limits: ModelPreviewLimits, resources: ModelReaderResources) throws -> ModelPreviewPayload {
        guard limits.maxFileSize >= 0 else { throw ModelReaderError.tooLarge }
        var input = [UInt8]()
        input.reserveCapacity(120 + data.count)
        let fields: [UInt64] = [
            UInt64(limits.maxFileSize),
            UInt64(max(0, limits.maxMeshes)),
            UInt64(max(0, limits.maxMaterials)),
            UInt64(max(0, limits.maxTextures)),
            UInt64(max(0, limits.maxVertices)),
            UInt64(max(0, limits.maxTriangles)),
            UInt64(max(0, limits.maxTextureDimension)),
            UInt64(max(0, limits.maxTextureBytes)),
            UInt64(max(0, limits.maxPayloadBytes)),
            UInt64(max(0, limits.maxJoints)),
            UInt64(max(0, limits.maxAnimationClips)),
            UInt64(max(0, limits.maxKeyframesPerTrack)),
            UInt64(max(0, limits.maxTotalKeyframes)),
            UInt64(max(0, limits.maxNameBytes)),
            UInt64(limits.maxAnimationDuration.bitPattern),
        ]
        for value in fields {
            for shift in 0 ..< 8 { input.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
        }
        input.append(contentsOf: data)
        guard let initial = telegram_models_read(format, input, input.count).bytes, let tag = initial.first else {
            throw ModelReaderError.malformed
        }
        if tag != 2 {
            return try decodeAnswer(initial, limits: limits)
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
                return try decodeAnswer(response, limits: limits)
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
                    appendU32(&reply, UInt32(texture.width))
                    appendU32(&reply, UInt32(texture.height))
                    reply.append(contentsOf: texture.pixels)
                } else {
                    reply = [0]
                }
            default:
                throw ModelReaderError.malformed
            }
        }
    }

    private static func decodeAnswer(_ raw: [UInt8], limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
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
        do {
            return try ModelPreviewPayload.decode(Data(raw.dropFirst()), limits: limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw ModelReaderError.tooComplex
        } catch {
            throw ModelReaderError.malformed
        }
    }

    private static func readU64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    private static func appendU32(_ out: inout [UInt8], _ value: UInt32) {
        for shift in 0 ..< 4 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
}
