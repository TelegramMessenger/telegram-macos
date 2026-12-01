import Foundation
import AppKit
import SceneKit
import ModelIO
import ImageIO
import simd
import ModelPreviewCore

public enum ModelPreviewExtractor {

    public static func extract(_ root: SCNNode, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        var state = State(limits: limits)
        var stack: [SCNNode] = [root]
        while let node = stack.popLast() {
            if node.isHidden {
                continue
            }
            if let geometry = node.geometry {
                let transform = node.simdConvertTransform(matrix_identity_float4x4, to: root)
                try append(geometry, transform: transform, state: &state)
            }
            stack.append(contentsOf: node.childNodes.reversed())
        }
        guard !state.meshes.isEmpty else {
            throw ModelPreviewImportError.emptyModel
        }
        let payload = ModelPreviewPayload(meshes: state.meshes, materials: state.materials, textures: state.textures.textures)
        do {
            try payload.validate(limits: limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw ModelPreviewImportError.tooComplex
        } catch {
            throw ModelPreviewImportError.failed
        }
        return payload
    }

    private struct State {
        let limits: ModelPreviewLimits
        var meshes: [ModelPreviewPayload.Mesh] = []
        var materials: [ModelPreviewPayload.Material] = []
        var materialIndices: [ObjectIdentifier: Int32] = [:]
        var textures: TextureStore
        var vertices = 0
        var triangles = 0

        init(limits: ModelPreviewLimits) {
            self.limits = limits
            self.textures = TextureStore(limits: limits)
        }

        mutating func materialIndex(_ material: SCNMaterial) throws -> Int32 {
            if let index = materialIndices[ObjectIdentifier(material)] {
                return index
            }
            guard materials.count < limits.maxMaterials else {
                throw ModelPreviewImportError.tooComplex
            }
            let index = Int32(materials.count)
            materials.append(ModelPreviewExtractor.material(material, textures: &textures))
            materialIndices[ObjectIdentifier(material)] = index
            return index
        }
    }

    private struct Corner: Hashable {
        let position: UInt32
        let normal: UInt32
        let u: UInt32
        let v: UInt32
    }

    static let maxIndexChannels = 16

    private static func append(_ geometry: SCNGeometry, transform: simd_float4x4, state: inout State) throws {
        guard let positionSource = geometry.sources(for: .vertex).first, let positions = readVectors(positionSource, components: 3) else {
            return
        }
        let vertexCount = positions.count / 3
        guard vertexCount > 0 else {
            return
        }
        let positionChannel = channel(of: .vertex, in: geometry)
        let normalChannel = channel(of: .normal, in: geometry)
        let texcoordChannel = channel(of: .texcoord, in: geometry)
        let normals = geometry.sources(for: .normal).first.flatMap { readVectors($0, components: 3) }.flatMap { normalChannel != positionChannel || $0.count == vertexCount * 3 ? $0 : nil }
        let texcoords = geometry.sources(for: .texcoord).first.flatMap { readVectors($0, components: 2) }.flatMap { texcoordChannel != positionChannel || $0.count == vertexCount * 2 ? $0 : nil }
        let normalCount = UInt32(clamping: (normals?.count ?? 0) / 3)
        let texcoordCount = UInt32(clamping: (texcoords?.count ?? 0) / 2)
        let bound = UInt32(clamping: vertexCount)

        let linear = simd_float3x3(SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z), SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z), SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
        let determinant = simd_determinant(linear)
        let normalMatrix = abs(determinant) > .leastNormalMagnitude ? simd_transpose(simd_inverse(linear)) : linear
        let mirrored = determinant < 0

        let materials = geometry.materials
        var remap = [Int32](repeating: -1, count: vertexCount)
        var keys: [Corner: Int32] = [:]

        for (elementIndex, element) in geometry.elements.enumerated() {
            let layout = indexLayout(element)
            guard positionChannel < layout.channels, let corners = try readCorners(element, channels: layout.channels, interleaved: layout.interleaved, limits: state.limits), !corners.isEmpty else {
                continue
            }
            var withNormals = normals != nil && normalChannel < layout.channels
            var withTexcoords = texcoords != nil && texcoordChannel < layout.channels
            let shared = (!withNormals || normalChannel == positionChannel) && (!withTexcoords || texcoordChannel == positionChannel)
            if shared {
                for index in 0 ..< remap.count {
                    remap[index] = -1
                }
            } else {
                keys.removeAll(keepingCapacity: true)
            }
            var meshPositions: [Float] = []
            var meshNormals: [Float] = []
            var meshTexcoords: [Float] = []
            var indices: [UInt32] = []
            indices.reserveCapacity(corners.count / layout.channels)
            var used: Int32 = 0

            func emit(_ position: UInt32, _ normal: UInt32, _ texcoord: UInt32) {
                let source = Int(position)
                let point = transform * SIMD4<Float>(positions[source * 3], positions[source * 3 + 1], positions[source * 3 + 2], 1)
                meshPositions.append(contentsOf: [point.x, point.y, point.z])
                if withNormals, let normals = normals {
                    let at = Int(normal)
                    var value = normalMatrix * SIMD3<Float>(normals[at * 3], normals[at * 3 + 1], normals[at * 3 + 2])
                    let length = simd_length(value)
                    value = length > 0 && length.isFinite ? value / length : SIMD3<Float>(0, 1, 0)
                    meshNormals.append(contentsOf: [value.x, value.y, value.z])
                }
                if withTexcoords, let texcoords = texcoords {
                    let at = Int(texcoord)
                    meshTexcoords.append(contentsOf: [texcoords[at * 2], texcoords[at * 2 + 1]])
                }
            }

            let stride = layout.channels
            var start = 0
            while start + 3 * stride <= corners.count {
                let first = start, second = start + stride, third = start + 2 * stride
                start += 3 * stride
                let a = corners[first + positionChannel], b = corners[second + positionChannel], c = corners[third + positionChannel]
                guard a < bound, b < bound, c < bound, a != b, b != c, a != c else {
                    continue
                }
                for offset in mirrored ? [first, third, second] : [first, second, third] {
                    let position = corners[offset + positionChannel]
                    let normal = withNormals ? corners[offset + normalChannel] : 0
                    let texcoord = withTexcoords ? corners[offset + texcoordChannel] : 0
                    if withNormals, normal >= normalCount {
                        withNormals = false
                    }
                    if withTexcoords, texcoord >= texcoordCount {
                        withTexcoords = false
                    }
                    let index: Int32
                    if shared {
                        if remap[Int(position)] < 0 {
                            remap[Int(position)] = used
                            used += 1
                            emit(position, position, position)
                        }
                        index = remap[Int(position)]
                    } else {
                        let at = Int(texcoord) * 2
                        let key = Corner(position: position, normal: normal, u: withTexcoords ? texcoords?[at].bitPattern ?? 0 : 0, v: withTexcoords ? texcoords?[at + 1].bitPattern ?? 0 : 0)
                        if let found = keys[key] {
                            index = found
                        } else {
                            keys[key] = used
                            index = used
                            used += 1
                            emit(position, normal, texcoord)
                        }
                    }
                    indices.append(UInt32(index))
                }
            }
            guard !indices.isEmpty else {
                continue
            }
            guard state.meshes.count < state.limits.maxMeshes else {
                throw ModelPreviewImportError.tooComplex
            }

            state.vertices += Int(used)
            state.triangles += indices.count / 3
            guard state.vertices <= state.limits.maxVertices, state.triangles <= state.limits.maxTriangles else {
                throw ModelPreviewImportError.tooComplex
            }
            guard meshPositions.allSatisfy({ $0.isFinite }) else {
                throw ModelPreviewImportError.failed
            }

            var materialIndex: Int32 = -1
            if !materials.isEmpty {
                materialIndex = try state.materialIndex(materials[elementIndex % materials.count])
            }
            state.meshes.append(ModelPreviewPayload.Mesh(positions: meshPositions, normals: withNormals ? meshNormals : [], texcoords: withTexcoords ? meshTexcoords : [], indices: indices, material: materialIndex))
        }
    }

