import LoomModelPayload
#if canImport(LoomSIMD)
import LoomSIMD
#endif

struct USDSkeleton {
    private struct Channel {
        var times: [Double] = []
        var values: [[Double]] = []
        var width = 3

        func sample(_ time: Double, joint: Int) -> [Float]? {
            guard !values.isEmpty else { return nil }
            var high = values.count - 1
            var low = 0
            while low < high {
                let middle = (low + high) / 2
                if times[middle] < time {
                    low = middle + 1
                } else {
                    high = middle
                }
            }
            func element(_ index: Int) -> [Float]? {
                let start = joint * width
                guard start + width <= values[index].count else { return nil }
                return values[index][start ..< start + width].map { Float($0) }
            }
            guard let next = element(low) else { return nil }
            guard low > 0, times[low] > time, let previous = element(low - 1) else { return next }
            let span = times[low] - times[low - 1]
            let amount = span > 0 ? Float((time - times[low - 1]) / span) : 0
            guard width == 4 else {
                return zip(previous, next).map { $0 + ($1 - $0) * amount }
            }
            let from = simd_quatf(vector: SIMD4(previous[1], previous[2], previous[3], previous[0]))
            var to = SIMD4(next[1], next[2], next[3], next[0])
            if simd_dot(from.vector, to) < 0 {
                to = -to
            }
            let result = simd_slerp(from, simd_quatf(vector: to), amount).vector
            return [result.w, result.x, result.y, result.z]
        }
    }

    let path: String
    let jointPaths: [String]
    let joints: [ModelPreviewPayload.Joint]
    private let indices: [String: Int]

    init?(_ stage: USDStage, _ node: USDNode, world: simd_float4x4, limits: ModelPreviewLimits) throws {
        let paths = stage.value(node, "joints")?.names ?? []
        guard !paths.isEmpty else { return nil }
        guard paths.count <= limits.maxJoints else { throw ModelReaderError.tooComplex }
        var indices: [String: Int] = [:]
        for (index, path) in paths.enumerated() where indices[path] == nil {
            indices[path] = index
        }
        func matrices(_ name: String) -> [simd_float4x4] {
            let values = stage.value(node, name)?.values ?? []
            guard values.count == paths.count * 16 else { return [] }
            return paths.indices.compactMap { USDTransform.matrix(Array(values[$0 * 16 ..< $0 * 16 + 16])) }
        }
        let bind = matrices("bindTransforms")
        let rest = matrices("restTransforms")
        let usable = { (matrix: simd_float4x4) in abs(simd_determinant(matrix)) > 1e-6 }
        var joints: [ModelPreviewPayload.Joint] = []
        for (index, path) in paths.enumerated() {
            var parent = -1
            var prefix = Substring(path)
            var steps = 0
            while let slash = prefix.lastIndex(of: "/"), steps < USDLayer.maxDepth {
                prefix = prefix[..<slash]
                steps += 1
                if let found = indices[String(prefix)] {
                    parent = found
                    break
                }
            }
            let own = bind.isEmpty ? matrix_identity_float4x4 : world * bind[index]
            var local: simd_float4x4
            if !rest.isEmpty {
                local = parent < 0 ? world * rest[index] : rest[index]
            } else if parent >= 0, !bind.isEmpty {
                let above = world * bind[parent]
                local = (usable(above) ? above.inverse : matrix_identity_float4x4) * own
            } else {
                local = own
            }
            let (translation, rotation, scale) = ModelMath.decompose(local)
            joints.append(ModelPreviewPayload.Joint(
                name: ModelNames.sanitize(path, fallback: "joint_\(index)", maxBytes: limits.maxNameBytes),
                parentIndex: Int32(parent), bindTranslation: translation, bindRotation: rotation, bindScale: scale,
                inverseBindMatrix: usable(own) ? own.inverse : matrix_identity_float4x4))
        }
        self.path = node.path
        self.jointPaths = paths
        self.joints = joints
        self.indices = indices
    }

    func joint(for path: String) -> Int? {
        indices[path]
    }

