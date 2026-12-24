import XCTest
import simd
import SceneKit
import ModelIO
import LoomModelPayload
@testable import PlatformModelMac

final class MacModelSkeletonTests: XCTestCase {
    func testClipNamesStripPathsAndReserveSpaceForCollisionSuffixes() throws {
        var used = Set<String>()
        XCTAssertEqual(try MacModelExtractor.uniqueClipName("/private/models/longname_2", used: &used, maxBytes: 10), "longname_2")
        XCTAssertEqual(try MacModelExtractor.uniqueClipName("private\\longname_2", used: &used, maxBytes: 10), "longname_3")
        XCTAssertEqual(try MacModelExtractor.uniqueClipName("WALK", used: &used, maxBytes: 10), "WALK")
    }

    func testExtractModelIOAssetSkeletonWeightsAndPackedAnimation() throws {
        let allocator = MDLMeshBufferDataAllocator()
        let positions: [SIMD3<Float>] = [
            SIMD3(0, 0, 0), SIMD3(1, 0, 0), SIMD3(0, 1, 0), SIMD3(0, 2, 0),
        ]
        let normals: [SIMD3<Float>] = Array(repeating: SIMD3(0, 0, 1), count: 4)
        let uvs: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(0, 0.5), SIMD2(0, 1)]
        let jointIdx: [SIMD4<UInt16>] = [
            SIMD4(0, 0, 0, 0),
            SIMD4(0, 1, 0, 0),
            SIMD4(0, 1, 1, 0),
            SIMD4(1, 0, 0, 0),
        ]
        let jointWt: [SIMD4<Float>] = [
            SIMD4(2, 0, 0, 0),
            SIMD4(0.3, 0.7, 0, 0),
            SIMD4(0.25, 0.25, 0.5, 0),
            SIMD4(1, 0, 0, 0),
        ]
        let indices: [UInt16] = [0, 1, 2, 1, 3, 2]

        let posBuf = allocator.newBuffer(with: packedBytes(positions), type: .vertex)
        let normBuf = allocator.newBuffer(with: packedBytes(normals), type: .vertex)
        let uvBuf = allocator.newBuffer(with: packedBytes(uvs), type: .vertex)
        let idxBuf = allocator.newBuffer(with: packedBytes(jointIdx), type: .vertex)
        let wtBuf = allocator.newBuffer(with: packedBytes(jointWt), type: .vertex)
        let triBuf = allocator.newBuffer(with: packedBytes(indices), type: .index)

        let descriptor = MDLVertexDescriptor()
        descriptor.attributes = NSMutableArray(array: [
            MDLVertexAttribute(name: MDLVertexAttributePosition, format: .float3, offset: 0, bufferIndex: 0),
            MDLVertexAttribute(name: MDLVertexAttributeNormal, format: .float3, offset: 0, bufferIndex: 1),
            MDLVertexAttribute(name: MDLVertexAttributeTextureCoordinate, format: .float2, offset: 0, bufferIndex: 2),
            MDLVertexAttribute(name: MDLVertexAttributeJointIndices, format: .uShort4, offset: 0, bufferIndex: 3),
            MDLVertexAttribute(name: MDLVertexAttributeJointWeights, format: .float4, offset: 0, bufferIndex: 4),
        ])
        descriptor.layouts = NSMutableArray(array: [
            MDLVertexBufferLayout(stride: MemoryLayout<SIMD3<Float>>.stride),
            MDLVertexBufferLayout(stride: MemoryLayout<SIMD3<Float>>.stride),
            MDLVertexBufferLayout(stride: MemoryLayout<SIMD2<Float>>.stride),
            MDLVertexBufferLayout(stride: MemoryLayout<SIMD4<UInt16>>.stride),
            MDLVertexBufferLayout(stride: MemoryLayout<SIMD4<Float>>.stride),
        ])

        let mat = MDLMaterial(name: "PBR", scatteringFunction: MDLPhysicallyPlausibleScatteringFunction())
        mat.setProperty(MDLMaterialProperty(name: "baseColor", semantic: .baseColor, float4: SIMD4(0.2, 0.6, 0.9, 1)))
        mat.setProperty(MDLMaterialProperty(name: "metallic", semantic: .metallic, float: 0.3))
        mat.setProperty(MDLMaterialProperty(name: "roughness", semantic: .roughness, float: 0.4))

