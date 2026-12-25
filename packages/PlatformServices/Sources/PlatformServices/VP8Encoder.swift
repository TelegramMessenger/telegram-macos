import Foundation

struct VP8Encoder {
    fileprivate struct Segment {
        var contrast = 0
        var smoothness = 0
        var step = 0
        var filter = 0
        var strongestEdge = 0
        var luma = VP8Quantizer(.luma, first: 4, others: 4)
        var averages = VP8Quantizer(.lumaAverages, first: 8, others: 8)
        var chroma = VP8Quantizer(.chroma, first: 4, others: 4)
        var textureWeight = 1
        var wholeRate = 1
        var smallRate = 1
        var chromaRate = 1
        var modeRate = 1
        var visibleDistortion = 0
    }

    fileprivate struct Macroblock {
        var segment = 0
        var activity = 0
        var isWhole = true
        var chromaMode = 0
    }

    fileprivate struct Cost {
        var distortion = 0
        var texture = 0
        var header = 0
        var rate = 0
        var score = 0

        @inline(__always) mutating func rank(_ weight: Int) {
            score = (rate + header) * weight + 256 * (distortion + texture)
        }

        static func += (total: inout Cost, part: Cost) {
            total.distortion += part.distortion
            total.texture += part.texture
            total.header += part.header
            total.rate += part.rate
            total.score += part.score
        }
    }

    fileprivate struct Luma {
        var cost = Cost()
        var mode = 0
        var averages = VP8Levels.zero
        var levels = [VP8Levels](repeating: .zero, count: 16)
        var blocks = [VP8Block](repeating: VP8Block(repeating: 0), count: 16)
        var modes = [UInt8](repeating: 0, count: 16)
    }

    fileprivate struct Chroma {
        var cost = Cost()
        var mode = 0
        var levels = [VP8Levels](repeating: .zero, count: 8)
        var blocks = [VP8Block](repeating: VP8Block(repeating: 0), count: 8)
        var errors = [(Int32, Int32, Int32)](repeating: (0, 0, 0), count: 2)
    }

    private typealias Row = VP8Block.Row

    private static let segmentCount = 4
    private static let wholeModeCosts = [663, 919, 872, 919]
    private static let chromaModeCosts = [302, 984, 439, 642]
    private static let largestHeader = (1 << 19 - 2048) << 11

    private let planes: WebPPlanes
    private let columns: Int
    private let rows: Int
    private let quality: Double
    private let blockModeCosts = WebPTables.blockModeCosts

    private var segments = [Segment](repeating: Segment(), count: Self.segmentCount)
    private var usedSegments = Self.segmentCount
    private var segmentProbabilities: [UInt8] = [255, 255, 255]
    private var hasSegmentMap = true
    private var chromaActivity = 0
    private var chromaSteps = (first: 0, others: 0)
    private var filterLevel = 0
    private var largestSmallHeader = 256 * 16 * 16
    private var macroblocks: [Macroblock]
    private var modes: [UInt8]
    private var coefficients = VP8Coefficients()

    private var column = 0
    private var row = 0
    private var sourceLuma = [VP8Block](repeating: VP8Block(repeating: 0), count: 16)
    private var sourceTextures = [Int](repeating: 0, count: 16)
    private var sourceChroma = [VP8Block](repeating: VP8Block(repeating: 0), count: 8)
    private var lumaAbove: [Row]
    private var chromaAbove: [[Row]]
    private var lumaBefore = [Row](repeating: Row(repeating: 129), count: 4)
    private var chromaBefore = [[Row]](repeating: [Row](repeating: Row(repeating: 129), count: 2), count: 2)
    private var corners: SIMD3<Int32> = .zero
    private var usedAbove: [VP8Coefficients.Context]
    private var usedBefore = VP8Coefficients.Context.zero
    private var errorsAbove: [SIMD4<Int32>]
    private var errorsBefore = SIMD4<Int32>.zero

