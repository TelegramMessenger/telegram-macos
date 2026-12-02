import Foundation
import AppKit
import QuartzCore
import SceneKit
import ModelIO
import ImageIO
import simd
import ModelPreviewCore
import LoomWireBytes

public enum ModelPreviewExtractor {

    public static func extract(_ root: SCNNode, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        var state = State(limits: limits)
        var rigBuilder = SceneKitRigBuilder(root: root, limits: limits)
        try rigBuilder.collectSkinners(from: root)

        var stack: [SCNNode] = [root]
        while let node = stack.popLast() {
            if node.isHidden {
                continue
            }
            if let skinner = node.skinner, let geometry = skinner.baseGeometry ?? node.geometry, !rigBuilder.joints.isEmpty {
                let geomBind = simd_float4x4(skinner.baseGeometryBindTransform)
                let skinData = rigBuilder.readSkinWeights(skinner: skinner, vertexCount: geometry.sources(for: .vertex).first?.vectorCount ?? 0)
                let meshTransform = rigBuilder.skeletonRootToSceneRoot * geomBind
                try append(geometry, transform: meshTransform, skinData: skinData, state: &state)
            } else if let geometry = node.geometry {
                let transform = node.simdConvertTransform(matrix_identity_float4x4, to: root)
                try append(geometry, transform: transform, skinData: nil, state: &state)
            }
            stack.append(contentsOf: node.childNodes.reversed())
        }
        guard !state.meshes.isEmpty else {
            throw ModelPreviewImportError.emptyModel
        }
        let skeleton: ModelPreviewPayload.Skeleton?
        let animations: [ModelPreviewPayload.AnimationClip]
        if !rigBuilder.joints.isEmpty {
            skeleton = ModelPreviewPayload.Skeleton(joints: rigBuilder.joints)
            animations = try rigBuilder.extractAnimations(from: root)
        } else {
            skeleton = nil
            animations = []
        }
        let payload = ModelPreviewPayload(
            meshes: state.meshes,
            materials: state.materials,
            textures: state.textures.textures,
            skeleton: skeleton,
            animations: animations
        )
        do {
            try payload.validate(limits: limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw ModelPreviewImportError.tooComplex
        } catch {
            throw ModelPreviewImportError.failed
        }
        return payload
    }

    public static func extract(_ asset: MDLAsset, limits: ModelPreviewLimits) throws -> ModelPreviewPayload {
        var state = State(limits: limits)
        var mdlRig = ModelIORigBuilder(limits: limits)
        try mdlRig.collect(from: asset)

        func walk(_ object: MDLObject, parentTransform: simd_float4x4) throws {
            if object.hidden {
                return
            }
            let local = object.transform?.matrix ?? matrix_identity_float4x4
            let world = parentTransform * local
            if let mesh = object as? MDLMesh {
                let bind = mesh.components.compactMap { $0 as? MDLAnimationBindComponent }.first
                if let bind, !mdlRig.joints.isEmpty {
                    let d = bind.geometryBindTransform
                    let geomBind = simd_float4x4(columns: (
                        SIMD4<Float>(Float(d.columns.0.x), Float(d.columns.0.y), Float(d.columns.0.z), Float(d.columns.0.w)),
                        SIMD4<Float>(Float(d.columns.1.x), Float(d.columns.1.y), Float(d.columns.1.z), Float(d.columns.1.w)),
                        SIMD4<Float>(Float(d.columns.2.x), Float(d.columns.2.y), Float(d.columns.2.z), Float(d.columns.2.w)),
                        SIMD4<Float>(Float(d.columns.3.x), Float(d.columns.3.y), Float(d.columns.3.z), Float(d.columns.3.w))
                    ))
                    try appendMDLMesh(mesh, transform: geomBind, bind: bind, rig: mdlRig, state: &state)
                } else {
                    try appendMDLMesh(mesh, transform: world, bind: nil, rig: mdlRig, state: &state)
                }
            }
            for child in object.children.objects {
                try walk(child, parentTransform: world)
            }
        }
        for i in 0 ..< asset.count {
            try walk(asset.object(at: i), parentTransform: matrix_identity_float4x4)
        }
        guard !state.meshes.isEmpty else {
            throw ModelPreviewImportError.emptyModel
        }
        let skeleton: ModelPreviewPayload.Skeleton?
        let animations: [ModelPreviewPayload.AnimationClip]
        if !mdlRig.joints.isEmpty {
            skeleton = ModelPreviewPayload.Skeleton(joints: mdlRig.joints)
            animations = try mdlRig.extractAnimations(from: asset)
        } else {
            skeleton = nil
            animations = []
        }
        let payload = ModelPreviewPayload(
            meshes: state.meshes,
            materials: state.materials,
            textures: state.textures.textures,
            skeleton: skeleton,
            animations: animations
        )
        do {
            try payload.validate(limits: limits)
        } catch ModelPreviewPayloadError.limitExceeded {
            throw ModelPreviewImportError.tooComplex
        } catch {
            throw ModelPreviewImportError.failed
        }
        return payload
    }

    struct SkinVertexData {
        let indices: [UInt16]
        let weights: [Float]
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

        mutating func materialIndex(_ material: MDLMaterial) throws -> Int32 {
            if let index = materialIndices[ObjectIdentifier(material)] {
                return index
            }
            guard materials.count < limits.maxMaterials else {
                throw ModelPreviewImportError.tooComplex
            }
            let index = Int32(materials.count)
            materials.append(ModelPreviewExtractor.mdlMaterial(material, textures: &textures))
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

    private static func append(_ geometry: SCNGeometry, transform: simd_float4x4, skinData: SkinVertexData?, state: inout State) throws {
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
        let validSkin: SkinVertexData? = skinData.flatMap { $0.indices.count == vertexCount * 4 && $0.weights.count == vertexCount * 4 ? $0 : nil }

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
            var meshJointIndices: [UInt16] = []
            var meshJointWeights: [Float] = []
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
                if let skin = validSkin {
                    let base = source * 4
                    meshJointIndices.append(contentsOf: [skin.indices[base], skin.indices[base + 1], skin.indices[base + 2], skin.indices[base + 3]])
                    meshJointWeights.append(contentsOf: [skin.weights[base], skin.weights[base + 1], skin.weights[base + 2], skin.weights[base + 3]])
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
            state.meshes.append(ModelPreviewPayload.Mesh(
                positions: meshPositions,
                normals: withNormals ? meshNormals : [],
                texcoords: withTexcoords ? meshTexcoords : [],
                indices: indices,
                material: materialIndex,
                jointIndices: validSkin != nil ? meshJointIndices : [],
                jointWeights: validSkin != nil ? meshJointWeights : []
            ))
        }
    }

    private static func appendMDLMesh(_ mesh: MDLMesh, transform: simd_float4x4, bind: MDLAnimationBindComponent?, rig: ModelIORigBuilder, state: inout State) throws {
        let vertexCount = mesh.vertexCount
        guard vertexCount > 0, let posData = readMDLFloatAttribute(mesh, name: MDLVertexAttributePosition, components: 3), posData.count == vertexCount * 3 else {
            return
        }
        let normData = readMDLFloatAttribute(mesh, name: MDLVertexAttributeNormal, components: 3).flatMap { $0.count == vertexCount * 3 ? $0 : nil }
        let uvData = readMDLFloatAttribute(mesh, name: MDLVertexAttributeTextureCoordinate, components: 2).flatMap { $0.count == vertexCount * 2 ? $0 : nil }
        let skinData: SkinVertexData?
        if let bind, !rig.joints.isEmpty {
            skinData = readMDLSkinWeights(mesh: mesh, bind: bind, rig: rig)
        } else {
            skinData = nil
        }

        let linear = simd_float3x3(SIMD3(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z), SIMD3(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z), SIMD3(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z))
        let determinant = simd_determinant(linear)
        let normalMatrix = abs(determinant) > .leastNormalMagnitude ? simd_transpose(simd_inverse(linear)) : linear
        let mirrored = determinant < 0

        guard let submeshes = mesh.submeshes as? [MDLSubmesh] else { return }
        var remap = [Int32](repeating: -1, count: vertexCount)
        let bound = UInt32(clamping: vertexCount)

        for submesh in submeshes {
            guard let rawTris = try readMDLTriangles(submesh, limits: state.limits), !rawTris.isEmpty else {
                continue
            }
            for i in 0 ..< remap.count { remap[i] = -1 }
            var meshPositions: [Float] = []
            var meshNormals: [Float] = []
            var meshTexcoords: [Float] = []
            var meshJointIndices: [UInt16] = []
            var meshJointWeights: [Float] = []
            var indices: [UInt32] = []
            indices.reserveCapacity(rawTris.count)
            var used: Int32 = 0

            var cursor = 0
            while cursor + 2 < rawTris.count {
                let a = rawTris[cursor], b = rawTris[cursor + 1], c = rawTris[cursor + 2]
                cursor += 3
                guard a < bound, b < bound, c < bound, a != b, b != c, a != c else { continue }
                for corner in mirrored ? [a, c, b] : [a, b, c] {
                    let src = Int(corner)
                    if remap[src] < 0 {
                        remap[src] = used
                        used += 1
                        let pt = transform * SIMD4<Float>(posData[src * 3], posData[src * 3 + 1], posData[src * 3 + 2], 1)
                        meshPositions.append(contentsOf: [pt.x, pt.y, pt.z])
                        if let normData {
                            var n = normalMatrix * SIMD3<Float>(normData[src * 3], normData[src * 3 + 1], normData[src * 3 + 2])
                            let l = simd_length(n)
                            n = l > 0 && l.isFinite ? n / l : SIMD3<Float>(0, 1, 0)
                            meshNormals.append(contentsOf: [n.x, n.y, n.z])
                        }
                        if let uvData {
                            meshTexcoords.append(contentsOf: [uvData[src * 2], uvData[src * 2 + 1]])
                        }
                        if let skinData {
                            let base = src * 4
                            meshJointIndices.append(contentsOf: [skinData.indices[base], skinData.indices[base + 1], skinData.indices[base + 2], skinData.indices[base + 3]])
                            meshJointWeights.append(contentsOf: [skinData.weights[base], skinData.weights[base + 1], skinData.weights[base + 2], skinData.weights[base + 3]])
                        }
                    }
                    indices.append(UInt32(remap[src]))
                }
            }
            guard !indices.isEmpty else { continue }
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
            if let mat = submesh.material {
                materialIndex = try state.materialIndex(mat)
            }
            state.meshes.append(ModelPreviewPayload.Mesh(
                positions: meshPositions,
                normals: meshNormals,
                texcoords: meshTexcoords,
                indices: indices,
                material: materialIndex,
                jointIndices: skinData != nil ? meshJointIndices : [],
                jointWeights: skinData != nil ? meshJointWeights : []
            ))
        }
    }

    private static func readMDLFloatAttribute(_ mesh: MDLMesh, name: String, components: Int) -> [Float]? {
        let preferred: MDLVertexFormat = components == 2 ? .float2 : (components == 3 ? .float3 : .float4)
        guard let data = mesh.vertexAttributeData(forAttributeNamed: name, as: preferred)
            ?? mesh.vertexAttributeData(forAttributeNamed: name, as: .float3)
            ?? mesh.vertexAttributeData(forAttributeNamed: name, as: .float2)
            ?? mesh.vertexAttributeData(forAttributeNamed: name, as: .float4) else {
            return nil
        }
        let count = mesh.vertexCount
        guard [.float2, .float3, .float4].contains(data.format), mdlFormatComponents(data.format) >= components,
              let bytes = ModelPreviewImportInterop.attribute(data, named: name, in: mesh, rowBytes: components * 4) else {
            return nil
        }
        return readRows(bytes, offset: 0, stride: data.stride, count: count, components: components, width: 4) {
            Float(bitPattern: LoomWireBytes.word(bytes, at: $0, as: UInt32.self))
        }
    }

    private static func readMDLSkinWeights(mesh: MDLMesh, bind: MDLAnimationBindComponent, rig: ModelIORigBuilder) -> SkinVertexData? {
        let count = mesh.vertexCount
        guard count > 0,
              let idxAttr = mesh.vertexDescriptor.attributeNamed(MDLVertexAttributeJointIndices),
              let wtAttr = mesh.vertexDescriptor.attributeNamed(MDLVertexAttributeJointWeights) else {
            return nil
        }
        let idxComps = mdlFormatComponents(idxAttr.format)
        let wtComps = mdlFormatComponents(wtAttr.format)
        guard idxComps > 0, wtComps > 0 else { return nil }
        guard let idxData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointIndices, as: idxAttr.format),
              let wtData = mesh.vertexAttributeData(forAttributeNamed: MDLVertexAttributeJointWeights, as: wtAttr.format) else {
            return nil
        }
        let idxWidth = readMDLComponentWidth(idxAttr.format)
        let wtWidth = readMDLComponentWidth(wtAttr.format)
        guard idxWidth > 0, wtWidth > 0,
              let idxBytes = ModelPreviewImportInterop.attribute(idxData, named: MDLVertexAttributeJointIndices, in: mesh, rowBytes: idxComps * idxWidth),
              let wtBytes = ModelPreviewImportInterop.attribute(wtData, named: MDLVertexAttributeJointWeights, in: mesh, rowBytes: wtComps * wtWidth) else {
            return nil
        }
        let localPaths = bind.jointPaths ?? rig.jointPaths
        let jointMap: [Int] = localPaths.map { rig.jointIndex(forPath: $0) ?? 0 }
        let jointCount = rig.joints.count
        var outIndices = [UInt16](repeating: 0, count: count * 4)
        var outWeights = [Float](repeating: 0, count: count * 4)
        let nComps = min(idxComps, wtComps)
        for v in 0 ..< count {
            var pairs: [(UInt16, Float)] = []
            pairs.reserveCapacity(nComps)
            let idxStart = v * idxData.stride
            let wtStart = v * wtData.stride
            for k in 0 ..< nComps {
                let rawIdx = readMDLIntComponent(idxBytes, format: idxAttr.format, offset: idxStart + k * idxWidth)
                let rawWt = readMDLFloatComponent(wtBytes, format: wtAttr.format, offset: wtStart + k * wtWidth)
                guard rawIdx >= 0, rawWt.isFinite, rawWt > 0 else { continue }
                let mapped = rawIdx < jointMap.count ? jointMap[rawIdx] : rawIdx
                guard mapped >= 0, mapped < jointCount else { continue }
                pairs.append((UInt16(mapped), rawWt))
            }
            let (ji, jw) = normalizeInfluences(pairs)
            let base = v * 4
            for k in 0 ..< 4 {
                outIndices[base + k] = ji[k]
                outWeights[base + k] = jw[k]
            }
        }
        return SkinVertexData(indices: outIndices, weights: outWeights)
    }

    private static func mdlFormatComponents(_ format: MDLVertexFormat) -> Int {
        switch format {
        case .uChar, .char, .uShort, .short, .uInt, .int, .half, .float: return 1
        case .uChar2, .char2, .uShort2, .short2, .uInt2, .int2, .half2, .float2: return 2
        case .uChar3, .char3, .uShort3, .short3, .uInt3, .int3, .half3, .float3: return 3
        case .uChar4, .char4, .uShort4, .short4, .uInt4, .int4, .half4, .float4: return 4
        default: return 0
        }
    }

    private static func readMDLComponentWidth(_ format: MDLVertexFormat) -> Int {
        switch format {
        case .uChar, .uChar2, .uChar3, .uChar4, .char, .char2, .char3, .char4: return 1
        case .uShort, .uShort2, .uShort3, .uShort4, .short, .short2, .short3, .short4,
             .half, .half2, .half3, .half4: return 2
        case .uInt, .uInt2, .uInt3, .uInt4, .int, .int2, .int3, .int4,
             .float, .float2, .float3, .float4: return 4
        default: return 0
        }
    }

    private static func readMDLIntComponent(_ data: Data, format: MDLVertexFormat, offset: Int) -> Int {
        switch format {
        case .uChar, .uChar2, .uChar3, .uChar4:
            return Int(data[offset])
        case .char, .char2, .char3, .char4:
            return Int(Int8(bitPattern: data[offset]))
        case .uShort, .uShort2, .uShort3, .uShort4:
            return Int(LoomWireBytes.word(data, at: offset, as: UInt16.self))
        case .short, .short2, .short3, .short4:
            return Int(Int16(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt16.self)))
        case .uInt, .uInt2, .uInt3, .uInt4:
            return Int(LoomWireBytes.word(data, at: offset, as: UInt32.self))
        case .int, .int2, .int3, .int4:
            return Int(Int32(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self)))
        case .float, .float2, .float3, .float4:
            return Int(exactly: Float(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self)).rounded()) ?? -1
        default:
            return -1
        }
    }

    private static func readMDLFloatComponent(_ data: Data, format: MDLVertexFormat, offset: Int) -> Float {
        switch format {
        case .float, .float2, .float3, .float4:
            return Float(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self))
        case .half, .half2, .half3, .half4:
            return halfToFloat(LoomWireBytes.word(data, at: offset, as: UInt16.self))
        case .uChar, .uChar2, .uChar3, .uChar4:
            return Float(data[offset]) / 255.0
        case .uShort, .uShort2, .uShort3, .uShort4:
            return Float(LoomWireBytes.word(data, at: offset, as: UInt16.self)) / 65535.0
        default:
            return 0
        }
    }

    private static func readMDLTriangles(_ submesh: MDLSubmesh, limits: ModelPreviewLimits) throws -> [UInt32]? {
        let count = submesh.indexCount
        guard count >= 3 else { return nil }
        let bytesPerIndex: Int
        switch submesh.indexType {
        case .uint8: bytesPerIndex = 1
        case .uint16: bytesPerIndex = 2
        case .uint32: bytesPerIndex = 4
        default: return nil
        }
        let (length, overflow) = count.multipliedReportingOverflow(by: bytesPerIndex)
        guard !overflow, let bytes = ModelPreviewImportInterop.buffer(submesh.indexBuffer, length: length) else { return nil }
        func idx(_ pos: Int) -> UInt32 { readIndex(bytes, width: bytesPerIndex, position: pos) }
        switch submesh.geometryType {
        case .triangles:
            let tris = count / 3
            guard tris <= limits.maxTriangles else { throw ModelPreviewImportError.tooComplex }
            var out: [UInt32] = []
            out.reserveCapacity(tris * 3)
            for i in 0 ..< tris * 3 { out.append(idx(i)) }
            return out
        case .quads:
            let quads = count / 4
            guard quads * 2 <= limits.maxTriangles else { throw ModelPreviewImportError.tooComplex }
            var out: [UInt32] = []
            out.reserveCapacity(quads * 6)
            for q in 0 ..< quads {
                let b = q * 4
                let a = idx(b), c = idx(b + 1), d = idx(b + 2), e = idx(b + 3)
                out.append(contentsOf: [a, c, d, a, d, e])
            }
            return out
        case .triangleStrips:
            let tris = count - 2
            guard tris <= limits.maxTriangles else { throw ModelPreviewImportError.tooComplex }
            var out: [UInt32] = []
            out.reserveCapacity(tris * 3)
            for t in 0 ..< tris {
                if t % 2 == 0 {
                    out.append(contentsOf: [idx(t), idx(t + 1), idx(t + 2)])
                } else {
                    out.append(contentsOf: [idx(t + 1), idx(t), idx(t + 2)])
                }
            }
            return out
        case .variableTopology:
            guard let topology = submesh.topology, let countsBuf = topology.faceTopology else { return nil }
            let faceCount = topology.faceCount
            guard let counts = ModelPreviewImportInterop.buffer(countsBuf, length: faceCount) else { return nil }
            var out: [UInt32] = []
            var cursor = 0
            let limit = limits.maxTriangles * 3
            for f in 0 ..< faceCount {
                let n = Int(counts[f])
                guard cursor + n <= count else { break }
                if n >= 3 {
                    for s in 1 ..< n - 1 {
                        out.append(contentsOf: [idx(cursor), idx(cursor + s), idx(cursor + s + 1)])
                        if out.count > limit { throw ModelPreviewImportError.tooComplex }
                    }
                }
                cursor += n
            }
            return out
        default:
            return nil
        }
    }

    static func normalizeInfluences(_ rawPairs: [(UInt16, Float)]) -> ([UInt16], [Float]) {
        var merged: [(UInt16, Float)] = []
        merged.reserveCapacity(rawPairs.count)
        for (joint, weight) in rawPairs {
            guard weight.isFinite, weight > 0 else { continue }
            if let existing = merged.firstIndex(where: { $0.0 == joint }) {
                merged[existing].1 += weight
            } else {
                merged.append((joint, weight))
            }
        }
        if merged.count > 4 {
            merged.sort { $0.1 > $1.1 }
            merged = Array(merged.prefix(4))
        }
        let sum = merged.reduce(Float(0)) { $0 + $1.1 }
        guard sum.isFinite, sum > 1e-6 else {
            return ([0, 0, 0, 0], [1, 0, 0, 0])
        }
        var indices: [UInt16] = [0, 0, 0, 0]
        var weights: [Float] = [0, 0, 0, 0]
        let inv = 1 / sum
        for (i, pair) in merged.enumerated() {
            indices[i] = pair.0
            weights[i] = pair.1 * inv
        }
        return (indices, weights)
    }

    static func decomposeTRS(_ matrix: simd_float4x4) -> (SIMD3<Float>, SIMD4<Float>, SIMD3<Float>) {
        let t = SIMD3<Float>(matrix.columns.3.x, matrix.columns.3.y, matrix.columns.3.z)
        let c0 = SIMD3<Float>(matrix.columns.0.x, matrix.columns.0.y, matrix.columns.0.z)
        let c1 = SIMD3<Float>(matrix.columns.1.x, matrix.columns.1.y, matrix.columns.1.z)
        let c2 = SIMD3<Float>(matrix.columns.2.x, matrix.columns.2.y, matrix.columns.2.z)
        var sx = simd_length(c0)
        var sy = simd_length(c1)
        var sz = simd_length(c2)
        let det = simd_determinant(simd_float3x3(c0, c1, c2))
        if det < 0 {
            sx = -sx
        }
        let r0 = abs(sx) > 1e-7 ? c0 / sx : SIMD3<Float>(1, 0, 0)
        let r1 = abs(sy) > 1e-7 ? c1 / sy : SIMD3<Float>(0, 1, 0)
        let r2 = abs(sz) > 1e-7 ? c2 / sz : SIMD3<Float>(0, 0, 1)
        var q = simd_quatf(simd_float3x3(r0, r1, r2))
        let qLen = simd_length(q.vector)
        if !qLen.isFinite || qLen < 1e-6 {
            q = simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)
        } else {
            q = simd_normalize(q)
        }
        let safeT = (t.x.isFinite && t.y.isFinite && t.z.isFinite) ? t : .zero
        if !sx.isFinite { sx = 1 }
        if !sy.isFinite { sy = 1 }
        if !sz.isFinite { sz = 1 }
        return (safeT, q.vector, SIMD3<Float>(sx, sy, sz))
    }

    static func sanitizeName(_ raw: String, fallback: String, maxBytes: Int) -> String {
        let leaf = raw.split(whereSeparator: { $0 == "/" || $0 == "\\" }).last.map(String.init) ?? ""
        let cleaned = leaf.components(separatedBy: .controlCharacters).joined().trimmingCharacters(in: .whitespacesAndNewlines)
        let source = cleaned.isEmpty ? fallback : cleaned
        guard maxBytes > 0 else { return "" }
        if source.utf8.count <= maxBytes {
            return source
        }
        var bytes = source.utf8.prefix(maxBytes)
        while !bytes.isEmpty && String(bytes: bytes, encoding: .utf8) == nil {
            bytes = bytes.dropLast()
        }
        let truncated = String(decoding: bytes, as: UTF8.self)
        return truncated
    }

    static func uniqueClipName(_ raw: String, used: inout Set<String>, maxBytes: Int) throws -> String {
        let name = sanitizeName(raw, fallback: "clip_\(used.count)", maxBytes: maxBytes)
        guard !name.isEmpty else { throw ModelPreviewImportError.tooComplex }
        if used.insert(name).inserted { return name }
        for number in 2...(used.count + 2) {
            let suffix = "_\(number)"
            guard suffix.utf8.count <= maxBytes else { break }
            let prefix = sanitizeName(name, fallback: "", maxBytes: maxBytes - suffix.utf8.count)
            let candidate = prefix + suffix
            if used.insert(candidate).inserted { return candidate }
        }
        throw ModelPreviewImportError.tooComplex
    }

    static func normalizeQuat(_ q: SIMD4<Float>) -> SIMD4<Float> {
        let l = simd_length(q)
        guard l.isFinite, l > 1e-6 else { return SIMD4<Float>(0, 0, 0, 1) }
        return q / l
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
        let width = source.bytesPerComponent
        guard source.usesFloatComponents, source.componentsPerVector >= components, [2, 4, 8].contains(width),
              let stride = vectorStride(source) else { return nil }
        let data = source.data
        return readRows(data, offset: source.dataOffset, stride: stride, count: source.vectorCount, components: components, width: width) { offset in
            switch width {
            case 2: return halfToFloat(LoomWireBytes.word(data, at: offset, as: UInt16.self))
            case 8: return Float(Double(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt64.self)))
            default: return Float(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self))
            }
        }
    }

    static func readIntVectors(_ source: SCNGeometrySource) -> (values: [Int], components: Int)? {
        let components = source.componentsPerVector
        let width = source.bytesPerComponent
        let floating = source.usesFloatComponents
        guard (floating ? [2, 4] : [1, 2, 4]).contains(width), let stride = vectorStride(source) else { return nil }
        let data = source.data
        let values = readRows(data, offset: source.dataOffset, stride: stride, count: source.vectorCount, components: components, width: width) { offset in
            if floating {
                let value = width == 2
                    ? halfToFloat(LoomWireBytes.word(data, at: offset, as: UInt16.self))
                    : Float(bitPattern: LoomWireBytes.word(data, at: offset, as: UInt32.self))
                return Int(exactly: value.rounded()) ?? -1
            }
            switch width {
            case 1: return Int(data[offset])
            case 2: return Int(LoomWireBytes.word(data, at: offset, as: UInt16.self))
            default: return Int(LoomWireBytes.word(data, at: offset, as: UInt32.self))
            }
        }
        return values.map { ($0, components) }
    }

    private static func vectorStride(_ source: SCNGeometrySource) -> Int? {
        if source.dataStride != 0 { return source.dataStride }
        let (stride, overflow) = source.componentsPerVector.multipliedReportingOverflow(by: source.bytesPerComponent)
        return overflow ? nil : stride
    }

    private static func readRows<Element>(_ data: Data, offset: Int, stride: Int, count: Int, components: Int,
                                          width: Int, read: (Int) -> Element) -> [Element]? {
        let (rowBytes, rowOverflow) = components.multipliedReportingOverflow(by: width)
        let (elements, elementOverflow) = components.multipliedReportingOverflow(by: count)
        guard !rowOverflow, !elementOverflow,
              ModelPreviewImportInterop.rowExtent(offset: offset, stride: stride, count: count, rowBytes: rowBytes, length: data.count) != nil else { return nil }
        var result: [Element] = []
        result.reserveCapacity(elements)
        let start = data.startIndex + offset
        for row in 0..<count {
            let first = start + row * stride
            for component in 0..<components {
                result.append(read(first + component * width))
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

        func index(_ position: Int) -> UInt32 { readIndex(data, width: bytes, position: position) }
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

    private static func readIndex(_ data: Data, width: Int, position: Int) -> UInt32 {
        let offset = data.startIndex + position * width
        switch width {
        case 1: return UInt32(data[offset])
        case 2: return UInt32(LoomWireBytes.word(data, at: offset, as: UInt16.self))
        default: return LoomWireBytes.word(data, at: offset, as: UInt32.self)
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

    private static func mdlMaterial(_ material: MDLMaterial, textures: inout TextureStore) -> ModelPreviewPayload.Material {
        var color = SIMD4<Float>(1, 1, 1, 1)
        var texture: Int32 = -1
        if let base = material.property(with: .baseColor) {
            switch base.type {
            case .texture:
                if let sampler = base.textureSamplerValue, let mdlTex = sampler.texture {
                    texture = textures.add(mdlTex)
                }
            case .URL:
                if let url = base.urlValue {
                    texture = textures.add(url)
                }
            case .string:
                if let str = base.stringValue {
                    texture = textures.add(str)
                }
            case .color:
                if let cg = base.color, let c = colorComponents(cg) {
                    color = c
                }
            case .float3:
                let v = base.float3Value
                color = SIMD4(clamp(v.x, fallback: 1), clamp(v.y, fallback: 1), clamp(v.z, fallback: 1), 1)
            case .float4:
                let v = base.float4Value
                color = SIMD4(clamp(v.x, fallback: 1), clamp(v.y, fallback: 1), clamp(v.z, fallback: 1), clamp(v.w, fallback: 1))
            default:
                break
            }
        }
        if let opacity = material.property(with: .opacity), opacity.type == .float {
            color.w = clamp(color.w * opacity.floatValue, fallback: 1)
        }
        var metalness: Float = 0
        if let m = material.property(with: .metallic), m.type == .float {
            metalness = clamp(m.floatValue, fallback: 0)
        }
        var roughness: Float = 0.5
        if let r = material.property(with: .roughness), r.type == .float {
            roughness = clamp(r.floatValue, fallback: 0.5)
        }
        return ModelPreviewPayload.Material(
            color: color,
            metalness: metalness,
            roughness: roughness,
            texture: texture,
            lighting: .physicallyBased,
            isDoubleSided: material.materialFace == .doubleSided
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

private struct SceneKitRigBuilder {
    let root: SCNNode
    let limits: ModelPreviewLimits
    var joints: [ModelPreviewPayload.Joint] = []
    var boneNodes: [SCNNode] = []
    var boneIndexByObject: [ObjectIdentifier: Int] = [:]
    var boneIndexByName: [String: Int] = [:]
    var boneIndexByPath: [String: Int] = [:]
    var skeletonRootToSceneRoot: simd_float4x4 = matrix_identity_float4x4
    var skeletonRootInverse: simd_float4x4 = matrix_identity_float4x4
    var skeletonContainer: SCNNode?

    init(root: SCNNode, limits: ModelPreviewLimits) {
        self.root = root
        self.limits = limits
    }

    mutating func collectSkinners(from node: SCNNode) throws {
        var skinners: [SCNSkinner] = []
        node.enumerateHierarchy { current, _ in
            if !current.isHidden, let skinner = current.skinner, !skinner.bones.isEmpty {
                skinners.append(skinner)
            }
        }
        guard !skinners.isEmpty else { return }

        var rawInverseBind: [ObjectIdentifier: simd_float4x4] = [:]
        var orderedBones: [SCNNode] = []
        var seen = Set<ObjectIdentifier>()

        for skinner in skinners {
            if skeletonContainer == nil {
                if let skel = skinner.skeleton {
                    skeletonContainer = skel.parent ?? skel
                } else if let first = skinner.bones.first {
                    skeletonContainer = first.parent
                }
            }
            let invValues = skinner.boneInverseBindTransforms ?? []
            for (i, bone) in skinner.bones.enumerated() {
                let id = ObjectIdentifier(bone)
                if i < invValues.count {
                    rawInverseBind[id] = simd_float4x4(invValues[i].scnMatrix4Value)
                }
                if seen.insert(id).inserted {
                    orderedBones.append(bone)
                }
            }
        }

        guard orderedBones.count <= limits.maxJoints else {
            throw ModelPreviewImportError.tooComplex
        }

        if let container = skeletonContainer, container !== root {
            let toRoot = container.simdConvertTransform(matrix_identity_float4x4, to: root)
            let inv = simd_inverse(toRoot)
            if abs(simd_determinant(toRoot)) > 1e-6 {
                skeletonRootToSceneRoot = toRoot
                skeletonRootInverse = inv
            }
        }

        for (index, bone) in orderedBones.enumerated() {
            let id = ObjectIdentifier(bone)
            boneIndexByObject[id] = index
            boneNodes.append(bone)
        }

        for (index, bone) in orderedBones.enumerated() {
            var parentIndex: Int32 = -1
            var ancestor = bone.parent
            while let current = ancestor {
                if let found = boneIndexByObject[ObjectIdentifier(current)] {
                    parentIndex = Int32(found)
                    break
                }
                if current === root { break }
                ancestor = current.parent
            }

            let localMatrix: simd_float4x4
            if parentIndex >= 0 {
                let parentNode = orderedBones[Int(parentIndex)]
                localMatrix = bone.simdConvertTransform(matrix_identity_float4x4, to: parentNode)
            } else {
                localMatrix = bone.simdConvertTransform(matrix_identity_float4x4, to: root)
            }
            let (bt, br, bs) = ModelPreviewExtractor.decomposeTRS(localMatrix)

            let invBind: simd_float4x4
            if let provided = rawInverseBind[ObjectIdentifier(bone)] {
                invBind = provided * skeletonRootInverse
            } else {
                let worldBind = bone.simdConvertTransform(matrix_identity_float4x4, to: root)
                invBind = abs(simd_determinant(worldBind)) > 1e-6 ? simd_inverse(worldBind) : matrix_identity_float4x4
            }

            let name = ModelPreviewExtractor.sanitizeName(bone.name ?? "", fallback: "joint_\(index)", maxBytes: limits.maxNameBytes)
            joints.append(ModelPreviewPayload.Joint(
                name: name,
                parentIndex: parentIndex,
                bindTranslation: bt,
                bindRotation: br,
                bindScale: bs,
                inverseBindMatrix: invBind
            ))
            if boneIndexByName[name] == nil {
                boneIndexByName[name] = index
            }
        }

        for index in 0 ..< joints.count {
            var parts: [String] = []
            var cursor = index
            var guardCount = 0
            while cursor >= 0 && guardCount <= joints.count {
                parts.append(joints[cursor].name)
                cursor = Int(joints[cursor].parentIndex)
                guardCount += 1
            }
            let fullPath = parts.reversed().joined(separator: "/")
            boneIndexByPath[fullPath] = index
            boneIndexByPath["/" + fullPath] = index
        }
    }

    func readSkinWeights(skinner: SCNSkinner, vertexCount: Int) -> ModelPreviewExtractor.SkinVertexData? {
        guard vertexCount > 0, !joints.isEmpty else { return nil }
        let idxSource = skinner.boneIndices
        let wtSource = skinner.boneWeights
        guard let (rawIndices, idxComps) = ModelPreviewExtractor.readIntVectors(idxSource),
              let rawWeights = ModelPreviewExtractor.readVectors(wtSource, components: wtSource.componentsPerVector) else {
            return nil
        }
        let wtComps = wtSource.componentsPerVector
        guard idxSource.vectorCount == vertexCount, wtSource.vectorCount == vertexCount else {
            return nil
        }
        let boneMap: [Int] = skinner.bones.map { boneIndexByObject[ObjectIdentifier($0)] ?? 0 }
        let nComps = min(idxComps, wtComps)
        var outIndices = [UInt16](repeating: 0, count: vertexCount * 4)
        var outWeights = [Float](repeating: 0, count: vertexCount * 4)
        for v in 0 ..< vertexCount {
            var pairs: [(UInt16, Float)] = []
            pairs.reserveCapacity(nComps)
            let iBase = v * idxComps
            let wBase = v * wtComps
            for k in 0 ..< nComps {
                let bi = rawIndices[iBase + k]
                let bw = rawWeights[wBase + k]
                guard bi >= 0, bi < boneMap.count, bw.isFinite, bw > 0 else { continue }
                pairs.append((UInt16(boneMap[bi]), bw))
            }
            let (ji, jw) = ModelPreviewExtractor.normalizeInfluences(pairs)
            let base = v * 4
            for k in 0 ..< 4 {
                outIndices[base + k] = ji[k]
                outWeights[base + k] = jw[k]
            }
        }
        return ModelPreviewExtractor.SkinVertexData(indices: outIndices, weights: outWeights)
    }

    private func resolveJointIndex(targetPath: String, ownerNode: SCNNode) -> Int? {
        if targetPath.isEmpty {
            return boneIndexByObject[ObjectIdentifier(ownerNode)]
        }
        let trimmed = targetPath.hasPrefix("/") ? String(targetPath.dropFirst()) : targetPath
        if let idx = boneIndexByPath[trimmed] ?? boneIndexByPath["/" + trimmed] {
            return idx
        }
        if let idx = boneIndexByName[trimmed] {
            return idx
        }
        if let leaf = trimmed.split(separator: "/").last.map(String.init), let idx = boneIndexByName[leaf] {
            return idx
        }
        return nil
    }

    private struct RawChannel {
        var times: [Float] = []
        var translations: [(Float, SIMD3<Float>)] = []
        var rotations: [(Float, SIMD4<Float>)] = []
        var scales: [(Float, SIMD3<Float>)] = []
    }

    func extractAnimations(from root: SCNNode) throws -> [ModelPreviewPayload.AnimationClip] {
        var clips: [ModelPreviewPayload.AnimationClip] = []
        var usedNames = Set<String>()
        var totalKeyframes = 0

        var entries: [(node: SCNNode, key: String, player: SCNAnimationPlayer)] = []
        let entryLimit = limits.maxAnimationClips + limits.maxJoints * 8
        var entriesExceeded = false
        root.enumerateHierarchy { node, stop in
            for key in node.animationKeys.sorted() {
                if let player = node.animationPlayer(forKey: key) {
                    guard entries.count < entryLimit else {
                        entriesExceeded = true
                        stop.pointee = true
                        return
                    }
                    entries.append((node, key, player))
                }
            }
        }
        guard !entriesExceeded else { throw ModelPreviewImportError.tooComplex }

        var directBoneChannels: [Int: RawChannel] = [:]
        var directBoneDuration: Float = 0
        var remainingSamples = limits.maxTotalKeyframes * 4

        for entry in entries {
            guard clips.count < limits.maxAnimationClips else {
                throw ModelPreviewImportError.tooComplex
            }
            let scnAnim = entry.player.animation
            let ca = CAAnimation(scnAnimation: scnAnim)
            if let group = ca as? CAAnimationGroup {
                var channels: [Int: RawChannel] = [:]
                let groupDuration = Float(max(0, group.duration > 0 ? group.duration : scnAnim.duration))
                var maxDuration = groupDuration
                for sub in group.animations ?? [] {
                    let subDur = Float(sub.duration > 0 ? sub.duration : Double(groupDuration))
                    maxDuration = max(maxDuration, subDur)
                    try collectPropertyAnimation(sub, ownerNode: entry.node, fallbackDuration: subDur, into: &channels, remainingSamples: &remainingSamples)
                }
                guard !channels.isEmpty else { continue }
                let clipDuration = min(limits.maxAnimationDuration, max(0, maxDuration.isFinite ? maxDuration : 0))
                let tracks = try buildTracks(from: channels, duration: clipDuration, totalKeyframes: &totalKeyframes)
                guard !tracks.isEmpty else { continue }
                let uniqueName = try ModelPreviewExtractor.uniqueClipName(entry.key, used: &usedNames, maxBytes: limits.maxNameBytes)
                clips.append(ModelPreviewPayload.AnimationClip(name: uniqueName, duration: clipDuration, tracks: tracks, events: []))
            } else if boneIndexByObject[ObjectIdentifier(entry.node)] != nil {
                let dur = Float(ca.duration > 0 ? ca.duration : scnAnim.duration)
                directBoneDuration = max(directBoneDuration, dur)
                try collectPropertyAnimation(ca, ownerNode: entry.node, fallbackDuration: dur, into: &directBoneChannels, remainingSamples: &remainingSamples)
            } else {
                var channels: [Int: RawChannel] = [:]
                let dur = Float(ca.duration > 0 ? ca.duration : scnAnim.duration)
                try collectPropertyAnimation(ca, ownerNode: entry.node, fallbackDuration: dur, into: &channels, remainingSamples: &remainingSamples)
                guard !channels.isEmpty else { continue }
                let clipDuration = min(limits.maxAnimationDuration, max(0, dur.isFinite ? dur : 0))
                let tracks = try buildTracks(from: channels, duration: clipDuration, totalKeyframes: &totalKeyframes)
                guard !tracks.isEmpty else { continue }
                let uniqueName = try ModelPreviewExtractor.uniqueClipName(entry.key, used: &usedNames, maxBytes: limits.maxNameBytes)
                clips.append(ModelPreviewPayload.AnimationClip(name: uniqueName, duration: clipDuration, tracks: tracks, events: []))
            }
        }

        if !directBoneChannels.isEmpty {
            guard clips.count < limits.maxAnimationClips else {
                throw ModelPreviewImportError.tooComplex
            }
            let clipDuration = min(limits.maxAnimationDuration, max(0, directBoneDuration.isFinite ? directBoneDuration : 0))
            let tracks = try buildTracks(from: directBoneChannels, duration: clipDuration, totalKeyframes: &totalKeyframes)
            if !tracks.isEmpty {
                let uniqueName = try ModelPreviewExtractor.uniqueClipName("default", used: &usedNames, maxBytes: limits.maxNameBytes)
                clips.append(ModelPreviewPayload.AnimationClip(name: uniqueName, duration: clipDuration, tracks: tracks, events: []))
            }
        }

        return clips
    }

    private func collectPropertyAnimation(_ anim: CAAnimation, ownerNode: SCNNode, fallbackDuration: Float, into channels: inout [Int: RawChannel], remainingSamples: inout Int, depth: Int = 0) throws {
        if let group = anim as? CAAnimationGroup {
            guard depth < 32 else { throw ModelPreviewImportError.tooComplex }
            let d = Float(group.duration > 0 ? group.duration : Double(fallbackDuration))
            for sub in group.animations ?? [] {
                try collectPropertyAnimation(sub, ownerNode: ownerNode, fallbackDuration: d, into: &channels, remainingSamples: &remainingSamples, depth: depth + 1)
            }
            return
        }
        guard let propAnim = anim as? CAPropertyAnimation, let rawKeyPath = propAnim.keyPath else {
            return
        }
        let targetPath: String
        let property: String
        if let dot = rawKeyPath.lastIndex(of: ".") {
            targetPath = String(rawKeyPath[..<dot])
            property = String(rawKeyPath[rawKeyPath.index(after: dot)...])
        } else {
            targetPath = ""
            property = rawKeyPath
        }
        guard let jointIndex = resolveJointIndex(targetPath: targetPath, ownerNode: ownerNode) else {
            return
        }
        let duration = Float(propAnim.duration > 0 ? propAnim.duration : Double(fallbackDuration))
        let safeDuration = duration.isFinite && duration >= 0 ? duration : 0

        var samples: [(Float, Any)] = []
        if let kf = propAnim as? CAKeyframeAnimation, let values = kf.values, !values.isEmpty {
            guard values.count <= limits.maxKeyframesPerTrack, values.count <= remainingSamples else {
                throw ModelPreviewImportError.tooComplex
            }
            remainingSamples -= values.count
            let keyTimes = kf.keyTimes
            for (i, value) in values.enumerated() {
                let frac: Float
                if let kt = keyTimes, i < kt.count {
                    frac = kt[i].floatValue
                } else {
                    frac = values.count > 1 ? Float(i) / Float(values.count - 1) : 0
                }
                let time = max(0, frac.isFinite ? frac * safeDuration : 0)
                samples.append((time, value))
            }
        } else if let basic = propAnim as? CABasicAnimation {
            if let from = basic.fromValue {
                samples.append((0, from))
            }
            if let to = basic.toValue {
                samples.append((safeDuration, to))
            }
            guard samples.count <= remainingSamples else { throw ModelPreviewImportError.tooComplex }
            remainingSamples -= samples.count
        }
        guard !samples.isEmpty else { return }

        var channel = channels[jointIndex] ?? RawChannel()
        let isRoot = joints[jointIndex].parentIndex < 0
        let rootTransform = isRoot ? skeletonRootToSceneRoot : matrix_identity_float4x4
        let applyRootTransform = isRoot && rootTransform != matrix_identity_float4x4

        for (time, rawValue) in samples {
            guard let nsValue = rawValue as? NSValue else { continue }
            switch property {
            case "position", "translation":
                let v = nsValue.scnVector3Value
                var vec = SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z))
                if applyRootTransform {
                    let p = rootTransform * SIMD4<Float>(vec, 1)
                    vec = SIMD3<Float>(p.x, p.y, p.z)
                }
                if vec.x.isFinite && vec.y.isFinite && vec.z.isFinite {
                    channel.translations.append((time, vec))
                }
            case "orientation":
                let v = nsValue.scnVector4Value
                var q = ModelPreviewExtractor.normalizeQuat(SIMD4<Float>(Float(v.x), Float(v.y), Float(v.z), Float(v.w)))
                if applyRootTransform {
                    let (_, rq, _) = ModelPreviewExtractor.decomposeTRS(rootTransform)
                    q = (simd_quatf(vector: rq) * simd_quatf(vector: q)).normalized.vector
                }
                channel.rotations.append((time, q))
            case "rotation":
                let v = nsValue.scnVector4Value
                let axis = SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z))
                let l = simd_length(axis)
                let angle = Float(v.w)
                var q = l > 1e-6 && angle.isFinite ? simd_quatf(angle: angle, axis: axis / l).normalized.vector : SIMD4<Float>(0, 0, 0, 1)
                if applyRootTransform {
                    let (_, rq, _) = ModelPreviewExtractor.decomposeTRS(rootTransform)
                    q = (simd_quatf(vector: rq) * simd_quatf(vector: q)).normalized.vector
                }
                channel.rotations.append((time, q))
            case "eulerAngles":
                let v = nsValue.scnVector3Value
                let qx = simd_quatf(angle: Float(v.x), axis: SIMD3<Float>(1, 0, 0))
                let qy = simd_quatf(angle: Float(v.y), axis: SIMD3<Float>(0, 1, 0))
                let qz = simd_quatf(angle: Float(v.z), axis: SIMD3<Float>(0, 0, 1))
                var q = (qz * qy * qx).normalized.vector
                if applyRootTransform {
                    let (_, rq, _) = ModelPreviewExtractor.decomposeTRS(rootTransform)
                    q = (simd_quatf(vector: rq) * simd_quatf(vector: q)).normalized.vector
                }
                channel.rotations.append((time, q))
            case "scale":
                let v = nsValue.scnVector3Value
                var s = SIMD3<Float>(Float(v.x), Float(v.y), Float(v.z))
                if applyRootTransform {
                    let (_, _, rs) = ModelPreviewExtractor.decomposeTRS(rootTransform)
                    s *= rs
                }
                if s.x.isFinite && s.y.isFinite && s.z.isFinite {
                    channel.scales.append((time, s))
                }
            case "transform":
                let m = rootTransform * simd_float4x4(nsValue.scnMatrix4Value)
                let (t, r, s) = ModelPreviewExtractor.decomposeTRS(m)
                channel.translations.append((time, t))
                channel.rotations.append((time, r))
                channel.scales.append((time, s))
            default:
                break
            }
        }
        channels[jointIndex] = channel
    }

    private func buildTracks(from channels: [Int: RawChannel], duration: Float, totalKeyframes: inout Int) throws -> [ModelPreviewPayload.AnimationTrack] {
        var tracks: [ModelPreviewPayload.AnimationTrack] = []
        for jointIndex in channels.keys.sorted() {
            guard let ch = channels[jointIndex] else { continue }
            let tSorted = ch.translations.sorted { $0.0 < $1.0 }
            let rSorted = ch.rotations.sorted { $0.0 < $1.0 }
            let sSorted = ch.scales.sorted { $0.0 < $1.0 }
            var rawTimes: [Float] = []
            rawTimes.reserveCapacity(tSorted.count + rSorted.count + sSorted.count)
            for (t, _) in tSorted { rawTimes.append(min(duration, max(0, t))) }
            for (t, _) in rSorted { rawTimes.append(min(duration, max(0, t))) }
            for (t, _) in sSorted { rawTimes.append(min(duration, max(0, t))) }
            rawTimes.sort()
            var times: [Float] = []
            for t in rawTimes {
                if let last = times.last, abs(t - last) <= 1e-5 { continue }
                times.append(t)
            }
            guard !times.isEmpty else { continue }
            guard times.count <= limits.maxKeyframesPerTrack else {
                throw ModelPreviewImportError.tooComplex
            }
            totalKeyframes += times.count
            guard totalKeyframes <= limits.maxTotalKeyframes else {
                throw ModelPreviewImportError.tooComplex
            }

            var outT: [Float] = []
            if !tSorted.isEmpty {
                outT.reserveCapacity(times.count * 3)
                for time in times {
                    let v = sampleVec3(tSorted, at: time)
                    outT.append(contentsOf: [v.x, v.y, v.z])
                }
            }
            var outR: [Float] = []
            if !rSorted.isEmpty {
                outR.reserveCapacity(times.count * 4)
                for time in times {
                    let q = sampleQuat(rSorted, at: time)
                    outR.append(contentsOf: [q.x, q.y, q.z, q.w])
                }
            }
            var outS: [Float] = []
            if !sSorted.isEmpty {
                outS.reserveCapacity(times.count * 3)
                for time in times {
                    let v = sampleVec3(sSorted, at: time)
                    outS.append(contentsOf: [v.x, v.y, v.z])
                }
            }
            guard !outT.isEmpty || !outR.isEmpty || !outS.isEmpty else { continue }
            tracks.append(ModelPreviewPayload.AnimationTrack(
                jointIndex: UInt32(jointIndex),
                times: times,
                translations: outT,
                rotations: outR,
                scales: outS
            ))
        }
        return tracks
    }

    private func sampleVec3(_ samples: [(Float, SIMD3<Float>)], at time: Float) -> SIMD3<Float> {
        guard let first = samples.first else { return .zero }
        if samples.count == 1 || time <= first.0 { return first.1 }
        if let last = samples.last, time >= last.0 { return last.1 }
        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            if samples[mid].0 <= time { lo = mid } else { hi = mid }
        }
        let span = samples[hi].0 - samples[lo].0
        let u = span > 1e-7 ? min(1, max(0, (time - samples[lo].0) / span)) : 0
        return simd_mix(samples[lo].1, samples[hi].1, SIMD3<Float>(repeating: u))
    }

    private func sampleQuat(_ samples: [(Float, SIMD4<Float>)], at time: Float) -> SIMD4<Float> {
        guard let first = samples.first else { return SIMD4<Float>(0, 0, 0, 1) }
        if samples.count == 1 || time <= first.0 { return first.1 }
        if let last = samples.last, time >= last.0 { return last.1 }
        var lo = 0
        var hi = samples.count - 1
        while lo + 1 < hi {
            let mid = (lo + hi) >> 1
            if samples[mid].0 <= time { lo = mid } else { hi = mid }
        }
        let span = samples[hi].0 - samples[lo].0
        let u = span > 1e-7 ? min(1, max(0, (time - samples[lo].0) / span)) : 0
        let q0 = simd_quatf(vector: samples[lo].1)
        var q1v = samples[hi].1
        if simd_dot(samples[lo].1, q1v) < 0 { q1v = -q1v }
        let q1 = simd_quatf(vector: q1v)
        return ModelPreviewExtractor.normalizeQuat(simd_slerp(q0, q1, u).vector)
    }
}

private struct ModelIORigBuilder {
    let limits: ModelPreviewLimits
    var joints: [ModelPreviewPayload.Joint] = []
    var jointPaths: [String] = []
    var indexByPath: [String: Int] = [:]
    var indexByName: [String: Int] = [:]
    var boundAnimations: [MDLPackedJointAnimation] = []

    init(limits: ModelPreviewLimits) {
        self.limits = limits
    }

    mutating func collect(from asset: MDLAsset) throws {
        var foundSkeleton: MDLSkeleton?
        var seenAnim = Set<ObjectIdentifier>()

        func walk(_ object: MDLObject) {
            if let skel = object as? MDLSkeleton, foundSkeleton == nil {
                foundSkeleton = skel
            }
            for comp in object.components {
                if let bind = comp as? MDLAnimationBindComponent {
                    if foundSkeleton == nil, let skel = bind.skeleton {
                        foundSkeleton = skel
                    }
                    if let packed = bind.jointAnimation as? MDLPackedJointAnimation, seenAnim.insert(ObjectIdentifier(packed)).inserted {
                        boundAnimations.append(packed)
                    }
                }
            }
            for child in object.children.objects {
                walk(child)
            }
        }
        for i in 0 ..< asset.count {
            walk(asset.object(at: i))
        }
        for anim in asset.animations.objects {
            if let packed = anim as? MDLPackedJointAnimation, seenAnim.insert(ObjectIdentifier(packed)).inserted {
                boundAnimations.append(packed)
            }
        }
        guard let skeleton = foundSkeleton else { return }
        let paths = skeleton.jointPaths
        guard !paths.isEmpty else { return }
        guard paths.count <= limits.maxJoints else {
            throw ModelPreviewImportError.tooComplex
        }
        let bindTransforms = skeleton.jointBindTransforms.float4x4Array
        let restTransforms = skeleton.jointRestTransforms.float4x4Array

        jointPaths = paths
        for (i, path) in paths.enumerated() {
            indexByPath[path] = i
            let leaf = path.split(separator: "/").last.map(String.init) ?? path
            if indexByName[leaf] == nil {
                indexByName[leaf] = i
            }
        }

        for (i, path) in paths.enumerated() {
            let parts = path.split(separator: "/")
            let parentPath = parts.count > 1 ? parts.dropLast().joined(separator: "/") : ""
            let parentIndex: Int32 = parentPath.isEmpty ? -1 : Int32(indexByPath[parentPath] ?? -1)
            let bindWorld = i < bindTransforms.count ? bindTransforms[i] : matrix_identity_float4x4
            let invBind = abs(simd_determinant(bindWorld)) > 1e-6 ? simd_inverse(bindWorld) : matrix_identity_float4x4
            let localBind: simd_float4x4
            if i < restTransforms.count {
                localBind = restTransforms[i]
            } else if parentIndex >= 0, Int(parentIndex) < bindTransforms.count {
                let pWorld = bindTransforms[Int(parentIndex)]
                localBind = (abs(simd_determinant(pWorld)) > 1e-6 ? simd_inverse(pWorld) : matrix_identity_float4x4) * bindWorld
            } else {
                localBind = bindWorld
            }
            let (bt, br, bs) = ModelPreviewExtractor.decomposeTRS(localBind)
            let leaf = parts.last.map(String.init) ?? "joint_\(i)"
            let name = ModelPreviewExtractor.sanitizeName(leaf, fallback: "joint_\(i)", maxBytes: limits.maxNameBytes)
            joints.append(ModelPreviewPayload.Joint(
                name: name,
                parentIndex: parentIndex,
                bindTranslation: bt,
                bindRotation: br,
                bindScale: bs,
                inverseBindMatrix: invBind
            ))
        }
    }

    func jointIndex(forPath path: String) -> Int? {
        if let idx = indexByPath[path] { return idx }
        let trimmed = path.hasPrefix("/") ? String(path.dropFirst()) : path
        if let idx = indexByPath[trimmed] { return idx }
        if let leaf = trimmed.split(separator: "/").last.map(String.init), let idx = indexByName[leaf] {
            return idx
        }
        return nil
    }

    func extractAnimations(from asset: MDLAsset) throws -> [ModelPreviewPayload.AnimationClip] {
        guard !joints.isEmpty else { return [] }
        var clips: [ModelPreviewPayload.AnimationClip] = []
        var usedNames = Set<String>()
        var totalKeyframes = 0

        for packed in boundAnimations {
            let paths = packed.jointPaths
            guard clips.count < limits.maxAnimationClips, paths.count <= limits.maxJoints,
                  packed.translations.elementCount <= limits.maxJoints,
                  packed.rotations.elementCount <= limits.maxJoints,
                  packed.scales.elementCount <= limits.maxJoints,
                  packed.translations.timeSampleCount <= limits.maxKeyframesPerTrack,
                  packed.rotations.timeSampleCount <= limits.maxKeyframesPerTrack,
                  packed.scales.timeSampleCount <= limits.maxKeyframesPerTrack else {
                throw ModelPreviewImportError.tooComplex
            }
            let tTimes = packed.translations.keyTimes.map(\.doubleValue)
            let rTimes = packed.rotations.keyTimes.map(\.doubleValue)
            let sTimes = packed.scales.keyTimes.map(\.doubleValue)
            let rawTimes = (tTimes + rTimes + sTimes).filter { $0.isFinite }.sorted()
            var uniqueTimes: [Double] = []
            for t in rawTimes {
                if let last = uniqueTimes.last, abs(t - last) <= 1e-5 { continue }
                uniqueTimes.append(t)
            }
            guard let minTime = uniqueTimes.first, let maxTime = uniqueTimes.last else { continue }
            guard uniqueTimes.count <= limits.maxKeyframesPerTrack else {
                throw ModelPreviewImportError.tooComplex
            }
            let duration = min(limits.maxAnimationDuration, Float(max(0, maxTime - minTime)))
            let shiftedTimes = uniqueTimes.map { min(duration, max(0, Float($0 - minTime))) }
            let hasT = !tTimes.isEmpty
            let hasR = !rTimes.isEmpty
            let hasS = !sTimes.isEmpty
            guard hasT || hasR || hasS else { continue }
            var seenJoint = Set<Int>()
            let mappedJoints = paths.enumerated().compactMap { localIndex, path -> (Int, Int)? in
                guard let jointIndex = self.jointIndex(forPath: path), seenJoint.insert(jointIndex).inserted else { return nil }
                return (localIndex, jointIndex)
            }
            guard !mappedJoints.isEmpty else { continue }
            let keyframes = shiftedTimes.count * mappedJoints.count
            guard keyframes <= limits.maxTotalKeyframes - totalKeyframes else {
                throw ModelPreviewImportError.tooComplex
            }
            totalKeyframes += keyframes

            var sampledT: [[SIMD3<Float>]] = []
            var sampledR: [[simd_quatf]] = []
            var sampledS: [[SIMD3<Float>]] = []
            for t in uniqueTimes {
                if hasT { sampledT.append(packed.translations.float3Array(atTime: t)) }
                if hasR { sampledR.append(packed.rotations.floatQuaternionArray(atTime: t)) }
                if hasS { sampledS.append(packed.scales.float3Array(atTime: t)) }
            }

            var tracks: [ModelPreviewPayload.AnimationTrack] = []
            for (localIndex, jointIdx) in mappedJoints {
                var outT: [Float] = []
                var outR: [Float] = []
                var outS: [Float] = []
                if hasT {
                    outT.reserveCapacity(shiftedTimes.count * 3)
                    for step in 0 ..< shiftedTimes.count {
                        let arr = sampledT[step]
                        let v = localIndex < arr.count ? arr[localIndex] : joints[jointIdx].bindTranslation
                        let safe = (v.x.isFinite && v.y.isFinite && v.z.isFinite) ? v : joints[jointIdx].bindTranslation
                        outT.append(contentsOf: [safe.x, safe.y, safe.z])
                    }
                }
                if hasR {
                    outR.reserveCapacity(shiftedTimes.count * 4)
                    for step in 0 ..< shiftedTimes.count {
                        let arr = sampledR[step]
                        let q = localIndex < arr.count ? ModelPreviewExtractor.normalizeQuat(arr[localIndex].vector) : joints[jointIdx].bindRotation
                        outR.append(contentsOf: [q.x, q.y, q.z, q.w])
                    }
                }
                if hasS {
                    outS.reserveCapacity(shiftedTimes.count * 3)
                    for step in 0 ..< shiftedTimes.count {
                        let arr = sampledS[step]
                        let v = localIndex < arr.count ? arr[localIndex] : joints[jointIdx].bindScale
                        let safe = (v.x.isFinite && v.y.isFinite && v.z.isFinite) ? v : joints[jointIdx].bindScale
                        outS.append(contentsOf: [safe.x, safe.y, safe.z])
                    }
                }
                tracks.append(ModelPreviewPayload.AnimationTrack(
                    jointIndex: UInt32(jointIdx),
                    times: shiftedTimes,
                    translations: outT,
                    rotations: outR,
                    scales: outS
                ))
            }
            guard !tracks.isEmpty else { continue }
            let name = try ModelPreviewExtractor.uniqueClipName(packed.name, used: &usedNames, maxBytes: limits.maxNameBytes)
            clips.append(ModelPreviewPayload.AnimationClip(name: name, duration: duration, tracks: tracks, events: []))
        }
        return clips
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