    func clip(_ stage: USDStage, _ node: USDNode, world: simd_float4x4, limits: ModelPreviewLimits, keyframes: inout Int,
              names: inout Set<String>) throws -> ModelPreviewPayload.AnimationClip? {
        let paths = stage.value(node, "joints")?.names ?? []
        guard !paths.isEmpty, paths.count <= limits.maxJoints else { return nil }
        func channel(_ name: String, width: Int) throws -> Channel {
            var channel = Channel(width: width)
            guard let attribute = stage.attribute(node, name) else { return channel }
            guard attribute.samples.count <= limits.maxKeyframesPerTrack else { throw ModelReaderError.tooComplex }
            for sample in attribute.samples {
                if let values = sample.value.values, values.count == paths.count * width {
                    channel.times.append(sample.time)
                    channel.values.append(values)
                }
            }
            if channel.values.isEmpty, let values = attribute.value?.values, values.count == paths.count * width {
                channel.times = [0]
                channel.values = [values]
            }
            return channel
        }
        let translations = try channel("translations", width: 3)
        let rotations = try channel("rotations", width: 4)
        let scales = try channel("scales", width: 3)
        let channels = [translations, rotations, scales]
        let animated = channels.filter { $0.times.count > 1 }
        let times = Array(Set((animated.isEmpty ? channels : animated).flatMap(\.times))).sorted()
        guard let first = times.first, let last = times.last else { return nil }
        guard times.count <= limits.maxKeyframesPerTrack else { throw ModelReaderError.tooComplex }
        var rate = stage.metadata["timeCodesPerSecond"]?.double ?? stage.metadata["framesPerSecond"]?.double ?? 24
        if !(rate > 0 && rate.isFinite) {
            rate = 24
        }
        let duration = min(limits.maxAnimationDuration, Float((last - first) / rate))
        let shifted = times.map { min(duration, max(0, Float(($0 - first) / rate))) }
        var seen = Set<Int>()
        var tracks: [ModelPreviewPayload.AnimationTrack] = []
        for (local, path) in paths.enumerated() {
            guard let index = joint(for: path), seen.insert(index).inserted else { continue }
            keyframes += times.count
            guard keyframes <= limits.maxTotalKeyframes else { throw ModelReaderError.tooComplex }
            let joint = joints[index]
            let root = joint.parentIndex < 0 ? world : matrix_identity_float4x4
            let moved = ModelMath.decompose(root)
            var track = ModelPreviewPayload.AnimationTrack(jointIndex: UInt32(index), times: shifted)
            for time in times {
                if !translations.values.isEmpty {
                    let value = translations.sample(time, joint: local) ?? [0, 0, 0]
                    let point = root * SIMD4<Float>(value[0], value[1], value[2], 1)
                    let finite = point.x.isFinite && point.y.isFinite && point.z.isFinite
                    let safe = finite ? SIMD3(point.x, point.y, point.z) : joint.bindTranslation
                    track.translations.append(contentsOf: [safe.x, safe.y, safe.z])
                }
                if !rotations.values.isEmpty {
                    var value = joint.bindRotation
                    if let sample = rotations.sample(time, joint: local) {
                        value = ModelMath.quaternion(SIMD4(sample[1], sample[2], sample[3], sample[0]))
                        if joint.parentIndex < 0 {
                            value = ModelMath.quaternion((simd_quatf(vector: moved.rotation) * simd_quatf(vector: value)).vector)
                        }
                    }
                    track.rotations.append(contentsOf: [value.x, value.y, value.z, value.w])
                }
                if !scales.values.isEmpty {
                    let value = scales.sample(time, joint: local) ?? [1, 1, 1]
                    var safe = SIMD3(value[0], value[1], value[2]) * (joint.parentIndex < 0 ? moved.scale : SIMD3(1, 1, 1))
                    if !(safe.x.isFinite && safe.y.isFinite && safe.z.isFinite) {
                        safe = joint.bindScale
                    }
                    track.scales.append(contentsOf: [safe.x, safe.y, safe.z])
                }
            }
            tracks.append(track)
        }
        guard !tracks.isEmpty else { return nil }
        tracks.sort { $0.jointIndex < $1.jointIndex }
        let name = try ModelNames.unique(node.name, used: &names, maxBytes: limits.maxNameBytes)
        return ModelPreviewPayload.AnimationClip(name: name, duration: duration, tracks: tracks, events: [])
    }
}