    init(planes: WebPPlanes, quality: Float) {
        (self.planes, self.quality) = (planes, Double(quality) / 100)
        columns = (planes.width + 15) / 16
        rows = (planes.height + 15) / 16
        macroblocks = [Macroblock](repeating: Macroblock(), count: columns * rows)
        modes = [UInt8](repeating: 0, count: (columns * 4 + 1) * (rows * 4 + 1))
        lumaAbove = [Row](repeating: Row(repeating: 127), count: columns * 4)
        chromaAbove = [[Row]](repeating: [Row](repeating: Row(repeating: 127), count: columns * 2), count: 2)
        usedAbove = [VP8Coefficients.Context](repeating: .zero, count: columns)
        errorsAbove = [SIMD4<Int32>](repeating: .zero, count: columns)
    }

    mutating func encode() -> [UInt8]? {
        analyze()
        while true {
            let header = encodeMacroblocks()
            guard header > Self.largestHeader, largestSmallHeader > 0 else { break }
            largestSmallHeader >>= 1
        }
        coefficients.adaptProbabilities()
        let tokens = coefficients.encodedTokens()
        strengthenFilter()
        let header = encodedHeader()
        guard header.count < 1 << 19 else { return nil }
        let bits = 1 << 4 | header.count << 5
        let sizes = [bits, bits >> 8, bits >> 16, 0x9D, 0x01, 0x2A, planes.width, planes.width >> 8, planes.height, planes.height >> 8]
        return sizes.map { UInt8(truncatingIfNeeded: $0) } + header + tokens
    }

    @inline(__always) private static func pixels(_ pixels: [UInt8], _ start: Int) -> Row {
        Row(truncatingIfNeeded: SIMD4<UInt8>(pixels[start], pixels[start + 1], pixels[start + 2], pixels[start + 3]))
    }

    private mutating func load() {
        func blocks(_ pixels: [UInt8], _ width: Int, _ height: Int, _ side: Int) -> [VP8Block] {
            (0 ..< side * side).map { index in
                let left = (column * side + index % side) * 4, top = (row * side + index / side) * 4
                if left + 4 <= width, top + 4 <= height {
                    let start = top * width + left
                    return VP8Block(Self.pixels(pixels, start), Self.pixels(pixels, start + width), Self.pixels(pixels, start + 2 * width), Self.pixels(pixels, start + 3 * width))
                }
                return VP8Block { x, y in Int32(pixels[min(top + y, height - 1) * width + min(left + x, width - 1)]) }
            }
        }
        let chromaHeight = (planes.height + 1) / 2
        sourceLuma = blocks(planes.luma, planes.width, planes.height, 4)
        sourceChroma = blocks(planes.blue, planes.chromaWidth, chromaHeight, 2) + blocks(planes.red, planes.chromaWidth, chromaHeight, 2)
    }
}

private extension VP8Encoder {
    mutating func analyze() {
        var histogram = [Int](repeating: 0, count: 256)
        for index in macroblocks.indices {
            (column, row) = (index % columns, index / columns)
            load()
            let luma = busiest(sourceLuma, [sourceEdges(planes.luma, planes.width, planes.height, 4)])
            let chromaHeight = (planes.height + 1) / 2
            let chroma = busiest(sourceChroma, [sourceEdges(planes.blue, planes.chromaWidth, chromaHeight, 2), sourceEdges(planes.red, planes.chromaWidth, chromaHeight, 2)])
            let activity = max(0, min(255, 255 - (3 * luma + chroma + 2) >> 2))
            macroblocks[index].activity = activity
            histogram[activity] += 1
            chromaActivity += chroma
        }
        chromaActivity /= macroblocks.count
        assignSegments(histogram)
    }

    func sourceEdges(_ pixels: [UInt8], _ width: Int, _ height: Int, _ side: Int) -> VP8Edges {
        let left = column * side * 4, top = row * side * 4
        func pixel(_ x: Int, _ y: Int) -> Int32 { Int32(pixels[max(0, min(y, height - 1)) * width + max(0, min(x, width - 1))]) }
        let above = (0 ..< side).map { block in Row(pixel(left + block * 4, top - 1), pixel(left + block * 4 + 1, top - 1), pixel(left + block * 4 + 2, top - 1), pixel(left + block * 4 + 3, top - 1)) }
        let before = (0 ..< side).map { block in Row(pixel(left - 1, top + block * 4), pixel(left - 1, top + block * 4 + 1), pixel(left - 1, top + block * 4 + 2), pixel(left - 1, top + block * 4 + 3)) }
        return VP8Edges(top: above, left: before, corner: pixel(left - 1, top - 1), hasTop: row > 0, hasLeft: column > 0)
    }

