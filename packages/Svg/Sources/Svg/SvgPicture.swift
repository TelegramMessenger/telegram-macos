import Foundation
import TelegramRust

protocol SvgPathDrawing: AnyObject {
    func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32)
    func beginPath()
    func move(to point: CGPoint)
    func line(to point: CGPoint)
    func curve(_ first: CGPoint, _ second: CGPoint, to end: CGPoint)
    func closePath()
    func fillPath(isEvenOdd: Bool)
    func strokePath()
}

extension SvgCanvas: SvgPathDrawing {}

final class SvgWorkingMemory {
    private static let key = "org.telegram.svg.memory", mostText = 1 << 26

    static var current: SvgWorkingMemory {
        if let known = Thread.current.threadDictionary[key] as? SvgWorkingMemory { return known }
        return install(limit: 0)
    }

    static var ofPicture: SvgWorkingMemory { current.limit == nil ? SvgWorkingMemory(limit: 0) : current }

    @discardableResult
    static func install(limit: Int) -> SvgWorkingMemory {
        let memory = SvgWorkingMemory(limit: limit)
        Thread.current.threadDictionary[key] = memory
        return memory
    }

    let limit: Int?
    var isExceeded = false

    private init(limit: Int) { self.limit = limit > 0 ? limit : nil }

    func allows(text units: Int) -> Bool {
        guard units > limit.map({ $0 / 8 }) ?? Self.mostText else { return true }
        isExceeded = true
        return false
    }
}

enum SvgBytes {
    static func u32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        UInt32(bytes[offset]) | UInt32(bytes[offset + 1]) << 8 | UInt32(bytes[offset + 2]) << 16 | UInt32(bytes[offset + 3]) << 24
    }

    static func u64(_ bytes: [UInt8], _ offset: Int) -> UInt64 {
        var value: UInt64 = 0
        for index in 0 ..< 8 { value |= UInt64(bytes[offset + index]) << (index * 8) }
        return value
    }

    static func f32(_ bytes: [UInt8], _ offset: Int) -> Float { Float(bitPattern: u32(bytes, offset)) }
    static func f64(_ bytes: [UInt8], _ offset: Int) -> Double { Double(bitPattern: u64(bytes, offset)) }

    static func appendU64(_ out: inout [UInt8], _ value: UInt64) {
        for shift in 0 ..< 8 { out.append(UInt8(truncatingIfNeeded: value >> (shift * 8))) }
    }
}

struct SvgPicture {
    let size: CGSize
    let slots: [CGRect]
    let neatSlot: Int
    private let shapes: [SvgShape]

