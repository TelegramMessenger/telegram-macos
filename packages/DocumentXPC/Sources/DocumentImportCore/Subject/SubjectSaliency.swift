import Foundation

struct SubjectPatches {
    private static let rounds = 8
    private static let compactness: Float = 12

    let grid: SubjectGrid
    private(set) var labels: [Int] = []
    private(set) var colors: [SIMD3<Float>] = []
    private(set) var centers: [SIMD2<Float>] = []
    private(set) var sizes: [Int] = []
    private(set) var neighbors: [[Int]] = []
    private(set) var isEdge: [Bool] = []
    var count: Int { sizes.count }

    init(_ picture: SubjectPicture, wanted: Int) {
        grid = picture.grid
        labels = merged(clustered(picture, wanted), smallest: max(2, grid.count / wanted / 4))
        let count = (labels.max() ?? 0) + 1, side = Float(max(grid.width, grid.height))
        colors = [SIMD3<Float>](repeating: .zero, count: count)
        centers = [SIMD2<Float>](repeating: .zero, count: count)
        sizes = [Int](repeating: 0, count: count)
        isEdge = [Bool](repeating: false, count: count)
        var links = [Set<Int>](repeating: [], count: count)
        for index in 0 ..< grid.count {
            let label = labels[index]
            colors[label] += picture.labs[index]
            centers[label] += SIMD2(Float(index % grid.width), Float(index / grid.width))
            sizes[label] += 1
            if grid.isEdge(index) { isEdge[label] = true }
            for direction in 0 ..< 4 {
                guard let other = grid.neighbor(index, direction), labels[other] != label else { continue }
                links[label].insert(labels[other])
                links[labels[other]].insert(label)
            }
        }
        for label in 0 ..< count {
            colors[label] /= Float(sizes[label])
            centers[label] /= Float(sizes[label]) * side
        }
        neighbors = links.map { $0.sorted() }
    }

    private func clustered(_ picture: SubjectPicture, _ wanted: Int) -> [Int] {
        let step = max(2, Int((Double(grid.count) / Double(wanted)).squareRoot())), weight = Self.compactness / Float(step)
        var seeds: [(color: SIMD3<Float>, x: Float, y: Float)] = []
        for y in stride(from: step / 2, to: max(grid.height, step / 2 + 1), by: step) {
            for x in stride(from: step / 2, to: max(grid.width, step / 2 + 1), by: step) {
                let place = (min(x, grid.width - 1), min(y, grid.height - 1))
                seeds.append((picture.labs[place.1 * grid.width + place.0], Float(place.0), Float(place.1)))
            }
        }
        var labels = [Int](repeating: 0, count: grid.count)
        for _ in 0 ..< Self.rounds {
            var nearest = [Float](repeating: .infinity, count: grid.count)
            for (label, seed) in seeds.enumerated() {
                let left = max(0, Int(seed.x) - step), right = min(grid.width - 1, Int(seed.x) + step)
                for y in max(0, Int(seed.y) - step) ... min(grid.height - 1, Int(seed.y) + step) {
                    for x in left ... right {
                        let index = y * grid.width + x, color = picture.labs[index] - seed.color, dx = (Float(x) - seed.x) * weight, dy = (Float(y) - seed.y) * weight
                        let distance = color.dot(color) + dx * dx + dy * dy
                        if distance < nearest[index] { (nearest[index], labels[index]) = (distance, label) }
                    }
                }
            }
            var sums = [(color: SIMD3<Float>, x: Float, y: Float, count: Float)](repeating: (.zero, 0, 0, 0), count: seeds.count)
            for (index, label) in labels.enumerated() {
                sums[label].color += picture.labs[index]
                sums[label].x += Float(index % grid.width)
                sums[label].y += Float(index / grid.width)
                sums[label].count += 1
            }
            for (label, sum) in sums.enumerated() where sum.count > 0 { seeds[label] = (sum.color / sum.count, sum.x / sum.count, sum.y / sum.count) }
        }
        return labels
    }