    func busiest(_ source: [VP8Block], _ edges: [VP8Edges]) -> Int {
        let side = edges[0].top.count
        var busiest = 0
        for mode in 0 ... 1 {
            var counts = [Int](repeating: 0, count: 32)
            for (plane, edges) in edges.enumerated() {
                let average = edges.average
                for index in 0 ..< side * side {
                    let prediction = edges.prediction(mode, average: average, column: index % side, row: index / side)
                    let details = source[plane * side * side + index].residual(from: prediction)
                    Self.count(details.first, in: &counts)
                    Self.count(details.second, in: &counts)
                    Self.count(details.third, in: &counts)
                    Self.count(details.fourth, in: &counts)
                }
            }
            let most = counts.max() ?? 0
            if most > 1 { busiest = max(busiest, 510 * (counts.lastIndex { $0 > 0 } ?? 1) / most) }
        }
        return busiest
    }

    @inline(__always) private static func count(_ row: Row, in counts: inout [Int]) {
        let details = VP8Block.magnitude(row) &>> 3, rest = 31 &- details, places = details &+ (rest & (rest &>> 31))
        counts[Int(places.x)] += 1
        counts[Int(places.y)] += 1
        counts[Int(places.z)] += 1
        counts[Int(places.w)] += 1
    }

    mutating func assignSegments(_ histogram: [Int]) {
        let count = Self.segmentCount
        let lowest = histogram.firstIndex { $0 > 0 } ?? 0, highest = histogram.lastIndex { $0 > 0 } ?? 0
        var centers = (0 ..< count).map { lowest + (2 * $0 + 1) * (highest - lowest) / (2 * count) }
        var owners = [Int](repeating: 0, count: 256), average = 0
        for _ in 0 ..< 6 {
            var weights = [Int](repeating: 0, count: count), sums = weights, owner = 0
            for activity in lowest ... highest where histogram[activity] > 0 {
                while owner + 1 < count, abs(activity - centers[owner + 1]) < abs(activity - centers[owner]) { owner += 1 }
                owners[activity] = owner
                sums[owner] += activity * histogram[activity]
                weights[owner] += histogram[activity]
            }
            var moved = 0, total = 0
            average = 0
            for segment in 0 ..< count where weights[segment] > 0 {
                let center = (sums[segment] + weights[segment] / 2) / weights[segment]
                moved += abs(centers[segment] - center)
                centers[segment] = center
                average += center * weights[segment]
                total += weights[segment]
            }
            average = (average + total / 2) / total
            if moved < 5 { break }
        }
        for index in macroblocks.indices { macroblocks[index].segment = owners[macroblocks[index].activity] }
        let least = centers.min() ?? 0, range = max(1, (centers.max() ?? 0) - least)
        for segment in 0 ..< count {
            segments[segment].contrast = max(-127, min(127, 255 * (centers[segment] - average) / range))
            segments[segment].smoothness = max(0, min(255, 255 * (centers[segment] - least) / range))
        }
    }

    mutating func setUpSegments() {
        let compression = pow(quality < 0.75 ? quality * (2.0 / 3) : 2 * quality - 1, 1 / 3.0)
        for index in 0 ..< usedSegments {
            let exponent = 1 - 0.9 * 50 / 100 / 128 * Double(segments[index].contrast)
            segments[index].step = max(0, min(127, Int(127 * (1 - pow(compression, exponent)))))
        }
        for index in usedSegments ..< Self.segmentCount { segments[index].step = segments[0].step }
        chromaSteps = (-2, max(-4, min(6, (chromaActivity - 64) * 10 / 70 * 50 / 100)))
        for index in segments.indices {
            let strength = min(63, Int(WebPTables.acSteps[segments[index].step]) >> 2) * 300 / (256 + segments[index].smoothness)
            segments[index].filter = strength < 2 ? 0 : min(63, strength)
        }
        filterLevel = segments[0].filter
        if usedSegments > 1 { mergeSegments() }
        for index in 0 ..< usedSegments { setUpQuantizers(&segments[index]) }
    }