    static func channel(of semantic: SCNGeometrySource.Semantic, in geometry: SCNGeometry) -> Int {
        guard #available(macOS 13.0, *), let channels = geometry.geometrySourceChannels, let index = geometry.sources.firstIndex(where: { $0.semantic == semantic }), index < channels.count else {
            return 0
        }
        return max(0, channels[index].intValue)
    }

    static func indexLayout(_ element: SCNGeometryElement) -> (channels: Int, interleaved: Bool) {
        guard #available(macOS 13.0, *) else {
            return (1, false)
        }
        return (max(1, element.indicesChannelCount), element.hasInterleavedIndicesChannels)
    }

    static func readVectors(_ source: SCNGeometrySource, components: Int) -> [Float]? {
        let bytesPerComponent = source.bytesPerComponent
        guard source.usesFloatComponents, source.componentsPerVector >= components, [2, 4, 8].contains(bytesPerComponent) else {
            return nil
        }
        let count = source.vectorCount
        let stride = source.dataStride == 0 ? source.componentsPerVector * bytesPerComponent : source.dataStride
        let offset = source.dataOffset
        let data = source.data
        guard count > 0, offset >= 0, stride >= components * bytesPerComponent else {
            return nil
        }
        let (span, spanOverflow) = (count - 1).multipliedReportingOverflow(by: stride)
        guard !spanOverflow else {
            return nil
        }
        let end = offset + span + components * bytesPerComponent
        guard end <= data.count else {
            return nil
        }
        var result = [Float](repeating: 0, count: count * components)
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
            for vector in 0 ..< count {
                let base = offset + vector * stride
                for component in 0 ..< components {
                    let position = base + component * bytesPerComponent
                    let value: Float
                    switch bytesPerComponent {
                    case 2:
                        value = halfToFloat(raw.loadUnaligned(fromByteOffset: position, as: UInt16.self))
                    case 8:
                        value = Float(raw.loadUnaligned(fromByteOffset: position, as: Double.self))
                    default:
                        value = raw.loadUnaligned(fromByteOffset: position, as: Float.self)
                    }
                    result[vector * components + component] = value
                }
            }
        }
        return result
    }

    static func halfToFloat(_ bits: UInt16) -> Float {
        let sign: Float = bits & 0x8000 != 0 ? -1 : 1
        let exponent = Int((bits >> 10) & 0x1f)
        let mantissa = Float(bits & 0x3ff)
        if exponent == 0 {
            return sign * mantissa / 1024 * Float(sign: .plus, exponent: -14, significand: 1)
        }
        if exponent == 31 {
            return mantissa == 0 ? sign * .infinity : .nan
        }
        return sign * (1 + mantissa / 1024) * Float(sign: .plus, exponent: exponent - 15, significand: 1)
    }

    static func readCorners(_ element: SCNGeometryElement, channels: Int, interleaved: Bool, limits: ModelPreviewLimits) throws -> [UInt32]? {
        let bytes = element.bytesPerIndex
        guard [1, 2, 4].contains(bytes), (1 ... maxIndexChannels).contains(channels) else {
            return nil
        }
        let primitives = element.primitiveCount
        guard primitives > 0 else {
            return nil
        }
        guard primitives <= limits.maxTriangles else {
            throw ModelPreviewImportError.tooComplex
        }
        let data = element.data
        let available = data.count / bytes

        return data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> [UInt32]? in
            let index = { (position: Int) -> UInt32 in
                switch bytes {
                case 1:
                    return UInt32(raw.load(fromByteOffset: position, as: UInt8.self))
                case 2:
                    return UInt32(raw.loadUnaligned(fromByteOffset: position * 2, as: UInt16.self))
                default:
                    return raw.loadUnaligned(fromByteOffset: position * 4, as: UInt32.self)
                }
            }
            var result: [UInt32] = []
            let corner = { (start: Int, total: Int, position: Int) in
                for channel in 0 ..< channels {
                    result.append(index(interleaved ? start + position * channels + channel : start + channel * total + position))
                }
            }
            switch element.primitiveType {
            case .triangles:
                let total = primitives * 3
                guard total * channels <= available else {
                    return nil
                }
                result.reserveCapacity(total * channels)
                for position in 0 ..< total {
                    corner(0, total, position)
                }
            case .triangleStrip:
                let total = primitives + 2
                guard total * channels <= available else {
                    return nil
                }
                result.reserveCapacity(primitives * 3 * channels)
                for triangle in 0 ..< primitives {
                    if triangle % 2 == 0 {
                        corner(0, total, triangle)
                        corner(0, total, triangle + 1)
                    } else {
                        corner(0, total, triangle + 1)
                        corner(0, total, triangle)
                    }
                    corner(0, total, triangle + 2)
                }
            case .polygon:
                guard primitives <= available else {
                    return nil
                }
                var total = 0
                for polygon in 0 ..< primitives {
                    total += Int(index(polygon))
                    if total > available {
                        return nil
                    }
                }
                guard primitives + total * channels <= available else {
                    return nil
                }
                let limit = limits.maxTriangles * 3 * channels
                var cursor = 0
                for polygon in 0 ..< primitives {
                    let count = Int(index(polygon))
                    if count >= 3 {
                        for step in 1 ..< count - 1 {
                            corner(primitives, total, cursor)
                            corner(primitives, total, cursor + step)
                            corner(primitives, total, cursor + step + 1)
                            if result.count > limit {
                                return nil
                            }
                        }
                    }
                    cursor += count
                }
            default:
                return nil
            }
            return result
        }
    }

    private static func material(_ material: SCNMaterial, textures: inout TextureStore) -> ModelPreviewPayload.Material {
        let lighting: ModelPreviewPayload.Lighting
        switch material.lightingModel {
        case .physicallyBased:
            lighting = .physicallyBased
        case .lambert:
            lighting = .lambert
        case .phong:
            lighting = .phong
        case .constant:
            lighting = .constant
        default:
            lighting = .blinn
        }
        var color = SIMD4<Float>(1, 1, 1, 1)
        var texture: Int32 = -1
        if let contents = material.diffuse.contents {
            if let value = colorComponents(contents) {
                color = value
            } else if let number = contents as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                let gray = clamp(number.floatValue, fallback: 1)
                color = SIMD4(gray, gray, gray, 1)
            } else {
                texture = textures.add(contents)
            }
        }
        color.w = clamp(color.w * Float(material.transparency), fallback: 1)
        return ModelPreviewPayload.Material(
            color: SIMD4(clamp(color.x, fallback: 1), clamp(color.y, fallback: 1), clamp(color.z, fallback: 1), color.w),
            metalness: scalar(material.metalness.contents, fallback: 0),
            roughness: scalar(material.roughness.contents, fallback: 0.5),
            texture: texture,
            lighting: lighting,
            isDoubleSided: material.isDoubleSided
        )
    }

    private static func colorComponents(_ contents: Any) -> SIMD4<Float>? {
        let color: NSColor
        if let value = contents as? NSColor {
            color = value
        } else if CFGetTypeID(contents as CFTypeRef) == CGColor.typeID, let value = NSColor(cgColor: contents as! CGColor) {
            color = value
        } else {
            return nil
        }
        guard let srgb = color.usingColorSpace(.sRGB) else {
            return SIMD4(1, 1, 1, 1)
        }
        return SIMD4(Float(srgb.redComponent), Float(srgb.greenComponent), Float(srgb.blueComponent), Float(srgb.alphaComponent))
    }

    private static func scalar(_ contents: Any?, fallback: Float) -> Float {
        guard let contents = contents else {
            return fallback
        }
        if let number = contents as? NSNumber {
            return clamp(number.floatValue, fallback: fallback)
        }
        if let color = colorComponents(contents) {
            return clamp(color.x, fallback: fallback)
        }
        return fallback
    }

    private static func clamp(_ value: Float, fallback: Float) -> Float {
        guard value.isFinite else {
            return fallback
        }
        return min(max(value, 0), 1)
    }
}