    private func merged(_ clusters: [Int], smallest: Int) -> [Int] {
        let (regions, members) = grid.regions(of: clusters, diagonal: false)
        var owners = Array(members.indices)
        func owner(_ region: Int) -> Int {
            var region = region
            while owners[region] != region { region = owners[region] }
            return region
        }
        for (region, places) in members.enumerated() where places.count < smallest {
            let other = places.lazy.compactMap { place in (0 ..< SubjectGrid.steps.count).lazy.compactMap { grid.neighbor(place, $0) }.map { owner(regions[$0]) }.first { $0 != region } }.first
            if let other { owners[region] = other }
        }
        var names: [Int: Int] = [:]
        return regions.map { region in
            let owner = owner(region), name = names[owner] ?? names.count
            names[owner] = name
            return name
        }
    }
}

struct SubjectSaliency {
    private static let backgroundWeight: Float = 1.5
    private static let reach: Float = 0.25
    private static let (middleShare, middleReach): (Float, Float) = (0.8, 0.3)
    private static let (pointShare, pointReach): (Float, Float) = (0.7, 0.22)
    private static let rounds = 120

    let patches: SubjectPatches
    let values: [Float]
    private let distances: [[Float]]
    private let spread: Float

    init?(_ patches: SubjectPatches, clear: [Bool], at pixel: Int?, isCancelled: () -> Bool) {
        self.patches = patches
        let side = patches.grid.width, point = pixel.map { patches.labels[$0] }
        let place = pixel.map { SIMD2(Float($0 % side), Float($0 / side)) / Float(max(side, patches.grid.height)) }
        let count = patches.count, colors = (0 ..< count).map { a in (0 ..< count).map { patches.colors[a].distance(to: patches.colors[$0]) } }
        let nearest = (0 ..< count).map { a in patches.neighbors[a].map { colors[a][$0] }.min() ?? 0 }
        let slack = nearest.reduce(0, +) / Float(max(1, count))
        let spread = min(10, max(5, slack * 2.5))
        let edges = patches.isEdge.indices.filter { patches.isEdge[$0] }
        var distances: [[Float]] = []
        for start in 0 ..< count {
            if isCancelled() { return nil }
            distances.append(Self.paths(from: start, patches, colors, slack, edges))
        }
        (self.distances, self.spread) = (distances, spread)
        var hidden = [Int](repeating: 0, count: count)
        for (index, label) in patches.labels.enumerated() where clear[index] { hidden[label] += 1 }
        let background = (0 ..< count).map { [distances] a -> Float in
            if hidden[a] * 2 > patches.sizes[a] { return 1 }
            var area: Float = 0, border: Float = 0
            for b in 0 ..< count {
                let near = Self.falloff(distances[a][b], spread)
                area += near
                if patches.isEdge[b] { border += near }
            }
            let contact = border / area.squareRoot()
            return 1 - exp(-contact * contact / 2)
        }
        var contrast = (0 ..< count).map { a in
            (0 ..< count).reduce(Float(0)) { sum, b in
                let step = patches.centers[a] - patches.centers[b]
                return sum + colors[a][b] * exp(-(step * step).sum() / (2 * Self.reach * Self.reach)) * background[b]
            }
        }
        if let point {
            for a in 0 ..< count { contrast[a] *= 0.35 + 0.65 * Self.falloff(distances[point][a], spread * 2) }
        }
        let middle = place ?? SIMD2(Float(patches.grid.width), Float(patches.grid.height)) / Float(2 * max(patches.grid.width, patches.grid.height))
        let (share, reach) = place == nil ? (Self.middleShare, Self.middleReach) : (Self.pointShare, Self.pointReach)
        for a in 0 ..< count {
            let step = patches.centers[a] - middle
            contrast[a] *= 1 - share + share * exp(-(step * step).sum() / (2 * reach * reach))
        }
        let low = contrast.min() ?? 0, range = max((contrast.max() ?? 0) - low, 1e-6)
        contrast = contrast.map { ($0 - low) / range }
        let threshold = Self.threshold(contrast)
        let foreground = (0 ..< count).map { hidden[$0] * 2 > patches.sizes[$0] || contrast[$0] < threshold ? 0 : contrast[$0] }
        values = Self.solved(patches, colors, background, foreground, spread)
    }