    mutating func mergeSegments() {
        var owners = Array(0 ..< Self.segmentCount), kept = 1
        for index in 1 ..< usedSegments {
            if let twin = (0 ..< kept).first(where: { segments[$0].step == segments[index].step && segments[$0].filter == segments[index].filter }) {
                owners[index] = twin
            } else {
                owners[index] = kept
                segments[kept] = segments[index]
                kept += 1
            }
        }
        guard kept < usedSegments else { return }
        for index in macroblocks.indices { macroblocks[index].segment = owners[macroblocks[index].segment] }
        for index in kept ..< usedSegments { segments[index] = segments[kept - 1] }
        usedSegments = kept
    }

    func setUpQuantizers(_ segment: inout Segment) {
        func ac(_ step: Int) -> Int { Int(WebPTables.acSteps[max(0, min(127, step))]) }
        func dc(_ step: Int, limit: Int = 127) -> Int { Int(WebPTables.dcSteps[max(0, min(limit, step))]) }
        segment.luma = VP8Quantizer(.luma, first: dc(segment.step), others: ac(segment.step))
        segment.averages = VP8Quantizer(.lumaAverages, first: dc(segment.step) * 2, others: max(8, ac(segment.step) * 155 / 100))
        segment.chroma = VP8Quantizer(.chroma, first: dc(segment.step + chromaSteps.first, limit: 117), others: ac(segment.step + chromaSteps.others))
        let (small, whole, chroma) = (segment.luma.average, segment.averages.average, segment.chroma.average)
        segment.smallRate = max(1, (3 * small * small) >> 7)
        segment.wholeRate = 3 * whole * whole
        segment.chromaRate = max(1, (3 * chroma * chroma) >> 6)
        segment.modeRate = max(1, (small * small) >> 7)
        segment.textureWeight = max(1, (50 * small) >> 5)
        segment.visibleDistortion = 20 * Int(segment.luma.firstStep)
        segment.strongestEdge = 0
    }

    mutating func countSegments() -> Int {
        var counts = [Int](repeating: 0, count: Self.segmentCount)
        for macroblock in macroblocks { counts[macroblock.segment] += 1 }
        hasSegmentMap = false
        guard usedSegments > 1 else { return 0 }
        func probability(_ zeros: Int, _ ones: Int) -> UInt8 { zeros + ones == 0 ? 255 : UInt8((255 * zeros + (zeros + ones) / 2) / (zeros + ones)) }
        segmentProbabilities = [probability(counts[0] + counts[1], counts[2] + counts[3]), probability(counts[0], counts[1]), probability(counts[2], counts[3])]
        hasSegmentMap = segmentProbabilities.contains { $0 != 255 }
        if !hasSegmentMap {
            for index in macroblocks.indices { macroblocks[index].segment = 0 }
        }
        func cost(_ bit: Bool, _ probability: UInt8) -> Int { Int(WebPTables.entropyCosts[Int(bit ? 255 - probability : probability)]) }
        var total = 0
        for (segment, count) in counts.enumerated() {
            let half = cost(segment > 1, segmentProbabilities[0]), part = cost(segment & 1 == 1, segmentProbabilities[1 + segment / 2])
            total += count * (half + part)
        }
        return total
    }
}

private extension VP8Encoder {
    mutating func encodeMacroblocks() -> Int {
        setUpSegments()
        var header = countSegments()
        coefficients.adaptLevelCosts()
        coefficients.resetStatistics()
        for index in lumaAbove.indices { lumaAbove[index] = Row(repeating: 127) }
        for plane in 0 ... 1 { for index in chromaAbove[plane].indices { chromaAbove[plane][index] = Row(repeating: 127) } }
        for index in 0 ..< columns { (usedAbove[index], errorsAbove[index]) = (.zero, .zero) }
        let interval = max(96, macroblocks.count >> 3)
        var untilUpdate = interval
        var luma = Luma(), other = Luma(), small = Luma(), chroma = Chroma(), otherChroma = Chroma()
        for index in macroblocks.indices {
            (column, row) = (index % columns, index / columns)
            if column == 0 { startRow() }
            load()
            untilUpdate -= 1
            if untilUpdate < 0 {
                coefficients.adaptProbabilities()
                coefficients.adaptLevelCosts()
                untilUpdate = interval
            }
            pickWhole(&luma, &other)
            let isSmall = pickSmall(&small, against: luma.cost.score)
            if isSmall { swap(&luma, &small) }
            pickChroma(&chroma, &otherChroma)
            macroblocks[index].isWhole = !isSmall
            macroblocks[index].chromaMode = chroma.mode
            header += luma.cost.header + chroma.cost.header
            record(luma, chroma, isWhole: !isSmall)
            saveEdges(luma, chroma)
        }
        return header
    }

