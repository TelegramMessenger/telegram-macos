import Foundation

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

struct SvgPicture {
    let size: CGSize
    let slots: [CGRect]
    let neatSlot: Int
    private let shapes: [SvgShape]

    init?(_ data: Data, hidesSlots: Bool = false, needsSlots: Bool = false) {
        let memory = SvgWorkingMemory.ofPicture
        guard let styles = SvgStyles([UInt8](data), memory: memory), !needsSlots || !styles.slots.isEmpty, var text = String(data: data, encoding: .utf8) else { return nil }
        slots = styles.slots
        neatSlot = max(0, min(slots.count - 1, slots.count / 2 + (text as NSString).hash % 5 - 2))
        if hidesSlots { Self.hideSlots(&text) }
        guard let styled = needsSlots ? Array(text.utf8) : styles.applied(to: Array(text.utf8)[...]), memory.allows(text: needsSlots ? text.utf16.count : 0) else { return nil }
        let document = SvgDocument(styled, limit: memory.limit.map { $0 / 2 })
        memory.isExceeded = memory.isExceeded || document.memory.isExceeded
        guard !memory.isExceeded, !(document.width < 1), !(document.height < 1) else { return nil }
        size = CGSize(width: CGFloat(document.width), height: CGFloat(document.height))
        shapes = document.shapes
    }

    private static func hideSlots(_ text: inout String) {
        guard let start = text.range(of: "<g id=\"GiftPatterns\"", options: .caseInsensitive)?.lowerBound, let end = text.range(of: "</g>", range: start ..< text.endIndex)?.upperBound else { return }
        let hidden = ["#ff00ff", "#f0f"].reduce(String(text[start ..< end])) { $0.replacingOccurrences(of: "fill=\"\($1)\"", with: "fill=\"none\"", options: .caseInsensitive) }
        text.replaceSubrange(start ..< end, with: hidden)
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

final class SvgRecorder: SvgPathDrawing {
    private(set) var bytes: [UInt8] = []
    private var alpha: UInt8 = 0

    init(width: Int32, height: Int32) {
        put(UInt32(bitPattern: width))
        put(UInt32(bitPattern: height))
    }

    func setInk(alpha: CGFloat, isStroke: Bool) {
        self.alpha = UInt8(max(0, min(255, alpha * 255)))
        if !isStroke { bytes += [1, self.alpha] }
    }

    func setLine(width: CGFloat, miterLimit: CGFloat, cap: Int32, join: Int32) {
        bytes += [2, alpha]
        put(Float(miterLimit).bitPattern)
        put(Float(width).bitPattern)
        bytes += [UInt8(cap), UInt8(join)]
    }

    func beginPath() { bytes.append(3) }
    func move(to point: CGPoint) { put(4, point) }
    func line(to point: CGPoint) { put(5, point) }
    func curve(_ first: CGPoint, _ second: CGPoint, to end: CGPoint) { put(6, first, second, end) }
    func closePath() { bytes.append(7) }
    func fillPath(isEvenOdd: Bool) { bytes.append(isEvenOdd ? 8 : 9) }
    func strokePath() { bytes.append(10) }

    private func put(_ command: UInt8, _ points: CGPoint...) {
        bytes.append(command)
        for point in points {
            put(Float(point.x).bitPattern)
            put(Float(point.y).bitPattern)
        }
    }

    private func put(_ value: UInt32) { for shift: UInt32 in [0, 8, 16, 24] { bytes.append(UInt8(truncatingIfNeeded: value >> shift)) } }
}
