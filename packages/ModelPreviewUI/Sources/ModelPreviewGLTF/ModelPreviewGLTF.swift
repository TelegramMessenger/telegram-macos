import Foundation
import LoomGLTF
import ModelPreviewMessages

package enum ModelPreviewGLTF {
    package enum Failure: Error {
        case unsupportedFormat
        case tooLarge
        case emptyModel
        case tooComplex
        case failed
    }

    package static func texture(_ image: Data, limits: ModelPreviewLimits) -> ModelPreviewPayload.Texture? {
        let triangle: [UInt32] = [0, 0, 0, 0x3F80_0000, 0, 0, 0, 0x3F80_0000, 0]
        var binary = triangle.reduce(into: Data()) { $0.append(contentsOf: littleEndian($1)) }
        binary.append(image)
        binary.append(Data(count: (4 - binary.count % 4) % 4))
        var json = Data("""
        {"asset":{"version":"2.0"},"scenes":[{"nodes":[0]}],"nodes":[{"mesh":0}],"meshes":[{"primitives":[{"attributes":{"POSITION":0}}]}],
        "materials":[{"alphaMode":"BLEND","pbrMetallicRoughness":{"baseColorTexture":{"index":0}}}],"textures":[{"source":0}],"images":[{"bufferView":1}],
        "accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3","min":[0,0,0],"max":[1,1,0]}],
        "bufferViews":[{"buffer":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":\(image.count)}],"buffers":[{"byteLength":\(36 + image.count)}]}
        """.utf8)
        json.append(contentsOf: repeatElement(0x20, count: (4 - json.count % 4) % 4))
        var model = Data()
        for word in [GLTFImporter.glbMagic, 2, UInt32(clamping: 28 + json.count + binary.count), UInt32(clamping: json.count), 0x4E4F_534A] {
            model.append(contentsOf: littleEndian(word))
        }
        model.append(json)
        model.append(contentsOf: littleEndian(UInt32(clamping: binary.count)) + littleEndian(0x004E_4942))
        model.append(binary)
        return (try? payload(data: model, limits: limits))?.textures.first
    }

    private static func littleEndian(_ word: UInt32) -> [UInt8] {
        [0, 8, 16, 24].map { UInt8(truncatingIfNeeded: word >> $0) }
    }

    package static func payload(data: Data, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        do {
            return try GLTFImporter.payload(from: data, options: GLTFImportOptions(limits: limits))
        } catch let error as GLTFError {
            switch error {
            case .notGLTF, .unsupported:
                throw Failure.unsupportedFormat
            case .limitExceeded:
                throw Failure.tooComplex
            case .malformed:
                throw Failure.failed
            }
        }
    }
}