    mutating func startRow() {
        for index in 0 ..< 4 { lumaBefore[index] = Row(repeating: 129) }
        for plane in 0 ... 1 { for index in 0 ..< 2 { chromaBefore[plane][index] = Row(repeating: 129) } }
        corners = SIMD3(repeating: row > 0 ? 129 : 127)
        (usedBefore, errorsBefore) = (.zero, .zero)
    }

    mutating func saveEdges(_ luma: Luma, _ chroma: Chroma) {
        corners = SIMD3(lumaAbove[column * 4 + 3].w, chromaAbove[0][column * 2 + 1].w, chromaAbove[1][column * 2 + 1].w)
        func right(_ block: VP8Block) -> Row { Row(block.first.w, block.second.w, block.third.w, block.fourth.w) }
        for index in 0 ..< 4 {
            lumaBefore[index] = right(luma.blocks[index * 4 + 3])
            lumaAbove[column * 4 + index] = luma.blocks[12 + index].fourth
        }
        for plane in 0 ... 1 {
            for index in 0 ... 1 {
                chromaBefore[plane][index] = right(chroma.blocks[plane * 4 + index * 2 + 1])
                chromaAbove[plane][column * 2 + index] = chroma.blocks[plane * 4 + 2 + index].fourth
            }
        }
    }

    var lumaEdges: VP8Edges {
        VP8Edges(top: Array(lumaAbove[column * 4 ..< column * 4 + 4]), left: lumaBefore, corner: corners.x, hasTop: row > 0, hasLeft: column > 0)
    }

    mutating func pickWhole(_ best: inout Luma, _ trial: inout Luma) {
        let segment = segments[macroblocks[row * columns + column].segment], edges = lumaEdges, average = edges.average
        for index in 0 ..< 16 { sourceTextures[index] = sourceLuma[index].texture }
        let color = sourceLuma[0].first.x
        var isFlat = sourceLuma.allSatisfy { $0.squaredDistance(to: VP8Block(repeating: color)) == 0 }
        for mode in 0 ..< 4 {
            trial.mode = mode
            rebuildWhole(&trial, edges, average, segment)
            isFlat = isFlat && !trial.levels.contains { $0.hasValues }
            var distortion = 0, texture = 0
            for index in 0 ..< 16 { distortion += sourceLuma[index].squaredDistance(to: trial.blocks[index]) }
            trial.cost = Cost(distortion: isFlat ? distortion * 2 : distortion, header: Self.wholeModeCosts[mode])
            trial.cost.rank(segment.wholeRate)
            guard mode == 0 || trial.cost.score < best.cost.score else { continue }
            for index in 0 ..< 16 { texture += abs(trial.blocks[index].texture - sourceTextures[index]) >> 5 }
            texture = (segment.textureWeight * texture + 128) >> 8
            trial.cost.texture = isFlat ? texture * 2 : texture
            trial.cost.rate = rate(trial)
            trial.cost.rank(segment.wholeRate)
            if mode == 0 || trial.cost.score < best.cost.score { swap(&best, &trial) }
        }
        best.cost.rank(segment.modeRate)
        if !best.levels.contains(where: { $0.hasValues }), best.averages.hasValues, best.cost.distortion > segment.visibleDistortion {
            let edge = max(best.averages.values[1].magnitude, best.averages.values[2].magnitude, best.averages.values[4].magnitude)
            let index = macroblocks[row * columns + column].segment
            segments[index].strongestEdge = max(segments[index].strongestEdge, Int(edge))
        }
        for y in 0 ..< 4 { for x in 0 ..< 4 { setMode(UInt8(best.mode), x, y) } }
    }