struct TextureStore {
    let limits: ModelPreviewLimits
    private(set) var textures: [ModelPreviewPayload.Texture] = []
    private var indices: [String: Int32] = [:]
    private var bytes = 0

    init(limits: ModelPreviewLimits) {
        self.limits = limits
    }

    mutating func add(_ contents: Any) -> Int32 {
        let key = TextureStore.key(contents)
        if let key = key, let index = indices[key] {
            return index
        }
        guard textures.count < limits.maxTextures, let image = TextureStore.image(from: contents, maxDimension: limits.maxTextureDimension) else {
            return -1
        }
        let scale = min(1, Double(limits.maxTextureDimension) / Double(max(image.width, image.height)))
        let width = max(1, min(limits.maxTextureDimension, Int((Double(image.width) * scale).rounded())))
        let height = max(1, min(limits.maxTextureDimension, Int((Double(image.height) * scale).rounded())))
        let count = width * height * 4
        guard bytes + count <= limits.maxTextureBytes, let space = CGColorSpace(name: CGColorSpace.sRGB), let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue), let pointer = context.data else {
            return -1
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        let index = Int32(textures.count)
        textures.append(ModelPreviewPayload.Texture(width: width, height: height, pixels: Data(bytes: pointer, count: count)))
        bytes += count
        if let key = key {
            indices[key] = index
        }
        return index
    }

