import DocumentRecords
import Foundation

public final class PortableSubjectReader: DocumentSubjectReader {
    private static let smallestShare = 0.004
    private static let smallestPart = 0.12
    private static let largestShare = 0.9
    private static let (largestContact, largestContactAtPoint) = (0.6, 0.1)
    private static let leastContrast: Float = 7
    private static let toneStep: Float = 8
    private static let patches = [180, 280, 420]
    private static let (leastConfidence, leastConfidenceAtPoint): (Float, Float) = (0.95, 0.6)

    private let pixels: [UInt8]
    private let (width, height, bytesPerRow): (Int, Int, Int)
    private let isBGRA: Bool
    private let point: CGPoint?
    private let lock = NSLock()
    private var isStopped = false
    private var found: (picture: SubjectPicture, labels: [Int])?

    public init?(_ data: Data, width: Int, height: Int, bytesPerRow: Int, isBGRA: Bool, point: CGPoint?) {
        guard DocumentLimits.validPixels(width: width, height: height, bytesPerRow: bytesPerRow), data.count >= bytesPerRow * height else { return nil }
        pixels = [UInt8](data)
        (self.width, self.height, self.bytesPerRow, self.isBGRA) = (width, height, bytesPerRow, isBGRA)
        self.point = point.flatMap { (0 ... 1).contains($0.x) && (0 ... 1).contains($0.y) ? $0 : nil }
    }

    public func cancel() { lock.withLock { isStopped = true } }

    private func isCancelled() -> Bool { lock.withLock { isStopped } }

    private func check() throws { if isCancelled() { throw CancellationError() } }

    public func read() throws -> Mask? {
        let picture = SubjectPicture(pixels, width: width, height: height, bytesPerRow: bytesPerRow, isBGRA: isBGRA), grid = picture.grid
        guard grid.width >= 16, grid.height >= 16 else { return nil }
        try check()
        let place = point.map { min(grid.height - 1, Int((1 - $0.y) * CGFloat(grid.height))) * grid.width + min(grid.width - 1, Int($0.x * CGFloat(grid.width))) }
        var labels = try objects(picture, at: nil)
        if let place, labels[place] == 0 {
            let nearby = try objects(picture, at: place)
            if nearby[place] > 0 {
                let label = (labels.max() ?? 0) + 1
                for index in labels.indices where nearby[index] == nearby[place] { labels[index] = label }
            }
        }
        let instances = IndexSet(labels.filter { $0 > 0 })
        guard !instances.isEmpty else { return nil }
        found = (picture, labels)
        return (instances, grid.width, grid.height, { labels[$1 * grid.width + $0] })
    }

    private func objects(_ picture: SubjectPicture, at place: Int?) throws -> [Int] {
        let grid = picture.grid
        var hint = [Float](repeating: 0, count: grid.count), near = hint
        for wanted in Self.patches {
            try check()
            let patches = SubjectPatches(picture, wanted: wanted)
            guard patches.count >= 8 else { return [Int](repeating: 0, count: grid.count) }
            guard let saliency = SubjectSaliency(patches, clear: picture.isClear, at: place, isCancelled: isCancelled) else { throw CancellationError() }
            let under = place.map { saliency.near(patches.labels[$0]) }
            for (index, label) in patches.labels.enumerated() {
                hint[index] += saliency.values[label] / Float(Self.patches.count)
                near[index] += (under?[label] ?? 0) / Float(Self.patches.count)
            }
        }
        for hint in place == nil ? [hint] : [hint, near] {
            try check()
            let labels = try regions(picture, hint, contact: place == nil ? Self.largestContact : Self.largestContactAtPoint)
            if place.map({ labels[$0] > 0 }) ?? labels.contains(where: { $0 > 0 }), confidence(picture, labels, hint) >= (place == nil ? Self.leastConfidence : Self.leastConfidenceAtPoint) { return labels }
        }
        return [Int](repeating: 0, count: grid.count)
    }

    private func confidence(_ picture: SubjectPicture, _ labels: [Int], _ hint: [Float]) -> Float {
        let threshold = SubjectSaliency.threshold(hint), inside = labels.indices.filter { labels[$0] > 0 }.map { picture.labs[$0] }
        let outside = labels.indices.filter { labels[$0] == 0 && !picture.isClear[$0] }.map { picture.labs[$0] }
        var both: Float = 0, either: Float = 0
        for (label, value) in zip(labels, hint) where label > 0 || value > threshold {
            either += 1
            if label > 0, value > threshold { both += 1 }
        }
        guard let front = SubjectColors(inside), let behind = SubjectColors(outside) else { return both / max(1, either) + 1 }
        let difference = inside.reduce(Float(0)) { $0 + min(6, max(-6, behind.cost($1) - front.cost($1))) } / Float(inside.count)
        return both / max(1, either) + difference / 8
    }

    private func regions(_ picture: SubjectPicture, _ hint: [Float], contact largestContact: Double) throws -> [Int] {
        let grid = picture.grid, smooth = grid.smoothed(hint, radius: 2)
        guard let cut = SubjectCut.mask(picture, hint: smooth, isCancelled: isCancelled) else { throw CancellationError() }
        let mask = filled(grid.closed(cut, radius: max(1, max(grid.width, grid.height) / 100)), picture)
        let (regions, members) = grid.regions(of: mask.map { $0 ? 1 : 0 })
        var kept: [[Int]] = []
        for (region, places) in members.enumerated() where mask[places[0]] {
            let share = Double(places.count) / Double(grid.count), contact = Double(places.filter(grid.isEdge).count) / Double(2 * (grid.width + grid.height))
            guard share >= Self.smallestShare, share <= Self.largestShare, contact <= largestContact,
                  picture.contrast(around: places, isInside: { regions[$0] == region }) >= Self.leastContrast else { continue }
            kept.append(places)
        }
        let largest = kept.map(\.count).max() ?? 0
        var labels = [Int](repeating: 0, count: grid.count)
        for (label, places) in kept.filter({ Double($0.count) >= Double(largest) * Self.smallestPart }).enumerated() {
            for index in places { labels[index] = label + 1 }
        }
        return labels
    }

    private func filled(_ mask: [Bool], _ picture: SubjectPicture) -> [Bool] {
        let grid = picture.grid, holes = grid.regions(of: mask.map { $0 ? 1 : 0 }).members.filter { !mask[$0[0]] }
        var result = mask, tones = [Int](repeating: 0, count: 1 << 15), total = 0
        func tone(_ index: Int) -> Int {
            let step = (picture.labs[index] / Self.toneStep).rounded(.down) + 16
            return (Int(step.x) & 31) << 10 | (Int(step.y) & 31) << 5 | Int(step.z) & 31
        }
        for places in holes where places.contains(where: grid.isEdge) {
            for index in places { tones[tone(index)] += 1 }
            total += places.count
        }
        for places in holes where !places.contains(where: grid.isEdge) {
            let like = places.filter { tones[tone($0)] * 300 > total }.count
            if places.count * 1500 < grid.count || like * 2 < places.count { for index in places { result[index] = true } }
        }
        return result
    }

    public func pixels(of instances: IndexSet) throws -> Pixels? {
        guard let (picture, labels) = found else { return nil }
        let matte = SubjectMatte(picture, mask: labels.map { $0 > 0 && instances.contains($0) })
        try check()
        return (width, height, width * 4, { [self] in matte.bgra(pixels, width: width, height: height, bytesPerRow: bytesPerRow, isBGRA: isBGRA, isCancelled: isCancelled) })
    }
}