    func rebuildWhole(_ luma: inout Luma, _ edges: VP8Edges, _ average: Int32, _ segment: Segment) {
        for index in 0 ..< 16 {
            luma.blocks[index] = sourceLuma[index].residual(from: edges.prediction(luma.mode, average: average, column: index % 4, row: index / 4))
        }
        let averages = segment.averages.quantize(VP8Block { x, y in luma.blocks[y * 4 + x].first.x }.averages)
        luma.averages = VP8Levels(averages.levels)
        let restored = averages.restored.fromAverages
        for index in 0 ..< 16 {
            var block = luma.blocks[index]
            block.first.x = 0
            var details = segment.luma.quantize(block)
            luma.levels[index] = VP8Levels(details.levels)
            let row = index < 4 ? restored.first : index < 8 ? restored.second : index < 12 ? restored.third : restored.fourth
            details.restored.first.x = row[index % 4]
            luma.blocks[index] = details.restored.reconstructed(over: edges.prediction(luma.mode, average: average, column: index % 4, row: index / 4))
        }
    }

    func rate(_ luma: Luma) -> Int {
        var above = usedAbove[column], before = usedBefore
        var rate = coefficients.cost(of: luma.averages, .lumaAverages, context: Int(above[8] + before[8]))
        for index in 0 ..< 16 {
            rate += coefficients.cost(of: luma.levels[index], .lumaDetails, from: 1, context: Int(above[index % 4] + before[index / 4]))
            let isUsed: UInt8 = luma.levels[index].hasValues ? 1 : 0
            (above[index % 4], before[index / 4]) = (isUsed, isUsed)
        }
        return rate
    }

    @inline(__always) func modeIndex(_ x: Int, _ y: Int) -> Int {
        (row * 4 + y + 1) * (columns * 4 + 1) + column * 4 + x + 1
    }

    mutating func setMode(_ mode: UInt8, _ x: Int, _ y: Int) { modes[modeIndex(x, y)] = mode }

    mutating func pickSmall(_ best: inout Luma, against limit: Int) -> Bool {
        guard largestSmallHeader > 0 else { return false }
        let segment = segments[macroblocks[row * columns + column].segment]
        var above = usedAbove[column], before = usedBefore, headers = 0
        best.cost = Cost(header: 211)
        best.cost.rank(segment.modeRate)
        best.averages = .zero
        let beyond = column < columns - 1 ? lumaAbove[column * 4 + 4] : Row(repeating: lumaAbove[column * 4 + 3].w)
        var edges = VP8SmallEdges(lumaEdges, beyond: beyond)
        for index in 0 ..< 16 {
            let (x, y) = (index % 4, index / 4)
            let modeAbove = y == 0 ? modes[modeIndex(x, -1)] : best.modes[index - 4]
            let modeBefore = x == 0 ? modes[modeIndex(-1, y)] : best.modes[index - 1]
            let modeCosts = (Int(modeAbove) * 10 + Int(modeBefore)) * 10, context = Int(above[x] + before[y])
            let source = sourceLuma[index], texture = sourceTextures[index], predictions = edges.predictions(at: index)
            var chosen = Cost(score: .max), chosenMode = 0, chosenLevels = VP8Levels.zero, chosenBlock = source
            for mode in 0 ..< 10 {
                var cost = Cost(header: Int(blockModeCosts[modeCosts + mode]))
                cost.rank(segment.smallRate)
                guard cost.score < chosen.score else { continue }
                let prediction = predictions[mode], quantized = segment.luma.quantize(source.residual(from: prediction))
                let block = quantized.levels.isZero ? prediction : quantized.restored.reconstructed(over: prediction)
                cost.distortion = source.squaredDistance(to: block)
                cost.rank(segment.smallRate)
                guard cost.score < chosen.score else { continue }
                cost.texture = (segment.textureWeight * (abs(block.texture - texture) >> 5) + 128) >> 8
                let levels = VP8Levels(quantized.levels)
                if mode > 0, levels.detailCount <= 3 { cost.rate = 140 }
                cost.rank(segment.smallRate)
                guard cost.score < chosen.score else { continue }
                cost.rate += coefficients.cost(of: levels, .luma, context: context)
                cost.rank(segment.smallRate)
                guard cost.score < chosen.score else { continue }
                (chosen, chosenMode, chosenLevels, chosenBlock) = (cost, mode, levels, block)
            }
            (best.modes[index], best.levels[index], best.blocks[index]) = (UInt8(chosenMode), chosenLevels, chosenBlock)
            chosen.rank(segment.modeRate)
            best.cost += chosen
            headers += chosen.header
            guard best.cost.score < limit, headers <= largestSmallHeader else { return false }
            let isUsed: UInt8 = best.levels[index].hasValues ? 1 : 0
            (above[x], before[y]) = (isUsed, isUsed)
            edges.advance(past: best.blocks[index], at: index)
        }
        for index in 0 ..< 16 { setMode(best.modes[index], index % 4, index / 4) }
        return true
    }

