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
        let labels = labels, labs = picture.labs, open = grid.openDirections(), offsets = grid.offsets
        var links = [Bool](repeating: false, count: count * count)
        for index in 0 ..< grid.count {
            let label = labels[index], directions = open[index]
            colors[label] += labs[index]
            centers[label] += SIMD2(Float(index % grid.width), Float(index / grid.width))
            sizes[label] += 1
            if directions != 255 { isEdge[label] = true }
            for direction in 0 ..< 4 where directions >> UInt8(direction) & 1 == 1 {
                let other = labels[index + offsets[direction]]
                guard other != label else { continue }
                links[label * count + other] = true
                links[other * count + label] = true
            }
        }
        for label in 0 ..< count {
            colors[label] /= Float(sizes[label])
            centers[label] /= Float(sizes[label]) * side
        }
        neighbors = (0 ..< count).map { label in (0 ..< count).filter { links[label * count + $0] } }
    }

    private func clustered(_ picture: SubjectPicture, _ wanted: Int) -> [Int] {
        let step = max(2, Int((Double(grid.count) / Double(wanted)).squareRoot())), weight = Self.compactness / Float(step)
        let labs = picture.labs, width = grid.width
        var seeds: [(color: SIMD3<Float>, x: Float, y: Float)] = []
        for y in stride(from: step / 2, to: max(grid.height, step / 2 + 1), by: step) {
            for x in stride(from: step / 2, to: max(grid.width, step / 2 + 1), by: step) {
                let place = (min(x, grid.width - 1), min(y, grid.height - 1))
                seeds.append((picture.labs[place.1 * grid.width + place.0], Float(place.0), Float(place.1)))
            }
        }
        let blocks = (width + 7) / 8, points = SubjectPoints(picture.labs, width: width, height: grid.height)
        var owners = [SIMD8<Int32>](repeating: .zero, count: blocks * grid.height), labels = [Int](repeating: 0, count: grid.count)
        for _ in 0 ..< Self.rounds {
            var nearest = [SIMD8<Float>](repeating: SIMD8(repeating: .infinity), count: owners.count), across = [SIMD8<Float>](repeating: .zero, count: blocks)
            for (label, seed) in seeds.enumerated() {
                let left = max(0, Int(seed.x) - step), right = min(width - 1, Int(seed.x) + step), owner = SIMD8(repeating: Int32(truncatingIfNeeded: label))
                for block in left / 8 ... right / 8 {
                    for lane in 0 ..< 8 {
                        let x = block * 8 + lane, dx = (Float(x) - seed.x) * weight
                        across[block][lane] = x < left || x > right ? .infinity : dx * dx
                    }
                }
                for y in max(0, Int(seed.y) - step) ... min(grid.height - 1, Int(seed.y) + step) {
                    let dy = (Float(y) - seed.y) * weight, down = SIMD8(repeating: dy * dy)
                    for block in left / 8 ... right / 8 {
                        let index = y &* blocks &+ block, distance = points.squaredDistances(index, to: seed.color) + across[block] + down, isNearer = distance .< nearest[index]
                        nearest[index].replace(with: distance, where: isNearer)
                        owners[index].replace(with: owner, where: isNearer)
                    }
                }
            }
            var sums = [(color: SIMD3<Float>, x: Float, y: Float, count: Float)](repeating: (.zero, 0, 0, 0), count: seeds.count)
            for y in 0 ..< grid.height {
                for x in 0 ..< width {
                    let index = y &* width &+ x, label = Int(owners[y &* blocks &+ x >> 3][x & 7])
                    labels[index] = label
                    sums[label].color += labs[index]
                    sums[label].x += Float(x)
                    sums[label].y += Float(y)
                    sums[label].count += 1
                }
            }
            for (label, sum) in sums.enumerated() where sum.count > 0 { seeds[label] = (sum.color / sum.count, sum.x / sum.count, sum.y / sum.count) }
        }
        return labels
    }

    private func merged(_ clusters: [Int], smallest: Int) -> [Int] {
        let (regions, members) = grid.regions(of: clusters)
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
        let last = owners.indices.map(owner)
        var names = [Int](repeating: -1, count: owners.count), count = 0
        return regions.map { region in
            let owner = last[region]
            if names[owner] < 0 {
                names[owner] = count
                count += 1
            }
            return names[owner]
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
        let links = SubjectLinks(patches, colors, slack, edges)
        var distances: [[Float]] = []
        for start in 0 ..< count {
            if isCancelled() { return nil }
            distances.append(links.paths(from: start))
        }
        (self.distances, self.spread) = (distances, spread)
        var hidden = [Int](repeating: 0, count: count)
        for (index, label) in patches.labels.enumerated() where clear[index] { hidden[label] += 1 }
        let background = (0 ..< count).map { [distances] a -> Float in
            if hidden[a] * 2 > patches.sizes[a] { return 1 }
            var area: Float = 0, border: Float = 0
            let reach = distances[a]
            for b in 0 ..< count {
                let near = Self.falloff(reach[b], spread)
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

private struct SubjectLinks {
    private var starts = [0]
    private var targets: [Int] = []
    private var lengths: [Float] = []

    init(_ patches: SubjectPatches, _ colors: [[Float]], _ slack: Float, _ edges: [Int]) {
        for patch in 0 ..< patches.count {
            for other in patches.neighbors[patch] + (patches.isEdge[patch] ? edges : []) {
                targets.append(other)
                lengths.append(max(0, colors[patch][other] - slack))
            }
            starts.append(targets.count)
        }
    }

    func paths(from start: Int) -> [Float] {
        let targets = targets, lengths = lengths
        var distances = [Float](repeating: .infinity, count: starts.count - 1), queue = SubjectQueue()
        distances[start] = 0
        queue.push(start, 0)
        while let (current, distance) = queue.pop() {
            guard distance <= distances[current] else { continue }
            for index in starts[current] ..< starts[current + 1] {
                let other = targets[index], next = distance + lengths[index]
                guard next < distances[other] else { continue }
                distances[other] = next
                queue.push(other, next)
            }
        }
        return distances
    }
}

private struct SubjectQueue {
    private var items: [UInt64] = []

    mutating func push(_ value: Int, _ order: Float) {
        let item = UInt64(order.bitPattern) << 32 | UInt64(value)
        var index = items.count
        items.append(item)
        while index > 0, item < items[(index - 1) / 2] {
            items[index] = items[(index - 1) / 2]
            index = (index - 1) / 2
        }
        items[index] = item
    }

    mutating func pop() -> (Int, Float)? {
        guard let first = items.first, let last = items.popLast() else { return nil }
        let count = items.count
        var index = 0
        while index * 2 + 1 < count {
            var child = index * 2 + 1
            if child + 1 < count, items[child + 1] < items[child] { child += 1 }
            guard items[child] < last else { break }
            items[index] = items[child]
            index = child
        }
        if count > 0 { items[index] = last }
        return (Int(first & 0xFFFF_FFFF), Float(bitPattern: UInt32(first >> 32)))
    }
}