        let submesh = MDLSubmesh(indexBuffer: triBuf, indexCount: indices.count, indexType: .uInt16, geometryType: .triangles, material: mat)
        let mesh = MDLMesh(vertexBuffers: [posBuf, normBuf, uvBuf, idxBuf, wtBuf], vertexCount: 4, descriptor: descriptor, submeshes: [submesh])

        let skeleton = MDLSkeleton(name: "Skel", jointPaths: ["root", "root/child"])
        var childBind = matrix_identity_float4x4
        childBind.columns.3 = SIMD4(0, 1, 0, 1)
        skeleton.jointBindTransforms.float4x4Array = [matrix_identity_float4x4, childBind]
        skeleton.jointRestTransforms.float4x4Array = [matrix_identity_float4x4, childBind]

        let packed = MDLPackedJointAnimation(name: "wave", jointPaths: ["root", "root/child"])
        packed.translations.set(float3Array: [SIMD3(0, 0, 0), SIMD3(0, 1, 0)], atTime: 0)
        packed.translations.set(float3Array: [SIMD3(0, 0, 0), SIMD3(0, 1.5, 0)], atTime: 0.5)
        packed.rotations.set(floatQuaternionArray: [simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), simd_quatf(ix: 0, iy: 0, iz: 0, r: 1)], atTime: 0)
        packed.rotations.set(floatQuaternionArray: [simd_quatf(ix: 0, iy: 0, iz: 0, r: 1), simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1))], atTime: 0.5)
        packed.scales.set(float3Array: [SIMD3(1, 1, 1), SIMD3(1, 1, 1)], atTime: 0)
        packed.scales.set(float3Array: [SIMD3(1, 1, 1), SIMD3(1, 1, 1)], atTime: 0.5)

        let bind = MDLAnimationBindComponent()
        bind.skeleton = skeleton
        bind.jointAnimation = packed
        bind.jointPaths = ["root", "root/child"]
        mesh.setComponent(bind, for: MDLComponent.self)

        let asset = MDLAsset(bufferAllocator: allocator)
        asset.add(skeleton)
        asset.add(mesh)

        let payload = try MacModelExtractor.extract(asset, limits: .standard)
        try payload.validate(limits: .standard)
        XCTAssertEqual(payload.skeleton?.joints.count, 2)
        XCTAssertEqual(payload.skeleton?.joints[1].parentIndex, 0)
        XCTAssertEqual(payload.skeleton?.joints[1].bindTranslation.y ?? 0, 1.0, accuracy: 1e-4)
        XCTAssertEqual(payload.animations.count, 1)
        XCTAssertEqual(payload.animations[0].name, "wave")
        XCTAssertEqual(payload.animations[0].duration, 0.5, accuracy: 1e-4)
        XCTAssertEqual(payload.animations[0].tracks.count, 2)
        XCTAssertEqual(payload.meshes.count, 1)
        XCTAssertTrue(payload.meshes[0].isSkinned)
        XCTAssertEqual(payload.meshes[0].texcoords.count, 8)
        XCTAssertEqual(payload.materials.count, 1)
        XCTAssertEqual(payload.materials[0].metalness, 0.3, accuracy: 1e-3)
        XCTAssertEqual(payload.materials[0].roughness, 0.4, accuracy: 1e-3)
    }

    func testNormalizeInfluencesDropsWeakestAndNormalizes() {
        let (indices, weights) = MacModelExtractor.normalizeInfluences([
            (0, 0.1), (1, 0.5), (2, 0.2), (3, 0.4), (4, 0.3), (1, 0.1),
        ])
        XCTAssertEqual(indices, [1, 3, 4, 2])
        let sum = weights.reduce(0, +)
        XCTAssertEqual(sum, 1.0, accuracy: 1e-5)
        XCTAssertEqual(weights[0], 0.6 / 1.5, accuracy: 1e-5)
        XCTAssertEqual(weights[1], 0.4 / 1.5, accuracy: 1e-5)
        XCTAssertEqual(weights[2], 0.3 / 1.5, accuracy: 1e-5)
        XCTAssertEqual(weights[3], 0.2 / 1.5, accuracy: 1e-5)
    }

    func testDirectSCNSkinnerWithBindTransformAndFiveInfluences() throws {
        let vertices = [SCNVector3(0, 0, 0), SCNVector3(1, 0, 0), SCNVector3(0, 1, 0)]
        let normals = [SCNVector3(0, 0, 1), SCNVector3(0, 0, 1), SCNVector3(0, 0, 1)]
        let element = SCNGeometryElement(indices: [UInt32(0), 1, 2], primitiveType: .triangles)
        let geometry = SCNGeometry(sources: [SCNGeometrySource(vertices: vertices), SCNGeometrySource(normals: normals)], elements: [element])

        let root = SCNNode()
        var bones: [SCNNode] = []
        var invBinds: [NSValue] = []
        for i in 0 ..< 5 {
            let b = SCNNode()
            b.name = "b\(i)"
            b.simdPosition = SIMD3(0, Float(i) * 0.5, 0)
            if i == 0 {
                root.addChildNode(b)
            } else {
                bones[i - 1].addChildNode(b)
            }
            bones.append(b)
            let world = b.simdConvertTransform(matrix_identity_float4x4, to: root)
            invBinds.append(NSValue(scnMatrix4: SCNMatrix4(simd_inverse(world))))
        }

        let rawIdx: [UInt16] = [0, 1, 2, 3, 4, 0, 1, 2, 3, 4, 0, 1, 2, 3, 4]
        let rawWt: [Float] = [0.05, 0.4, 0.25, 0.2, 0.1, 0.05, 0.4, 0.25, 0.2, 0.1, 0.05, 0.4, 0.25, 0.2, 0.1]
        let idxSource = SCNGeometrySource(
            data: packedBytes(rawIdx),
            semantic: .boneIndices,
            vectorCount: 3,
            usesFloatComponents: false,
            componentsPerVector: 5,
            bytesPerComponent: 2,
            dataOffset: 0,
            dataStride: 10
        )
        let wtSource = SCNGeometrySource(
            data: packedBytes(rawWt),
            semantic: .boneWeights,
            vectorCount: 3,
            usesFloatComponents: true,
            componentsPerVector: 5,
            bytesPerComponent: 4,
            dataOffset: 0,
            dataStride: 20
        )
        let skinner = SCNSkinner(baseGeometry: geometry, bones: bones, boneInverseBindTransforms: invBinds, boneWeights: wtSource, boneIndices: idxSource)
        skinner.skeleton = bones[0]
        skinner.baseGeometryBindTransform = SCNMatrix4MakeTranslation(2, 0, 0)

        let meshNode = SCNNode(geometry: geometry)
        meshNode.skinner = skinner
        root.addChildNode(meshNode)

        let anim = CABasicAnimation(keyPath: "position")
        anim.fromValue = NSValue(scnVector3: SCNVector3(0, 0.5, 0))
        anim.toValue = NSValue(scnVector3: SCNVector3(0, 1.0, 0))
        anim.duration = 0.4
        bones[1].addAnimation(anim, forKey: "lift")

        let payload = try MacModelExtractor.extract(root, limits: .standard)
        try payload.validate(limits: .standard)
        XCTAssertEqual(payload.skeleton?.joints.count, 5)
        XCTAssertEqual(payload.meshes[0].positions[0], 2.0, accuracy: 1e-4)
        XCTAssertEqual(Array(payload.meshes[0].jointIndices.prefix(4)), [1, 2, 3, 4])
        let wSum = payload.meshes[0].jointWeights.prefix(4).reduce(0, +)
        XCTAssertEqual(wSum, 1.0, accuracy: 1e-4)
        XCTAssertEqual(payload.animations.count, 1)
        XCTAssertEqual(payload.animations[0].duration, 0.4, accuracy: 1e-4)
    }
}
