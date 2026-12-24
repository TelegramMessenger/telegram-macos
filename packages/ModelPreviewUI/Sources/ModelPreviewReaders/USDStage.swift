struct USDAttribute {
    var value: USDValue?
    var samples: [(time: Double, value: USDValue)] = []
    var interpolation: String?
    var elementSize: Int?
    var typeName = ""
}

struct USDOpinion: Hashable {
    let layer: Int
    let spec: Int
    let map: [PathMap]

    struct PathMap: Hashable {
        let from: String
        let to: String
    }

    func mapped(_ path: String) -> String {
        var result = path
        for entry in map.reversed() {
            if result == entry.from {
                result = entry.to
            } else if result.hasPrefix(entry.from + "/") {
                result = entry.to + result.dropFirst(entry.from.count)
            }
        }
        return result
    }
}

struct USDMaterialBinding {
    let path: String
    let overridesDescendants: Bool
}

final class USDNode {
    let name: String
    let path: String
    var typeName = ""
    var specifier = USDSpecifier.over
    var active = true
    var opinions: [(layer: Int, spec: Int, map: [USDOpinion.PathMap])] = []
    var children: [USDNode] = []
    weak var parent: USDNode?

    init(name: String, path: String, parent: USDNode?) {
        self.name = name
        self.path = path
        self.parent = parent
    }
}

struct USDStage {
    private static let maxNodes = 100_000
    private static let maxOpinions = 64
    private static let maxLayers = 64
    private static let maxWork = 1 << 20
    private static let workOfAFile = 256

    private(set) var layers: [USDLayer]
    private let open: (String) throws -> (layer: USDLayer, name: String)?
    private var stacks: [Int: [Int]] = [:]
    private var layerNames: [String: Int]
    private var names: [String]
    private var missing = Set<String>()
    private(set) var root = USDNode(name: "", path: "/", parent: nil)
    private var nodes: [String: USDNode] = [:]
    private var nodeCount = 0
    private var work = 0

    var metadata: [String: USDValue] { layers[0].metadata }

    init(root layer: USDLayer, name: String, open: @escaping (String) throws -> (layer: USDLayer, name: String)?) throws {
        layers = [layer]
        layerNames = [name: 0]
        names = [name]
        self.open = open
        try compose(root, from: stack(0).map { USDOpinion(layer: $0, spec: 0, map: []) }, depth: 0)
    }

    func name(of layer: Int) -> String? {
        layer < names.count ? names[layer] : nil
    }

    func node(at path: String) -> USDNode? {
        nodes[path]
    }

    private mutating func compose(_ node: USDNode, from sites: [USDOpinion], depth: Int) throws {
        guard depth < USDLayer.maxDepth, nodeCount < USDStage.maxNodes else { throw ModelReaderError.tooComplex }
        nodeCount += 1
        var opinions: [USDOpinion] = []
        var visited = Set<USDOpinion>()
        var selections: [String: String] = [:]
        for site in sites {
            try expand(site, into: &opinions, visited: &visited, selections: &selections, depth: 0)
        }
        nodes[node.path] = node
        var specifier: USDSpecifier?
        var active: Bool?
        for opinion in opinions {
            let spec = layers[opinion.layer].prims[opinion.spec]
            node.opinions.append((opinion.layer, opinion.spec, opinion.map))
            if node.typeName.isEmpty {
                node.typeName = spec.typeName
            }
            if spec.specifier != .over, specifier == nil {
                specifier = spec.specifier
            }
            if active == nil {
                active = spec.metadata["active"]?.flag
            }
        }
        node.specifier = specifier ?? .over
        node.active = active ?? true
        guard node.active else { return }
        var names: [String] = []
        var seen = Set<String>()
        for opinion in opinions {
            let prims = layers[opinion.layer].prims
            for child in prims[opinion.spec].children where seen.insert(prims[child].name).inserted {
                names.append(prims[child].name)
            }
        }
        for name in names {
            var childSites: [USDOpinion] = []
            for opinion in opinions {
                if let child = layers[opinion.layer].childIndex[opinion.spec]?[name] {
                    childSites.append(USDOpinion(layer: opinion.layer, spec: child, map: opinion.map))
                }
            }
            let path = node.path == "/" ? "/" + name : node.path + "/" + name
            guard path.utf8.count <= USDLayer.maxPathBytes else { throw ModelReaderError.tooComplex }
            let child = USDNode(name: name, path: path, parent: node)
            node.children.append(child)
            try compose(child, from: childSites, depth: depth + 1)
        }
    }

    private mutating func expand(_ site: USDOpinion, into opinions: inout [USDOpinion], visited: inout Set<USDOpinion>,
                                 selections: inout [String: String], depth: Int) throws {
        guard depth < USDLayer.maxDepth else { throw ModelReaderError.tooComplex }
        try spend(1)
        guard visited.insert(USDOpinion(layer: site.layer, spec: site.spec, map: [])).inserted else { return }
        guard opinions.count < USDStage.maxOpinions else { throw ModelReaderError.tooComplex }
        opinions.append(site)
        let spec = layers[site.layer].prims[site.spec]
        if case let .dictionary(variants)? = spec.metadata["variants"] {
            try spend(variants.count)
            for (set, variant) in variants where selections[set] == nil {
                selections[set] = variant.text
            }
        }
        for arc in references(spec.metadata["inherits"]) {
            try follow(arc, from: site, spec: spec, into: &opinions, visited: &visited, selections: &selections, depth: depth)
        }
        for set in spec.variants.keys.sorted() {
            guard let variant = selections[set], let index = spec.variants[set]?[variant] else { continue }
            try expand(USDOpinion(layer: site.layer, spec: index, map: site.map), into: &opinions, visited: &visited, selections: &selections, depth: depth + 1)
        }
        for key in ["references", "payload", "specializes"] {
            for arc in references(spec.metadata[key]) {
                try follow(arc, from: site, spec: spec, into: &opinions, visited: &visited, selections: &selections, depth: depth)
            }
        }
    }