    mutating func pickChroma(_ best: inout Chroma, _ trial: inout Chroma) {
        let segment = segments[macroblocks[row * columns + column].segment]
        let edges = (0 ... 1).map { plane in
            VP8Edges(top: Array(chromaAbove[plane][column * 2 ..< column * 2 + 2]), left: chromaBefore[plane], corner: corners[plane + 1], hasTop: row > 0, hasLeft: column > 0)
        }
        let averages = edges.map(\.average)
        for mode in 0 ..< 4 {
            trial.mode = mode
            for plane in 0 ... 1 { rebuildChroma(&trial, plane, edges[plane], averages[plane], segment) }
            var above = usedAbove[column], before = usedBefore
            trial.cost = Cost(header: Self.chromaModeCosts[mode])
            for index in 0 ..< 8 { trial.cost.distortion += sourceChroma[index].squaredDistance(to: trial.blocks[index]) }
            trial.cost.rank(segment.chromaRate)
            guard mode == 0 || trial.cost.score < best.cost.score else { continue }
            for index in 0 ..< 8 {
                let across = 4 + index / 4 * 2 + index % 2, down = 4 + index / 4 * 2 + index / 2 % 2
                trial.cost.rate += coefficients.cost(of: trial.levels[index], .chroma, context: Int(above[across] + before[down]))
                let isUsed: UInt8 = trial.levels[index].hasValues ? 1 : 0
                (above[across], before[down]) = (isUsed, isUsed)
            }
            if mode > 0, trial.levels.reduce(0, { $0 + $1.detailCount }) <= 2 { trial.cost.rate += 140 * 8 }
            trial.cost.rank(segment.chromaRate)
            if mode == 0 || trial.cost.score < best.cost.score { swap(&best, &trial) }
        }
        guard diffusesErrors else { return }
        for plane in 0 ... 1 {
            let (first, second, third) = best.errors[plane], kept = (3 * third) >> 2
            (errorsBefore[plane * 2], errorsBefore[plane * 2 + 1]) = (first, kept)
            (errorsAbove[column][plane * 2], errorsAbove[column][plane * 2 + 1]) = (second, third - kept)
        }
    }

    var diffusesErrors: Bool { quality <= 0.98 }

    func rebuildChroma(_ chroma: inout Chroma, _ plane: Int, _ edges: VP8Edges, _ average: Int32, _ segment: Segment) {
        let start = plane * 4
        for index in 0 ..< 4 {
            chroma.blocks[start + index] = sourceChroma[start + index].residual(from: edges.prediction(chroma.mode, average: average, column: index % 2, row: index / 2))
        }
        if diffusesErrors {
            let above = (errorsAbove[column][plane * 2], errorsAbove[column][plane * 2 + 1]), before = (errorsBefore[plane * 2], errorsBefore[plane * 2 + 1])
            func spread(_ index: Int, _ above: Int32, _ before: Int32) -> Int32 {
                chroma.blocks[start + index].first.x += (7 * above + 8 * before) >> 3
                return segment.chroma.diffuse(&chroma.blocks[start + index].first.x)
            }
            let corner = spread(0, above.0, before.0), right = spread(1, above.1, corner), bottom = spread(2, corner, before.1)
            chroma.errors[plane] = (right, bottom, spread(3, right, bottom))
        }
        for index in 0 ..< 4 {
            let quantized = segment.chroma.quantize(chroma.blocks[start + index])
            chroma.levels[start + index] = VP8Levels(quantized.levels)
            chroma.blocks[start + index] = quantized.restored.reconstructed(over: edges.prediction(chroma.mode, average: average, column: index % 2, row: index / 2))
        }
    }

