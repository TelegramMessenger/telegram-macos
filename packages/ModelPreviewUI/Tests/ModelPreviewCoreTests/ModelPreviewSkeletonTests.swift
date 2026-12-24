import XCTest
import simd
@testable import ModelPreviewCore
@testable import ModelPreviewImport

func littleEndianBytes(_ value: UInt32) -> [UInt8] {
    return (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }
}

final class ModelPreviewSkeletonTests: XCTestCase {
    private var fixturesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .appendingPathComponent("Fixtures", isDirectory: true)
    }

    private func makeMatrix(t: SIMD3<Float>, r: SIMD4<Float>, s: SIMD3<Float>) -> simd_float4x4 {
        let q = simd_quatf(vector: r)
        let rot = simd_float4x4(q)
        let scale = simd_float4x4(diagonal: SIMD4<Float>(s.x, s.y, s.z, 1))
        var m = rot * scale
        m.columns.3 = SIMD4<Float>(t.x, t.y, t.z, 1)
        return m
    }

    private func sampleSkinnedPayload() -> ModelPreviewPayload {
        let j0 = ModelPreviewPayload.Joint(
            name: "base",
            parentIndex: -1,
            bindTranslation: SIMD3(0, 0, 0),
            bindRotation: SIMD4(0, 0, 0, 1),
            bindScale: SIMD3(1, 1, 1),
            inverseBindMatrix: matrix_identity_float4x4
        )
        var inv1 = matrix_identity_float4x4
        inv1.columns.3 = SIMD4(0, -1, 0, 1)
        let j1 = ModelPreviewPayload.Joint(
            name: "tip",
            parentIndex: 0,
            bindTranslation: SIMD3(0, 1, 0),
            bindRotation: SIMD4(0, 0, 0, 1),
            bindScale: SIMD3(1, 1, 1),
            inverseBindMatrix: inv1
        )
        let mesh = ModelPreviewPayload.Mesh(
            positions: [0, 0, 0, 1, 0, 0, 0, 2, 0],
            normals: [0, 0, 1, 0, 0, 1, 0, 0, 1],
            texcoords: [0, 0, 1, 0, 0, 1],
            indices: [0, 1, 2],
            material: 0,
            jointIndices: [0, 0, 0, 0, 0, 1, 0, 0, 1, 0, 0, 0],
            jointWeights: [1, 0, 0, 0, 0.5, 0.5, 0, 0, 1, 0, 0, 0]
        )
        let material = ModelPreviewPayload.Material(
            color: SIMD4(0.8, 0.4, 0.2, 1),
            metalness: 0.1,
            roughness: 0.5,
            texture: -1,
            lighting: .physicallyBased,
            isDoubleSided: false
        )
        let q90 = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1)).vector
        let track = ModelPreviewPayload.AnimationTrack(
            jointIndex: 1,
            times: [0, 0.5, 1.0],
            translations: [0, 1, 0, 0, 1.1, 0, 0, 1, 0],
            rotations: [0, 0, 0, 1, q90.x, q90.y, q90.z, q90.w, 0, 0, 0, 1],
            scales: [1, 1, 1, 1, 1, 1, 1, 1, 1]
        )
        let clip = ModelPreviewPayload.AnimationClip(
            name: "bend",
            duration: 1.0,
            tracks: [track],
            events: [
                ModelPreviewPayload.AnimationEvent(time: 0.5, name: "peak"),
                ModelPreviewPayload.AnimationEvent(time: 1.0, name: "end"),
            ]
        )
        return ModelPreviewPayload(
            meshes: [mesh],
            materials: [material],
            textures: [],
            skeleton: ModelPreviewPayload.Skeleton(joints: [j0, j1]),
            animations: [clip]
        )
    }

    func testExtractHeroUsdzFixtureSkeletonClipsAndTexture() throws {
        let url = fixturesDirectory.appendingPathComponent("hero.usdz")
        let payload = try ModelPreviewImporter.importPayload(url: url, limits: .standard)
        try payload.validate(limits: .standard)

        let skeleton = try XCTUnwrap(payload.skeleton)
        XCTAssertEqual(skeleton.joints.count, 13)
        XCTAssertEqual(skeleton.joints[0].name, "root")
        XCTAssertEqual(skeleton.joints[0].parentIndex, -1)
        let jointNames = Set(skeleton.joints.map(\.name))
        for expected in ["root", "hips", "torso", "head", "leftArm", "rightHand", "leftLeg", "rightShin"] {
            XCTAssertTrue(jointNames.contains(expected), "missing joint \(expected)")
        }

        var worldBind = [simd_float4x4](repeating: matrix_identity_float4x4, count: skeleton.joints.count)
        for i in 0 ..< skeleton.joints.count {
            let j = skeleton.joints[i]
            let local = makeMatrix(t: j.bindTranslation, r: j.bindRotation, s: j.bindScale)
            worldBind[i] = j.parentIndex >= 0 ? worldBind[Int(j.parentIndex)] * local : local
            let product = worldBind[i] * j.inverseBindMatrix
            for c in 0 ..< 4 {
                for r in 0 ..< 4 {
                    let expected: Float = c == r ? 1 : 0
                    XCTAssertEqual(product[c][r], expected, accuracy: 1e-3, "joint \(j.name) bind*invBind [\(c),\(r)]")
                }
            }
        }

        XCTAssertFalse(payload.meshes.isEmpty)
        for mesh in payload.meshes {
            XCTAssertTrue(mesh.isSkinned)
            XCTAssertEqual(mesh.jointIndices.count, mesh.vertexCount * 4)
            XCTAssertEqual(mesh.jointWeights.count, mesh.vertexCount * 4)
            for v in 0 ..< mesh.vertexCount {
                let sum = mesh.jointWeights[v * 4] + mesh.jointWeights[v * 4 + 1] + mesh.jointWeights[v * 4 + 2] + mesh.jointWeights[v * 4 + 3]
                XCTAssertEqual(sum, 1.0, accuracy: 1e-3)
            }
        }

        let clipNames = Set(payload.animations.map(\.name))
        XCTAssertEqual(clipNames, Set(["idle", "walk", "run", "jump"]))
        let walk = try XCTUnwrap(payload.animations.first(where: { $0.name == "walk" }))
        XCTAssertEqual(walk.duration, 1.0, accuracy: 0.05)
        XCTAssertGreaterThanOrEqual(walk.tracks.count, 8)
        let run = try XCTUnwrap(payload.animations.first(where: { $0.name == "run" }))
        XCTAssertEqual(run.duration, 0.5, accuracy: 0.05)
        let jump = try XCTUnwrap(payload.animations.first(where: { $0.name == "jump" }))
        XCTAssertEqual(jump.duration, 0.75, accuracy: 0.05)

        XCTAssertEqual(payload.textures.count, 1)
        XCTAssertEqual(payload.textures[0].width, 64)
        XCTAssertEqual(payload.textures[0].height, 64)
        XCTAssertEqual(payload.materials.count, 1)
        XCTAssertEqual(payload.materials[0].texture, 0)
        XCTAssertEqual(payload.materials[0].lighting, .physicallyBased)

        let wire = payload.encoded()
        let decoded = try ModelPreviewPayload.decode(wire, limits: .standard)
        XCTAssertEqual(decoded, payload)
        let decodedPlugin = try ModelPreviewPayload.decode(wire, limits: .plugin)
        XCTAssertEqual(decodedPlugin, payload)
    }

    func testExtractTwoBoneUsdzFixtureExactMath() throws {
        let url = fixturesDirectory.appendingPathComponent("two_bone.usdz")
        let payload = try ModelPreviewImporter.importPayload(url: url, limits: .standard)
        try payload.validate(limits: .standard)

        let skeleton = try XCTUnwrap(payload.skeleton)
        XCTAssertEqual(skeleton.joints.count, 2)
        XCTAssertEqual(skeleton.joints[0].name, "base")
        XCTAssertEqual(skeleton.joints[0].parentIndex, -1)
        XCTAssertEqual(skeleton.joints[1].name, "tip")
        XCTAssertEqual(skeleton.joints[1].parentIndex, 0)
        XCTAssertEqual(skeleton.joints[1].bindTranslation.y, 1.0, accuracy: 1e-3)
        XCTAssertEqual(skeleton.joints[1].inverseBindMatrix.columns.3.y, -1.0, accuracy: 1e-3)

        let clip = try XCTUnwrap(payload.animations.first(where: { $0.name == "bend" }))
        XCTAssertEqual(clip.duration, 1.0, accuracy: 0.05)
        let tipTrack = try XCTUnwrap(clip.tracks.first(where: { $0.jointIndex == 1 }))
        XCTAssertGreaterThanOrEqual(tipTrack.times.count, 2)
        let lastIdx = (tipTrack.times.count - 1) * 4
        let qEnd = SIMD4<Float>(tipTrack.rotations[lastIdx], tipTrack.rotations[lastIdx + 1], tipTrack.rotations[lastIdx + 2], tipTrack.rotations[lastIdx + 3])
        let expected = simd_quatf(angle: .pi / 2, axis: SIMD3(0, 0, 1)).vector
        XCTAssertEqual(abs(simd_dot(qEnd, expected)), 1.0, accuracy: 1e-3)
    }

    func testV2RoundTripAndTruncationAndTrailingBytes() throws {
        let payload = sampleSkinnedPayload()
        XCTAssertTrue(payload.requiresVersion2)
        let data = payload.encoded()
        let decoded = try ModelPreviewPayload.decode(data, limits: .standard)
        XCTAssertEqual(decoded, payload)

        for cut in [0, 4, 8, 20, 31, 32, data.count / 2, data.count - 1] {
            XCTAssertThrowsError(try ModelPreviewPayload.decode(data.prefix(cut), limits: .standard), "cut \(cut)")
        }
        var extra = data
        extra.append(0x42)
        XCTAssertThrowsError(try ModelPreviewPayload.decode(extra, limits: .standard))
    }

    func testV2RejectsCyclesBadIndicesUnnormalizedWeightsAndBadKeyframes() {
        var cyclic = sampleSkinnedPayload()
        cyclic.skeleton?.joints[0].parentIndex = 1
        XCTAssertThrowsError(try cyclic.validate(limits: .standard))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(cyclic.encoded(), limits: .standard))

        var selfLoop = sampleSkinnedPayload()
        selfLoop.skeleton?.joints[1].parentIndex = 1
        XCTAssertThrowsError(try selfLoop.validate(limits: .standard))

        var badJointIdx = sampleSkinnedPayload()
        badJointIdx.meshes[0].jointIndices[0] = 9
        XCTAssertThrowsError(try badJointIdx.validate(limits: .standard))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(badJointIdx.encoded(), limits: .standard))

        var badWeights = sampleSkinnedPayload()
        badWeights.meshes[0].jointWeights[0] = 0.5
        XCTAssertThrowsError(try badWeights.validate(limits: .standard))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(badWeights.encoded(), limits: .standard))

        var negWeight = sampleSkinnedPayload()
        negWeight.meshes[0].jointWeights[0] = -0.2
        negWeight.meshes[0].jointWeights[1] = 1.2
        XCTAssertThrowsError(try negWeight.validate(limits: .standard))

        var badQuat = sampleSkinnedPayload()
        badQuat.skeleton?.joints[0].bindRotation = SIMD4(0, 0, 0, 0)
        XCTAssertThrowsError(try badQuat.validate(limits: .standard))

        var nonMonotonic = sampleSkinnedPayload()
        nonMonotonic.animations[0].tracks[0].times = [0.0, 0.8, 0.4]
        XCTAssertThrowsError(try nonMonotonic.validate(limits: .standard))

        var pastDuration = sampleSkinnedPayload()
        pastDuration.animations[0].tracks[0].times = [0.0, 0.5, 2.0]
        XCTAssertThrowsError(try pastDuration.validate(limits: .standard))

        var dupTrack = sampleSkinnedPayload()
        dupTrack.animations[0].tracks.append(dupTrack.animations[0].tracks[0])
        XCTAssertThrowsError(try dupTrack.validate(limits: .standard))

        var nulName = sampleSkinnedPayload()
        nulName.skeleton?.joints[0].name = "bad\0name"
        XCTAssertThrowsError(try nulName.validate(limits: .standard))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(nulName.encoded(), limits: .standard))

        var eventPastEnd = sampleSkinnedPayload()
        eventPastEnd.animations[0].events.append(ModelPreviewPayload.AnimationEvent(time: 5.0, name: "late"))
        XCTAssertThrowsError(try eventPastEnd.validate(limits: .standard))

        var limits = ModelPreviewLimits.standard
        limits.maxJoints = 1
        XCTAssertThrowsError(try sampleSkinnedPayload().validate(limits: limits)) { error in
            XCTAssertEqual(error as? ModelPreviewPayloadError, .limitExceeded)
        }
        var clipLimits = ModelPreviewLimits.standard
        clipLimits.maxAnimationClips = 0
        XCTAssertThrowsError(try sampleSkinnedPayload().validate(limits: clipLimits)) { error in
            XCTAssertEqual(error as? ModelPreviewPayloadError, .limitExceeded)
        }
        var byteLimits = ModelPreviewLimits.standard
        byteLimits.maxPayloadBytes = 64
        XCTAssertThrowsError(try ModelPreviewPayload.decode(sampleSkinnedPayload().encoded(), limits: byteLimits)) { error in
            XCTAssertEqual(error as? ModelPreviewPayloadError, .limitExceeded)
        }
    }

    func testV2HeaderReservedAndUnknownVersionRejected() {
        var data = sampleSkinnedPayload().encoded()
        data.replaceSubrange(4 ..< 8, with: littleEndianBytes(3))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(data, limits: .standard))

        var reserved = sampleSkinnedPayload().encoded()
        reserved.replaceSubrange(28 ..< 32, with: littleEndianBytes(1))
        XCTAssertThrowsError(try ModelPreviewPayload.decode(reserved, limits: .standard))
    }
}
