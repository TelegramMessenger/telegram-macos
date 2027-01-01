import Foundation
import TelegramRust

package struct AIDuckBubblePhysics {
    package struct Vector {
        package var dx: CGFloat
        package var dy: CGFloat
        package var length: CGFloat { (dx * dx + dy * dy).squareRoot() }
    }

    package struct Avatar {
        package let id: Int64
        package var position: CGPoint
        package var velocity: Vector
        package var leaving: Bool
    }

    package struct Node {
        package var position: CGPoint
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
    package private(set) var nodes: [Node]
    package private(set) var avatars: [Avatar] = []
    package private(set) var front = true

    private var storage: Box
    private var cachedScale: CGFloat = 1
    private var cachedProjected: CGPoint = NSZeroPoint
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
        cachedScale = CGFloat(Double(bitPattern: buf[12]))
        cachedProjected = CGPoint(x: CGFloat(Double(bitPattern: buf[14])), y: CGFloat(Double(bitPattern: buf[15])))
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
                leaving: buf[base + 7] != 0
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

    private func query(_ op: UInt64, _ args: [UInt64] = [0, 0], length: Int = 8) -> TelegramRustReader? {
        let rect = Self.words(bounds)
        let input = [Double(duckCenter.x).bitPattern, Double(duckCenter.y).bitPattern, Double(duckRadius).bitPattern] + rect + [busy ? 1 : 0, op] + args
        var output = [UInt8](repeating: 0, count: length)
        guard telegram_assistant_bubble_query(storage.id, input, input.count * 8, &output, length) == TELEGRAM_RUST_DONE else { return nil }
        return TelegramRustReader(output)
    }

    private mutating func change(_ op: UInt64, _ args: [UInt64] = [0, 0], length: Int = 8) -> TelegramRustReader? {
        ensureUnique()
        dirty = true
        return query(op, args, length: length)
    }

    private static func words(_ rect: CGRect) -> [UInt64] {
        let (x, y, width, height) = rectWords(rect)
        return [x, y, width, height]
    }

    private static func words(_ place: CGRect?) -> [UInt64] {
        [place == nil ? 0 : 1] + words(place ?? NSZeroRect)
    }

    private func metrics() -> (scale: CGFloat, projected: CGPoint, calm: Bool) {
        guard dirty, var answer = query(3, length: 56) else { return (cachedScale, cachedProjected, cachedCalm) }
        let numbers = (0 ..< 6).compactMap { _ in answer.f64() }
        return (CGFloat(numbers[1]), CGPoint(x: numbers[3], y: numbers[4]), answer.u64() != 0)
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

    package var projected: CGPoint { metrics().projected }
    package var isCalm: Bool { metrics().calm }

    package var avatarScreenPositions: [CGPoint] {
        if !dirty { return cachedScreenPositions }
        let m = metrics()
        return avatars.map { CGPoint(x: m.projected.x + $0.position.x * m.scale, y: m.projected.y + $0.position.y * m.scale) }
    }

    package func contains(_ point: CGPoint) -> Bool {
        var answer = query(0, [Double(point.x).bitPattern, Double(point.y).bitPattern])
        return answer?.u64() == 1
    }

    package var avatarFrames: [Int64: CGRect] {
        guard var answer = query(14, length: avatars.count * 32) else { return [:] }
        return avatars.reduce(into: [:]) { frames, avatar in
            guard let x = answer.f64(), let y = answer.f64(), let width = answer.f64(), let height = answer.f64(), !avatar.leaving else { return }
            frames[avatar.id] = CGRect(origin: CGPoint(x: x, y: y), size: CGSize(width: width, height: height))
        }
    }

    package mutating func morph(opening: Bool, capsule: CGRect, duration: Double, now: TimeInterval) {
        _ = change(9, [now.bitPattern, duration.bitPattern, opening ? 1 : 0] + Self.words(capsule))
    }

    package mutating func fly(_ id: Int64, from: CGRect, landing: CGRect, start: TimeInterval, duration: Double, holds: Bool, reports: Bool) -> Bool {
        var answer = change(10, [UInt64(bitPattern: id), start.bitPattern, duration.bitPattern, holds ? 1 : 0, reports ? 1 : 0] + Self.words(from) + Self.words(landing))
        return answer?.u64() == 1
    }

    package mutating func advanceFlights(_ now: TimeInterval, landings: [(id: Int64, place: CGRect?)]) -> [(finished: Bool, gone: Bool)] {
        var answer = change(11, [now.bitPattern, 0] + landings.flatMap { [UInt64(bitPattern: $0.id)] + Self.words($0.place) }, length: landings.count * 8)
        return landings.map { _ in
            let state = answer?.u64() ?? 0
            return (state & 1 != 0, state & 2 != 0)
        }
    }

    package mutating func pop() -> Bool {
        var answer = change(12)
        return answer?.u64() == 1
    }

    package mutating func clearFlights() {
        _ = change(13)
    }

    package mutating func picture(at now: TimeInterval?, capsule: CGRect?, flights: Int) -> TelegramRustReader? {
        let length = 8192 + (avatars.count + flights) * 48
        guard let now else { return query(7, length: length) }
        return change(8, [now.bitPattern, 0] + Self.words(capsule), length: length)
    }

    package mutating func hideCore() {
        ensureUnique()
        runStep(op: 2, arg: 0)
    }

    package mutating func advance(_ elapsed: Double) {
        ensureUnique()
        runStep(op: 0, arg: elapsed)
    }
}