    mutating func record(_ luma: Luma, _ chroma: Chroma, isWhole: Bool) {
        var above = usedAbove[column], before = usedBefore
        if isWhole {
            let isUsed: UInt8 = coefficients.record(luma.averages, .lumaAverages, context: Int(above[8] + before[8])) ? 1 : 0
            (above[8], before[8]) = (isUsed, isUsed)
        }
        for index in 0 ..< 16 {
            let context = Int(above[index % 4] + before[index / 4])
            let isUsed: UInt8 = coefficients.record(luma.levels[index], isWhole ? .lumaDetails : .luma, from: isWhole ? 1 : 0, context: context) ? 1 : 0
            (above[index % 4], before[index / 4]) = (isUsed, isUsed)
        }
        for index in 0 ..< 8 {
            let across = 4 + index / 4 * 2 + index % 2, down = 4 + index / 4 * 2 + index / 2 % 2
            let isUsed: UInt8 = coefficients.record(chroma.levels[index], .chroma, context: Int(above[across] + before[down])) ? 1 : 0
            (above[across], before[down]) = (isUsed, isUsed)
        }
        (usedAbove[column], usedBefore) = (above, before)
    }

    mutating func strengthenFilter() {
        for index in segments.indices {
            let edge = (segments[index].strongestEdge * Int(segments[index].averages.steps.second.x)) >> 3
            segments[index].filter = max(segments[index].filter, min(63, edge))
        }
        filterLevel = segments.map(\.filter).max() ?? 0
    }
}

private extension VP8Encoder {
    func encodedHeader() -> [UInt8] {
        var writer = VP8BitWriter()
        writer.put(0, bits: 2)
        if writer.put(usedSegments > 1) {
            writer.put(hasSegmentMap)
            writer.put(3, bits: 2)
            for segment in segments { writer.putSigned(segment.step, bits: 7) }
            for segment in segments { writer.putSigned(segment.filter, bits: 6) }
            for probability in segmentProbabilities where hasSegmentMap {
                if writer.put(probability != 255) { writer.put(Int(probability), bits: 8) }
            }
        }
        writer.put(false)
        writer.put(filterLevel, bits: 6)
        writer.put(0, bits: 3 + 1 + 2)
        writer.put(segments[0].step, bits: 7)
        writer.put(0, bits: 3)
        writer.putSigned(chromaSteps.first, bits: 4)
        writer.putSigned(chromaSteps.others, bits: 4)
        writer.put(false)
        coefficients.writeProbabilities(to: &writer)
        writer.put(false)
        for index in macroblocks.indices { write(macroblocks[index], column: index % columns, row: index / columns, to: &writer) }
        return writer.finish()
    }

    func write(_ macroblock: Macroblock, column: Int, row: Int, to writer: inout VP8BitWriter) {
        if hasSegmentMap {
            writer.put(macroblock.segment > 1, segmentProbabilities[0])
            writer.put(macroblock.segment & 1 == 1, segmentProbabilities[1 + macroblock.segment / 2])
        }
        let width = columns * 4 + 1, start = (row * 4 + 1) * width + column * 4 + 1
        if writer.put(macroblock.isWhole, 145) {
            let mode = modes[start]
            if writer.put(mode & 1 == 1, 156) {
                writer.put(mode == 1, 128)
            } else {
                writer.put(mode == 2, 163)
            }
        } else {
            for index in 0 ..< 16 {
                let place = start + index / 4 * width + index % 4
                writeSmallMode(modes[place], (Int(modes[place - width]) * 10 + Int(modes[place - 1])) * 9, to: &writer)
            }
        }
        let chromaMode = macroblock.chromaMode
        if writer.put(chromaMode != 0, 142), writer.put(chromaMode != 2, 114) { writer.put(chromaMode != 3, 183) }
    }

    func writeSmallMode(_ mode: UInt8, _ start: Int, to writer: inout VP8BitWriter) {
        func put(_ bit: Bool, _ index: Int) -> Bool { writer.put(bit, WebPTables.blockModes[start + index]) }
        guard put(mode != 0, 0), put(mode != 1, 1), put(mode != 2, 2) else { return }
        if put(mode >= 6, 3) {
            _ = put(mode != 6, 6) && put(mode != 7, 7) && put(mode != 8, 8)
        } else {
            _ = put(mode != 3, 4) && put(mode != 4, 5)
        }
    }
}
