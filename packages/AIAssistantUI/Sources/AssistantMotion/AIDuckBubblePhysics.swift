import Foundation
import TelegramRust

package struct AIDuckBubblePhysics {
    package struct Vector {
        package var dx: CGFloat
        package var dy: CGFloat
        package static let zero = Vector(dx: 0, dy: 0)
        package var length: CGFloat { (dx * dx + dy * dy).squareRoot() }
    }

    package struct Avatar {
        package let id: Int64
        package var position: CGPoint
        package var velocity: Vector
        package var angle: CGFloat
        package var presence: CGFloat
        package var leaving: Bool
        package let phase: Double
    }

    package struct Node {
        package var position: CGPoint
    }

    package struct Layout: Equatable {
        package let bubble: CGFloat
        package let avatar: CGFloat
        package let core: CGFloat
        package static let wall: CGFloat = 0.94

        package static func make(count: Int, core: Bool) -> Layout {
            var input: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (
                0, 0, 0, 0, 0, 0, 0, 0, 4, UInt64(max(0, count)), core ? 1 : 0
            )
            var out: (UInt64, UInt64, UInt64) = (0, 0, 0)
            guard telegram_assistant_bubble_query(0, &input, 88, &out, 24) == TELEGRAM_RUST_DONE else {
                return Layout(bubble: 0, avatar: 0, core: 0)
            }
            return Layout(
                bubble: CGFloat(Double(bitPattern: out.0)),
                avatar: CGFloat(Double(bitPattern: out.1)),
                core: CGFloat(Double(bitPattern: out.2))
            )
        }
    }

    private final class Box {
        let id: UInt64
        var outBuf: [UInt64]

        init(_ id: UInt64, words: Int) {
            self.id = id
            self.outBuf = [UInt64](repeating: 0, count: words)
        }

        deinit {
            if id != 0 { _ = loom_bridge_free(id) }
        }
    }

    private static let headerWords = 19
    private static let nodeCount = 40
    private static let fixedWords = 99
    private static let avatarWords = 11

    package var duckCenter: CGPoint { didSet { dirty = true } }
    package var duckRadius: CGFloat { didSet { dirty = true } }
    package var bounds: CGRect { didSet { dirty = true } }
    package var busy: Bool { didSet { dirty = true } }
    package private(set) var time: Double = 0
    package private(set) var position: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 0, 0)
    package private(set) var velocity: (x: CGFloat, y: CGFloat, z: CGFloat) = (0, 0, 0)
    package private(set) var nodes: [Node]
    package private(set) var avatars: [Avatar] = []
    package private(set) var coreLevel: CGFloat = 0
    package private(set) var layout: Layout = Layout(bubble: 0, avatar: 0, core: 0)
    package private(set) var front = true

    private var storage: Box
    private var cachedDepth: CGFloat = 0
    private var cachedScale: CGFloat = 1
    private var cachedOpacity: CGFloat = 1
    private var cachedProjected: CGPoint = NSZeroPoint
    private var cachedRadius: CGFloat = 0
    private var cachedCalm = false
    private var cachedScreenPositions: [CGPoint] = []
    private var dirty = false

    package init(duckCenter: CGPoint, duckRadius: CGFloat, members: [Int64], bounds: CGRect, busy: Bool = false) {
        self.duckCenter = duckCenter
        self.duckRadius = duckRadius
        self.bounds = bounds
        self.busy = busy
        self.nodes = [Node](repeating: Node(position: NSZeroPoint), count: Self.nodeCount)
        let input = Self.packMembers(duckCenter: duckCenter, duckRadius: duckRadius, bounds: bounds, busy: busy, members: members)
        let answer = telegram_assistant_bubble_open(0, input, input.count * 8)
        let words = Self.fixedWords + max(members.count, 8) * Self.avatarWords
        self.storage = Box(answer.object ?? 0, words: words)
        self.runStep(op: 3, arg: 0)
    }

    private static func rectWords(_ rect: CGRect) -> (UInt64, UInt64, UInt64, UInt64) {
        if rect.size.width >= 0 && rect.size.height >= 0 {
            return (Double(rect.origin.x).bitPattern, Double(rect.origin.y).bitPattern, Double(rect.size.width).bitPattern, Double(rect.size.height).bitPattern)
        }
        let minX = NSMinX(rect), minY = NSMinY(rect)
        return (Double(minX).bitPattern, Double(minY).bitPattern, Double(NSMaxX(rect) - minX).bitPattern, Double(NSMaxY(rect) - minY).bitPattern)
    }

    private static func packMembers(duckCenter: CGPoint, duckRadius: CGFloat, bounds: CGRect, busy: Bool, members: [Int64]) -> [UInt64] {
        let rect = rectWords(bounds)
        var words: [UInt64] = []
        words.reserveCapacity(9 + members.count)
        words.append(Double(duckCenter.x).bitPattern)
        words.append(Double(duckCenter.y).bitPattern)
        words.append(Double(duckRadius).bitPattern)
        words.append(rect.0)
        words.append(rect.1)
        words.append(rect.2)
        words.append(rect.3)
        words.append(busy ? 1 : 0)
        words.append(UInt64(members.count))
        for id in members { words.append(UInt64(bitPattern: id)) }
        return words
    }

    private mutating func ensureUnique() {
        if !isKnownUniquelyReferenced(&storage) {
            let empty: [UInt8] = []
            let answer = telegram_assistant_bubble_open(storage.id, empty, 0)
            storage = Box(answer.object ?? 0, words: storage.outBuf.count)
        }
    }

    private mutating func runStep(op: UInt64, arg: Double) {
        let rect = Self.rectWords(bounds)
        var input: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (
            Double(duckCenter.x).bitPattern,
            Double(duckCenter.y).bitPattern,
            Double(duckRadius).bitPattern,
            rect.0, rect.1, rect.2, rect.3,
            busy ? 1 : 0,
            op,
            arg.bitPattern
        )
        let needed = Self.fixedWords + max(avatars.count, 1) * Self.avatarWords
        if storage.outBuf.count < needed {
            storage.outBuf = [UInt64](repeating: 0, count: needed)
        }
        guard telegram_assistant_bubble_step(storage.id, &input, 80, &storage.outBuf, needed * 8) == TELEGRAM_RUST_DONE else {
            return
        }
        applySnapshot(capacityWords: needed)
    }

    private mutating func applySnapshot(capacityWords: Int) {
        let avatarCount = Int(storage.outBuf[18])
        let required = Self.fixedWords + avatarCount * Self.avatarWords
        if required > capacityWords {
            storage.outBuf = [UInt64](repeating: 0, count: required)
            let rect = Self.rectWords(bounds)
            var input: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (
                Double(duckCenter.x).bitPattern, Double(duckCenter.y).bitPattern, Double(duckRadius).bitPattern,
                rect.0, rect.1, rect.2, rect.3, busy ? 1 : 0, 3, 0
            )
            guard telegram_assistant_bubble_step(storage.id, &input, 80, &storage.outBuf, required * 8) == TELEGRAM_RUST_DONE else {
                return
            }
        }
        let buf = storage.outBuf
        time = Double(bitPattern: buf[0])
        position = (CGFloat(Double(bitPattern: buf[1])), CGFloat(Double(bitPattern: buf[2])), CGFloat(Double(bitPattern: buf[3])))
        velocity = (CGFloat(Double(bitPattern: buf[4])), CGFloat(Double(bitPattern: buf[5])), CGFloat(Double(bitPattern: buf[6])))
        coreLevel = CGFloat(Double(bitPattern: buf[7]))
        layout = Layout(bubble: CGFloat(Double(bitPattern: buf[8])), avatar: CGFloat(Double(bitPattern: buf[9])), core: CGFloat(Double(bitPattern: buf[10])))
        cachedDepth = CGFloat(Double(bitPattern: buf[11]))
        cachedScale = CGFloat(Double(bitPattern: buf[12]))
        cachedOpacity = CGFloat(Double(bitPattern: buf[13]))
        cachedProjected = CGPoint(x: CGFloat(Double(bitPattern: buf[14])), y: CGFloat(Double(bitPattern: buf[15])))
        cachedRadius = CGFloat(Double(bitPattern: buf[16]))
        let flags = buf[17]
        front = (flags & 1) != 0
        cachedCalm = (flags & 2) != 0
        dirty = false
        for index in 0 ..< Self.nodeCount {
            let base = Self.headerWords + index * 2
            nodes[index].position = CGPoint(x: CGFloat(Double(bitPattern: buf[base])), y: CGFloat(Double(bitPattern: buf[base + 1])))
        }
        if avatars.count != avatarCount {
            avatars.removeAll(keepingCapacity: true)
            avatars.reserveCapacity(avatarCount)
            cachedScreenPositions.removeAll(keepingCapacity: true)
            cachedScreenPositions.reserveCapacity(avatarCount)
        }
        for index in 0 ..< avatarCount {
            let base = Self.fixedWords + index * Self.avatarWords
            let avatar = Avatar(
                id: Int64(bitPattern: buf[base]),
                position: CGPoint(x: CGFloat(Double(bitPattern: buf[base + 1])), y: CGFloat(Double(bitPattern: buf[base + 2]))),
                velocity: Vector(dx: CGFloat(Double(bitPattern: buf[base + 3])), dy: CGFloat(Double(bitPattern: buf[base + 4]))),
                angle: CGFloat(Double(bitPattern: buf[base + 5])),
                presence: CGFloat(Double(bitPattern: buf[base + 6])),
                leaving: buf[base + 7] != 0,
                phase: Double(bitPattern: buf[base + 8])
            )
            let screen = CGPoint(x: CGFloat(Double(bitPattern: buf[base + 9])), y: CGFloat(Double(bitPattern: buf[base + 10])))
            if index < avatars.count {
                avatars[index] = avatar
                cachedScreenPositions[index] = screen
            } else {
                avatars.append(avatar)
                cachedScreenPositions.append(screen)
            }
        }
    }

    private func queryInput(op: UInt64, arg0: UInt64, arg1: UInt64) -> (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) {
        let rect = Self.rectWords(bounds)
        return (
            Double(duckCenter.x).bitPattern, Double(duckCenter.y).bitPattern, Double(duckRadius).bitPattern,
            rect.0, rect.1, rect.2, rect.3, busy ? 1 : 0, op, arg0, arg1
        )
    }

    private func queryMetrics() -> (depth: CGFloat, scale: CGFloat, opacity: CGFloat, projected: CGPoint, radius: CGFloat, calm: Bool) {
        var input = queryInput(op: 3, arg0: 0, arg1: 0)
        var out: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0, 0, 0, 0)
        guard telegram_assistant_bubble_query(storage.id, &input, 88, &out, 56) == TELEGRAM_RUST_DONE else {
            return (cachedDepth, cachedScale, cachedOpacity, cachedProjected, cachedRadius, cachedCalm)
        }
        return (
            CGFloat(Double(bitPattern: out.0)),
            CGFloat(Double(bitPattern: out.1)),
            CGFloat(Double(bitPattern: out.2)),
            CGPoint(x: CGFloat(Double(bitPattern: out.3)), y: CGFloat(Double(bitPattern: out.4))),
            CGFloat(Double(bitPattern: out.5)),
            out.6 != 0
        )
    }

    package static func phase(_ id: Int64) -> Double {
        var input: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (
            0, 0, 0, 0, 0, 0, 0, 0, 5, UInt64(bitPattern: id), 0
        )
        var out: UInt64 = 0
        guard telegram_assistant_bubble_query(0, &input, 88, &out, 8) == TELEGRAM_RUST_DONE else { return 0 }
        return Double(bitPattern: out)
    }

    package static func slot(_ index: Int) -> Double {
        var input: (UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64, UInt64) = (
            0, 0, 0, 0, 0, 0, 0, 0, 6, UInt64(bitPattern: Int64(index)), 0
        )
        var out: UInt64 = 0
        guard telegram_assistant_bubble_query(0, &input, 88, &out, 8) == TELEGRAM_RUST_DONE else { return 0 }
        return Double(bitPattern: out)
    }

    package var count: Int {
        max(1, avatars.reduce(0) { $0 + ($1.leaving ? 0 : 1) })
    }

    package var members: [Int64] {
        avatars.filter { !$0.leaving }.map(\.id)
    }

    package mutating func setMembers(_ ids: [Int64]) {
        ensureUnique()
        let input = Self.packMembers(duckCenter: duckCenter, duckRadius: duckRadius, bounds: bounds, busy: busy, members: ids)
        let needed = Self.fixedWords + max(avatars.count + ids.count, 1) * Self.avatarWords
        if storage.outBuf.count < needed {
            storage.outBuf = [UInt64](repeating: 0, count: needed)
        }
        guard telegram_assistant_bubble_members(storage.id, input, input.count * 8, &storage.outBuf, needed * 8) == TELEGRAM_RUST_DONE else {
            return
        }
        applySnapshot(capacityWords: needed)
    }

    package var depth: CGFloat { dirty ? queryMetrics().depth : cachedDepth }
    package var scale: CGFloat { dirty ? queryMetrics().scale : cachedScale }
    package var opacity: CGFloat { dirty ? queryMetrics().opacity : cachedOpacity }
    package var projected: CGPoint { dirty ? queryMetrics().projected : cachedProjected }
    package var radius: CGFloat { dirty ? queryMetrics().radius : cachedRadius }
    package var isCalm: Bool { dirty ? queryMetrics().calm : cachedCalm }

    package var avatarScreenPositions: [CGPoint] {
        if !dirty { return cachedScreenPositions }
        let m = queryMetrics()
        return avatars.map { CGPoint(x: m.projected.x + $0.position.x * m.scale, y: m.projected.y + $0.position.y * m.scale) }
    }

    package func target(at angle: Double) -> (x: CGFloat, y: CGFloat, z: CGFloat) {
        var input = queryInput(op: 2, arg0: angle.bitPattern, arg1: 0)
        var out: (UInt64, UInt64, UInt64) = (0, 0, 0)
        guard telegram_assistant_bubble_query(storage.id, &input, 88, &out, 24) == TELEGRAM_RUST_DONE else { return (0, 0, 0) }
        return (CGFloat(Double(bitPattern: out.0)), CGFloat(Double(bitPattern: out.1)), CGFloat(Double(bitPattern: out.2)))
    }

    package func shape(_ angle: Double) -> CGFloat {
        var input = queryInput(op: 1, arg0: angle.bitPattern, arg1: 0)
        var out: UInt64 = 0
        guard telegram_assistant_bubble_query(storage.id, &input, 88, &out, 8) == TELEGRAM_RUST_DONE else { return 1 }
        return CGFloat(Double(bitPattern: out))
    }

    package func contains(_ point: CGPoint) -> Bool {
        var input = queryInput(op: 0, arg0: Double(point.x).bitPattern, arg1: Double(point.y).bitPattern)
        var out: UInt64 = 0
        guard telegram_assistant_bubble_query(storage.id, &input, 88, &out, 8) == TELEGRAM_RUST_DONE else { return false }
        return out != 0
    }

    package mutating func hideCore() {
        ensureUnique()
        runStep(op: 2, arg: 0)
    }

    package mutating func advance(_ elapsed: Double) {
        ensureUnique()
        runStep(op: 0, arg: elapsed)
    }

    package mutating func step(_ h: Double) {
        ensureUnique()
        runStep(op: 1, arg: h)
    }
}
