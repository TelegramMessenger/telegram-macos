import Foundation
import LoomModelPayload
#if canImport(LoomSIMD)
import LoomSIMD
#endif

struct USDScene {
    private struct Placement {
        let node: USDNode
        let world: simd_float4x4
        let material: USDMaterialBinding?
        let skeleton: String?
    }

    private var assembly: ModelAssembly
    private let stage: USDStage
    private var placements: [Placement] = []
    private var skeletons: [(node: USDNode, world: simd_float4x4)] = []
    private var animations: [USDNode] = []
    private let archive: USDZArchive?
    private var converted = 0

    private static let maxConverted = 1 << 26

    init(_ bytes: [UInt8], assembly: ModelAssembly) throws {
        self.assembly = assembly
        let limits = assembly.limits
        let resources = assembly.resources
        let fileLimit = Int(clamping: limits.maxFileSize)
        var archive: USDZArchive?
        var name = ""
        var content = bytes
        if USDZArchive.isArchive(bytes) {
            let opened = try USDZArchive(bytes)
            name = opened.rootName
            content = opened.file(name) ?? []
            archive = opened
        }
        self.archive = archive
        var loadedBytes = content.count
        stage = try USDStage(root: try USDScene.layer(content), name: name) { path in
            guard let data = archive.map({ $0.file(path) }) ?? resources.file(path, fileLimit).map({ [UInt8]($0) }) else { return nil }
            loadedBytes += data.count
            guard loadedBytes <= fileLimit else { throw ModelReaderError.tooLarge }
            return try USDScene.layer(data)
        }
    }

    private static func layer(_ bytes: [UInt8]) throws -> USDLayer {
        if USDCReader.isCrate(bytes) {
            return try USDCReader.layer(bytes)
        }
        return try USDAParser.layer(bytes)
    }

    mutating func payload() throws -> ModelPreviewPayload {
        try visit(stage.root, parent: matrix_identity_float4x4, material: nil, skeleton: nil)
        let limits = assembly.limits
        var skeleton: USDSkeleton?
        var world = matrix_identity_float4x4
        let bound = placements.compactMap(\.skeleton)
        for candidate in skeletons where bound.isEmpty || bound.contains(candidate.node.path) {
            if let found = try USDSkeleton(stage, candidate.node, world: candidate.world, limits: limits) {
                skeleton = found
                world = candidate.world
                break
            }
        }
        for placement in placements {
            try add(placement, skeleton: skeleton, skeletonWorld: world)
        }
        var clips: [ModelPreviewPayload.AnimationClip] = []
        if let skeleton {
            var keyframes = 0
            var names = Set<String>()
            for node in animations {
                if let clip = try skeleton.clip(stage, node, world: world, limits: limits, keyframes: &keyframes, names: &names) {
                    guard clips.count < limits.maxAnimationClips else { throw ModelReaderError.tooComplex }
                    clips.append(clip)
                }
            }
        }
        return try assembly.payload(skeleton: skeleton.map { ModelPreviewPayload.Skeleton(joints: $0.joints) }, animations: clips)
    }

    private mutating func visit(_ node: USDNode, parent: simd_float4x4, material: USDMaterialBinding?, skeleton: String?) throws {
        var world = parent
        var material = material
        var skeleton = skeleton
        if node !== stage.root {
            guard node.active, node.specifier == .define else { return }
            if stage.value(node, "visibility")?.text == "invisible" || stage.value(node, "purpose")?.text == "guide" {
                return
            }
            let local = try USDTransform.local(stage, node)
            world = local.resets ? local.matrix : parent * local.matrix
            material = stage.materialBinding(node, under: material)
            skeleton = stage.targets(node, "skel:skeleton").first ?? skeleton
        }
        switch node.typeName {
        case "Mesh":
            placements.append(Placement(node: node, world: world, material: material, skeleton: skeleton))
        case "Skeleton":
            skeletons.append((node, world))
        case "SkelAnimation":
            animations.append(node)
        case "Material", "Shader", "GeomSubset":
            return
        default:
            if let shape = USDGprim.shape(stage, node) {
                try add(shape, node: node, world: world, material: material)
            }
        }
        for child in node.children {
            try visit(child, parent: world, material: material, skeleton: skeleton)
        }
    }

    private mutating func materialIndex(_ binding: USDMaterialBinding?, doubleSided: Bool) throws -> Int32 {
        guard let binding else { return try USDMaterialReader.unbound(doubleSided: doubleSided, assembly: &assembly) }
        let archive = archive
        let stage = stage
        let resources = assembly.resources
        let limit = Int(clamping: assembly.limits.maxFileSize)
        let reader = USDMaterialReader(stage: stage) { path in
            archive.map { $0.file(path).map { Data($0) } } ?? resources.file(path, limit)
        }
        return try reader.material(at: binding.path, doubleSided: doubleSided, assembly: &assembly)
    }