    init?(_ data: Data, hidesSlots: Bool = false) {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0)) & ((UInt64(1) << 63) - 1)
        let flags = limit | (hidesSlots ? (UInt64(1) << 63) : 0)
        let input = [UInt8](data)
        guard let raw = telegram_svg_picture_read(flags, input, input.count).bytes, let tag = raw.first else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1, raw.count >= 25, let text = String(data: data, encoding: .utf8) else { return nil }
        let width = SvgBytes.f32(raw, 1), height = SvgBytes.f32(raw, 5)
        let slotCount = Int(SvgBytes.u32(raw, 9)), shapeCount = Int(SvgBytes.u32(raw, 13))
        let pathCount = Int(SvgBytes.u32(raw, 17)), pointCount = Int(SvgBytes.u32(raw, 21))
        let slotsOffset = 25
        let shapesOffset = slotsOffset + slotCount * 32
        let pathsOffset = shapesOffset + shapeCount * 24
        let pointsOffset = pathsOffset + pathCount * 12
        guard pointsOffset + pointCount * 4 == raw.count else { return nil }
        var decodedSlots: [CGRect] = []
        decodedSlots.reserveCapacity(slotCount)
        for index in 0 ..< slotCount {
            let at = slotsOffset + index * 32
            decodedSlots.append(CGRect(x: SvgBytes.f64(raw, at), y: SvgBytes.f64(raw, at + 8),
                                       width: SvgBytes.f64(raw, at + 16), height: SvgBytes.f64(raw, at + 24)))
        }
        var points: [Float] = []
        points.reserveCapacity(pointCount)
        for index in 0 ..< pointCount { points.append(SvgBytes.f32(raw, pointsOffset + index * 4)) }
        var paths: [SvgPath] = []
        paths.reserveCapacity(pathCount)
        for index in 0 ..< pathCount {
            let at = pathsOffset + index * 12
            let start = Int(SvgBytes.u32(raw, at)), end = Int(SvgBytes.u32(raw, at + 4)), closed = SvgBytes.u32(raw, at + 8) != 0
            guard start <= end, end <= points.count else { return nil }
            paths.append(SvgPath(points: Array(points[start ..< end]), isClosed: closed))
        }
        var decodedShapes: [SvgShape] = []
        decodedShapes.reserveCapacity(shapeCount)
        for index in 0 ..< shapeCount {
            let at = shapesOffset + index * 24
            let start = Int(SvgBytes.u32(raw, at)), end = Int(SvgBytes.u32(raw, at + 4))
            guard start <= end, end <= paths.count else { return nil }
            let bits = raw[at + 22]
            decodedShapes.append(SvgShape(paths: Array(paths[start ..< end]), opacity: SvgBytes.f32(raw, at + 8),
                                          hasFill: bits & 1 != 0, hasStroke: bits & 2 != 0, isEvenOdd: bits & 4 != 0,
                                          strokeWidth: SvgBytes.f32(raw, at + 12), miterLimit: SvgBytes.f32(raw, at + 16),
                                          cap: raw[at + 20], join: raw[at + 21]))
        }
        size = CGSize(width: CGFloat(width), height: CGFloat(height))
        slots = decodedSlots
        neatSlot = max(0, min(decodedSlots.count - 1, decodedSlots.count / 2 + (text as NSString).hash % 5 - 2))
        shapes = decodedShapes
    }

    static func prepare(_ data: Data) -> Data? {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0))
        let input = [UInt8](data)
        guard let raw = telegram_svg_prepare(limit, input, input.count).bytes, let tag = raw.first else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1 else { return nil }
        return Data(raw.dropFirst())
    }

    static func slotsData(_ data: Data, _ imageSize: CGSize) -> [String: Any]? {
        let memory = SvgWorkingMemory.ofPicture
        let limit = UInt64(max(0, memory.limit ?? 0))
        var input = [UInt8]()
        input.reserveCapacity(16 + data.count)
        SvgBytes.appendU64(&input, Double(imageSize.width).bitPattern)
        SvgBytes.appendU64(&input, Double(imageSize.height).bitPattern)
        input.append(contentsOf: data)
        guard let raw = telegram_svg_slots_layout(limit, input, input.count).bytes, let tag = raw.first else { return nil }
        if tag == 2 {
            memory.isExceeded = true
            return nil
        }
        guard tag == 1, raw.count >= 29, let text = String(data: data, encoding: .utf8) else { return nil }
        let scale = SvgBytes.f64(raw, 1), x = SvgBytes.f64(raw, 9), y = SvgBytes.f64(raw, 17)
        let count = Int(SvgBytes.u32(raw, 25))
        guard 29 + count * 32 == raw.count else { return nil }
        var slots: [[String: Any]] = []
        slots.reserveCapacity(count)
        for index in 0 ..< count {
            let at = 29 + index * 32
            slots.append(["i": index, "pixel": ["x": SvgBytes.f64(raw, at), "y": SvgBytes.f64(raw, at + 8),
                                                "w": SvgBytes.f64(raw, at + 16), "h": SvgBytes.f64(raw, at + 24)]])
        }
        let neat = max(0, min(count - 1, count / 2 + (text as NSString).hash % 5 - 2))
        return ["version": 1, "imageSize": ["w": Double(imageSize.width), "h": Double(imageSize.height)],
                "scale": scale, "offset": ["x": x, "y": y], "slots": slots, "neatSpot": neat]
    }

    func draw(on canvas: SvgPathDrawing, ink: (_ alpha: CGFloat, _ isStroke: Bool) -> Void) {
        for shape in shapes {
            if shape.hasFill {
                ink(CGFloat(shape.opacity), false)
                canvas.beginPath()
                var isOpen = true
                for path in shape.paths {
                    Self.trace(path, on: canvas)
                    if path.isClosed, isOpen {
                        isOpen = false
                        canvas.line(to: Self.point(shape.paths[0].points, 0))
                    }
                }
                canvas.fillPath(isEvenOdd: shape.isEvenOdd)
            }
            if shape.hasStroke {
                ink(CGFloat(shape.opacity), true)
                canvas.setLine(width: CGFloat(shape.strokeWidth), miterLimit: CGFloat(shape.miterLimit), cap: Int32(shape.cap), join: Int32(shape.join))
                for path in shape.paths {
                    canvas.beginPath()
                    Self.trace(path, on: canvas)
                    if path.isClosed { canvas.closePath() }
                    canvas.strokePath()
                }
            }
        }
    }

    private static func trace(_ path: SvgPath, on canvas: SvgPathDrawing) {
        canvas.move(to: point(path.points, 0))
        for index in stride(from: 2, to: path.points.count, by: 6) { canvas.curve(point(path.points, index), point(path.points, index + 2), to: point(path.points, index + 4)) }
    }

    private static func point(_ points: [Float], _ index: Int) -> CGPoint { CGPoint(x: CGFloat(points[index]), y: CGFloat(points[index + 1])) }
}
