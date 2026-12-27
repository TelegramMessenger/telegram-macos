import Foundation
import TelegramRust

public struct ChatNeuralFrame {
    private(set) var bytes = [UInt8](repeating: 0, count: 13 * 4)

    public internal(set) var particles: [SIMD4<Float>] { get { self[0] } set { self[0] = newValue } }
    public internal(set) var segments: [SIMD4<Float>] { get { self[1] } set { self[1] = newValue } }
    public internal(set) var segmentInfo: [SIMD4<Float>] { get { self[2] } set { self[2] = newValue } }
    public internal(set) var rings: [SIMD4<Float>] { get { self[3] } set { self[3] = newValue } }
    public internal(set) var ringInfo: [SIMD4<Float>] { get { self[4] } set { self[4] = newValue } }
    public internal(set) var glints: [SIMD4<Float>] { get { self[5] } set { self[5] = newValue } }
    public internal(set) var glintInfo: [SIMD4<Float>] { get { self[6] } set { self[6] = newValue } }
    public internal(set) var sprites: [SIMD4<Float>] { get { self[7] } set { self[7] = newValue } }
    public internal(set) var core: SIMD4<Float> { get { self[8].first ?? .zero } set { self[8] = [newValue] } }
    public internal(set) var disk: SIMD4<Float> { get { self[9].first ?? .zero } set { self[9] = [newValue] } }
    public internal(set) var mark: SIMD4<Float> { get { self[10].first ?? .zero } set { self[10] = [newValue] } }
    public internal(set) var flare: SIMD4<Float> { get { self[11].first ?? .zero } set { self[11] = [newValue] } }
    public internal(set) var bound: Float { get { self[12].first?.x ?? 0 } set { self[12] = [SIMD4(newValue, 0, 0, 0)] } }

    public init() {}

    init(bytes: [UInt8]) {
        self.bytes = bytes
    }

    private func count(_ section: Int) -> Int { Int(bytes.number(at: section * 4) as UInt32) }

    private func place(_ section: Int) -> Range<Int> {
        let start = 13 * 4 + (0 ..< section).reduce(0) { $0 + count($1) * 16 }
        return start ..< start + count(section) * 16
    }

    private subscript(_ section: Int) -> [SIMD4<Float>] {
        get {
            stride(from: place(section).lowerBound, to: place(section).upperBound, by: 16).map { row in
                SIMD4(bytes.float(at: row), bytes.float(at: row + 4), bytes.float(at: row + 8), bytes.float(at: row + 12))
            }
        }
        set {
            var rows: [UInt8] = [], count: [UInt8] = []
            for row in newValue { row.indices.forEach { rows.append(row[$0].bitPattern) } }
            count.append(UInt32(newValue.count))
            bytes.replaceSubrange(place(section), with: rows)
            bytes.replaceSubrange(section * 4 ..< section * 4 + 4, with: count)
        }
    }
}

public struct ChatNeuralCloud {
    private enum Change: Double { case step, excite, morph, grab, drag, calm, release }

    public static let morphDuration = 3.25 / 1.08

    private var cloud: NeuralObject
    public private(set) var bursts = 0
    public private(set) var tears = 0
    public private(set) var landings = 0
    public private(set) var engaged = false
    public private(set) var resting = true
    public var quiet = false
    public var side: Float?
    public var reach: Float?
    public var anchor: SIMD2<Float>?

    public init(seed: UInt64) {
        var input: [UInt8] = []
        input.append(seed)
        cloud = NeuralObject(telegram_neural_cloud(0, input, input.count))
    }

    private var settings: [Double] {
        [quiet ? 1 : 0] + [side, reach, anchor?.x, anchor?.y].map { $0.map(Double.init) ?? .nan }
    }

    @discardableResult
    private mutating func change(_ change: Change, at time: Double = 0, size: CGSize = CGSize(), _ point: SIMD2<Float> = .zero) -> Double {
        if !isKnownUniquelyReferenced(&cloud) { cloud = NeuralObject(telegram_neural_cloud(cloud.id, [], 0)) }
        let input = [UInt8](settings + [change.rawValue, time, Double(size.width), Double(size.height), Double(point.x), Double(point.y)])
        guard let state = filled(48, { telegram_neural_change(cloud.id, input, input.count, &$0, $0.count) })?.numbers else { return .nan }
        (bursts, tears, landings) = (Int(state[0]), Int(state[1]), Int(state[2]))
        (engaged, resting) = (state[3] == 1, state[4] == 1)
        return state[5]
    }

    public mutating func step(to time: Double, size: CGSize = CGSize()) { change(.step, at: time, size: size) }
    public mutating func excite(at time: Double) { change(.excite, at: time) }
    public mutating func beginMorph(at time: Double, radius: Float) { change(.morph, at: time, SIMD2(radius, 0)) }
    public mutating func grab(at point: SIMD2<Float>, time: Double, size: CGSize) -> Bool { change(.grab, at: time, size: size, point) == 1 }
    public mutating func calm() { change(.calm) }
    public mutating func release(at time: Double) { change(.release, at: time) }

    public mutating func drag(to point: SIMD2<Float>, size: CGSize) -> Float? {
        let pull = change(.drag, size: size, point)
        return pull.isNaN ? nil : Float(pull)
    }

    public func frame(time: Double, size: CGSize) -> ChatNeuralFrame {
        let input = [UInt8](settings + [time, Double(size.width), Double(size.height)])
        return telegram_neural_frame(cloud.id, input, input.count).bytes.map(ChatNeuralFrame.init) ?? ChatNeuralFrame()
    }
}