    private mutating func add(_ placement: Placement, skeleton: USDSkeleton?, skeletonWorld: simd_float4x4) throws {
        let node = placement.node
        let limits = assembly.limits
        guard let points = stage.floats(node, "points", width: 3), !points.isEmpty else { return }
        guard points.count / 3 <= limits.maxVertices else { throw ModelReaderError.tooComplex }
        guard let faces = try stage.faces(node, maxTriangles: limits.maxTriangles) else { return }
        converted += points.count + faces.indices.count + faces.counts.count
        guard converted <= USDScene.maxConverted else { throw ModelReaderError.tooComplex }
        var source = ModelMeshSource(positions: points)
        let normals = stage.primvar(node, "primvars:normals", width: 3, fallback: .constant)
            ?? stage.primvar(node, "normals", width: 3, fallback: .vertex)
        let texcoords = stage.textureCoordinates(node)
        source.normals = normals?.values ?? []
        source.texcoords = texcoords?.values ?? []
        for index in stride(from: 1, to: source.texcoords.count, by: 2) {
            source.texcoords[index] = 1 - source.texcoords[index]
        }
        var transform = placement.world
        if let skeleton, let weights = skinWeights(node, skeleton: skeleton, vertexCount: source.vertexCount) {
            source.skin = weights
            let bind = stage.value(node, "primvars:skel:geomBindTransform")?.values.flatMap(USDTransform.matrix) ?? matrix_identity_float4x4
            transform = skeletonWorld * bind
        }

        let leftHanded = stage.value(node, "orientation")?.text == "leftHanded"
        let doubleSided = stage.value(node, "doubleSided")?.flag ?? false
        var groups: [(material: USDMaterialBinding?, faces: [Int])] = []
        var taken = [Bool](repeating: false, count: faces.counts.count)
        for subset in node.children where subset.typeName == "GeomSubset" && subset.active {
            var members: [Int] = []
            for face in stage.integers(subset, "indices") ?? [] where face >= 0 && face < taken.count && !taken[face] {
                taken[face] = true
                members.append(face)
            }
            guard groups.count < limits.maxMeshes else { throw ModelReaderError.tooComplex }
            groups.append((stage.materialBinding(subset, under: placement.material), members))
        }
        groups.append((placement.material, taken.indices.filter { !taken[$0] }))

        for group in groups {
            var corners: [ModelCorner] = []
            for face in group.faces {
                let count = faces.counts[face]
                let start = faces.starts[face]
                guard count >= 3 else { continue }
                for step in 1 ..< count - 1 {
                    for offset in [0, step, step + 1] {
                        let corner = start + (leftHanded ? count - 1 - offset : offset)
                        let position = faces.indices[corner]
                        corners.append(ModelCorner(
                            position: UInt32(exactly: position) ?? ModelCorner.absent,
                            normal: normals?.index(position: position, face: face, corner: corner) ?? ModelCorner.absent,
                            texcoord: texcoords?.index(position: position, face: face, corner: corner) ?? ModelCorner.absent))
                    }
                }
            }
            guard !corners.isEmpty else { continue }
            let material = try materialIndex(group.material, doubleSided: doubleSided)
            try assembly.add(source, corners: corners, transform: transform, material: material)
        }
    }

    private mutating func add(_ shape: USDGprim, node: USDNode, world: simd_float4x4, material: USDMaterialBinding?) throws {
        let source = ModelMeshSource(positions: shape.points.flatMap { [$0.x, $0.y, $0.z] },
                                     normals: shape.normals.flatMap { [$0.x, $0.y, $0.z] })
        let corners = shape.triangles.map { ModelCorner(position: UInt32($0), normal: shape.normals.isEmpty ? ModelCorner.absent : UInt32($0)) }
        let index = try materialIndex(material, doubleSided: stage.value(node, "doubleSided")?.flag ?? false)
        try assembly.add(source, corners: corners, transform: world, material: index)
    }

    private func skinWeights(_ node: USDNode, skeleton: USDSkeleton, vertexCount: Int) -> ModelSkinWeights? {
        guard let joints = stage.attribute(node, "primvars:skel:jointIndices"), let indices = stage.integers(node, "primvars:skel:jointIndices"),
              let weights = stage.value(node, "primvars:skel:jointWeights")?.values else { return nil }
        let width = joints.elementSize ?? 1
        let rigid = joints.interpolation == "constant"
        let rows = rigid ? 1 : vertexCount
        guard width >= 1, width <= 64, indices.count == rows * width, weights.count == indices.count else { return nil }
        let order = stage.value(node, "skel:joints")?.names ?? skeleton.jointPaths
        let map = order.map { skeleton.joint(for: $0) ?? 0 }
        return ModelSkinWeights.packed(vertexCount: vertexCount, components: width) { vertex, component in
            let at = (rigid ? 0 : vertex * width) + component
            let index = indices[at]
            let weight = Float(weights[at])
            guard index >= 0, index < map.count, weight.isFinite, weight > 0 else { return nil }
            return (UInt16(map[index]), weight)
        }
    }
}