    private static func key(_ contents: Any) -> String? {
        if let url = contents as? URL {
            return url.absoluteString
        }
        if let string = contents as? String {
            return string
        }
        return "\(ObjectIdentifier(contents as AnyObject).hashValue)"
    }

    static func image(from contents: Any, maxDimension: Int) -> CGImage? {
        if CFGetTypeID(contents as CFTypeRef) == CGImage.typeID {
            return (contents as! CGImage)
        }
        if let image = contents as? NSImage {
            return image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        }
        if let texture = contents as? MDLTexture {
            return texture.imageFromTexture()?.takeUnretainedValue()
        }
        if let url = contents as? URL {
            return load(url, maxDimension: maxDimension)
        }
        if let string = contents as? String {
            if let url = URL(string: string), url.scheme != nil {
                return load(url, maxDimension: maxDimension)
            }
            return load(URL(fileURLWithPath: string), maxDimension: maxDimension)
        }
        return nil
    }

    private static func load(_ url: URL, maxDimension: Int) -> CGImage? {
        guard url.isFileURL, var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }
        let items = components.queryItems ?? []
        components.query = nil
        guard let fileURL = components.url else {
            return nil
        }
        let source: CGImageSource?
        if let offset = items.first(where: { $0.name == "offset" }).flatMap({ $0.value }).flatMap({ UInt64($0) }), let size = items.first(where: { $0.name == "size" }).flatMap({ $0.value }).flatMap({ Int($0) }) {
            guard size > 0, size <= 64 * 1024 * 1024, let handle = try? FileHandle(forReadingFrom: fileURL) else {
                return nil
            }
            defer {
                handle.closeFile()
            }
            handle.seek(toFileOffset: offset)
            let data = handle.readData(ofLength: size)
            guard data.count == size else {
                return nil
            }
            source = CGImageSourceCreateWithData(data as CFData, nil)
        } else {
            source = CGImageSourceCreateWithURL(fileURL as CFURL, nil)
        }
        guard let source = source, CGImageSourceGetCount(source) > 0 else {
            return nil
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