    private mutating func follow(_ arc: USDReference, from site: USDOpinion, spec: USDPrimSpec, into opinions: inout [USDOpinion],
                                 visited: inout Set<USDOpinion>, selections: inout [String: String], depth: Int) throws {
        try spend(1)
        var layerIndex = site.layer
        if !arc.asset.isEmpty {
            guard let index = try load(arc.asset, from: site.layer) else { return }
            layerIndex = index
        }
        let layer = layers[layerIndex]
        var path = arc.primPath
        if path.isEmpty {
            if let name = layer.metadata["defaultPrim"]?.text {
                path = "/" + name
            } else if let first = layer.prims[0].children.first {
                path = layer.prims[first].path
            }
        }
        var map = site.map
        if map.count >= USDLayer.maxDepth {
            throw ModelReaderError.tooComplex
        }
        map.append(USDOpinion.PathMap(from: path, to: spec.path))
        for index in try stack(layerIndex) {
            guard let target = layers[index].prim(at: path), target != 0 else { continue }
            try expand(USDOpinion(layer: index, spec: target, map: map), into: &opinions, visited: &visited, selections: &selections, depth: depth + 1)
        }
    }

    private mutating func spend(_ amount: Int) throws {
        work += amount
        guard work <= USDStage.maxWork else { throw ModelReaderError.tooComplex }
    }

    private mutating func stack(_ index: Int) throws -> [Int] {
        if let found = stacks[index] {
            return found
        }
        var result: [Int] = []
        var pending = [index]
        while let next = pending.popLast() {
            guard !result.contains(next) else { continue }
            result.append(next)
            let assets: [String]
            switch layers[next].metadata["subLayers"] {
            case let .references(list): assets = list.map(\.asset)
            case let .strings(names): assets = names
            default: assets = []
            }
            for asset in assets.prefix(USDStage.maxLayers).reversed() {
                if let layer = try load(asset, from: next) {
                    pending.append(layer)
                }
            }
        }
        stacks[index] = result
        return result
    }

    private mutating func load(_ asset: String, from index: Int) throws -> Int? {
        guard let name = USDZArchive.resolve(asset, from: names[index]) else { return nil }
        if let index = layerNames[name] {
            return index
        }
        guard layers.count < USDStage.maxLayers else { throw ModelReaderError.tooComplex }
        guard !missing.contains(name) else { return nil }
        try spend(USDStage.workOfAFile)
        guard let opened = try open(name) else {
            missing.insert(name)
            return nil
        }
        layers.append(opened.layer)
        names.append(opened.name)
        layerNames[name] = layers.count - 1
        return layers.count - 1
    }

    private func references(_ value: USDValue?) -> [USDReference] {
        switch value {
        case let .references(list): return list
        case let .asset(asset): return [USDReference(asset: asset)]
        case let .strings(paths): return paths.map { USDReference(primPath: $0) }
        default: return []
        }
    }

    func attribute(_ node: USDNode, _ name: String) -> USDAttribute? {
        var result: USDAttribute?
        for opinion in node.opinions {
            guard let property = layers[opinion.layer].prims[opinion.spec].properties[name], !property.isRelationship else { continue }
            if result == nil {
                result = USDAttribute()
            }
            if result?.interpolation == nil {
                result?.interpolation = property.interpolation
            }
            if result?.elementSize == nil {
                result?.elementSize = property.elementSize
            }
            if result?.typeName.isEmpty == true {
                result?.typeName = property.typeName
            }
            if result?.value == nil, result?.samples.isEmpty == true {
                result?.value = property.value
                result?.samples = property.samples
            }
        }
        return result
    }

    func size(_ node: USDNode) -> Int {
        node.opinions.reduce(0) { size, opinion in
            layers[opinion.layer].prims[opinion.spec].properties.values.reduce(size) { size, property in
                property.samples.reduce(size + 1 + (property.value?.count ?? 0)) { $0 + 1 + $1.value.count }
            }
        }
    }

    func value(_ node: USDNode, _ name: String) -> USDValue? {
        guard let attribute = attribute(node, name) else { return nil }
        if let value = attribute.value {
            if case .none = value {
                return nil
            }
            return value
        }
        return attribute.samples.first?.value
    }

    func targets(_ node: USDNode, _ name: String) -> [String] {
        for opinion in node.opinions {
            if let targets = layers[opinion.layer].prims[opinion.spec].properties[name]?.targets {
                let origin = USDOpinion(layer: opinion.layer, spec: opinion.spec, map: opinion.map)
                return targets.map(origin.mapped)
            }
        }
        return []
    }

    func materialBinding(_ node: USDNode, under parent: USDMaterialBinding?) -> USDMaterialBinding? {
        if let parent, parent.overridesDescendants {
            return parent
        }
        for opinion in node.opinions {
            guard let property = layers[opinion.layer].prims[opinion.spec].properties["material:binding"], let targets = property.targets else { continue }
            let origin = USDOpinion(layer: opinion.layer, spec: opinion.spec, map: opinion.map)
            return targets.first.map { USDMaterialBinding(path: origin.mapped($0), overridesDescendants: property.overridesDescendants) } ?? parent
        }
        return parent
    }

    func propertyNames(_ node: USDNode) -> [String] {
        var names = Set<String>()
        for opinion in node.opinions {
            names.formUnion(layers[opinion.layer].prims[opinion.spec].properties.keys)
        }
        return names.sorted()
    }
}