    func near(_ patch: Int) -> [Float] { distances[patch].map { Self.falloff($0, spread * 1.5) } }

    private static func falloff(_ distance: Float, _ spread: Float) -> Float { exp(-distance * distance / (2 * spread * spread)) }

    private static func paths(from start: Int, _ patches: SubjectPatches, _ colors: [[Float]], _ slack: Float, _ edges: [Int]) -> [Float] {
        var distances = [Float](repeating: .infinity, count: patches.count), queue = SubjectQueue()
        distances[start] = 0
        queue.push(start, 0)
        while let (current, distance) = queue.pop() {
            guard distance <= distances[current] else { continue }
            func relax(_ other: Int) {
                let next = distance + max(0, colors[current][other] - slack)
                guard next < distances[other] else { return }
                distances[other] = next
                queue.push(other, next)
            }
            patches.neighbors[current].forEach(relax)
            if patches.isEdge[current] { edges.forEach(relax) }
        }
        return distances
    }

    static func threshold(_ values: [Float]) -> Float {
        var counts = [Float](repeating: 0, count: 64)
        for value in values { counts[min(63, max(0, Int(value * 63)))] += 1 }
        let total = Float(values.count), sum = counts.enumerated().reduce(Float(0)) { $0 + Float($1.offset) * $1.element }
        var below: Float = 0, belowSum: Float = 0, best: (Float, Int) = (0, 0)
        for level in counts.indices {
            below += counts[level]
            belowSum += Float(level) * counts[level]
            guard below > 0, below < total else { continue }
            let step = belowSum / below - (sum - belowSum) / (total - below), score = below * (total - below) * step * step
            if score > best.0 { best = (score, level) }
        }
        return (Float(best.1) + 0.5) / 63
    }

    private static func solved(_ patches: SubjectPatches, _ colors: [[Float]], _ background: [Float], _ foreground: [Float], _ spread: Float) -> [Float] {
        let links = patches.neighbors.indices.map { a -> [(Int, Float)] in
            var reach = Set(patches.neighbors[a])
            for near in patches.neighbors[a] { reach.formUnion(patches.neighbors[near]) }
            if patches.isEdge[a] { reach.formUnion(patches.isEdge.indices.filter { patches.isEdge[$0] }) }
            reach.remove(a)
            return reach.sorted().map { ($0, falloff(colors[a][$0], spread) + 0.1) }
        }
        var values = foreground
        for _ in 0 ..< rounds {
            for a in values.indices {
                var top = foreground[a], bottom = foreground[a] + background[a] * backgroundWeight
                for (b, weight) in links[a] {
                    top += weight * values[b]
                    bottom += weight
                }
                if bottom > 0 { values[a] = top / bottom }
            }
        }
        let low = values.min() ?? 0, range = max((values.max() ?? 0) - low, 1e-6)
        return values.map { ($0 - low) / range }
    }
}

private struct SubjectQueue {
    private var items: [(value: Int, order: Float)] = []

    mutating func push(_ value: Int, _ order: Float) {
        items.append((value, order))
        var index = items.count - 1
        while index > 0, items[index].order < items[(index - 1) / 2].order {
            items.swapAt(index, (index - 1) / 2)
            index = (index - 1) / 2
        }
    }

    mutating func pop() -> (Int, Float)? {
        guard let first = items.first, let last = items.popLast() else { return nil }
        guard !items.isEmpty else { return first }
        items[0] = last
        var index = 0
        while true {
            var least = index
            for child in [index * 2 + 1, index * 2 + 2] where child < items.count && items[child].order < items[least].order { least = child }
            guard least != index else { return first }
            items.swapAt(index, least)
            index = least
        }
    }
}
