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
        var bytes = [UInt8](data)
        let styles = SvgStyles(memory: memory)
        var document = SvgDocument(streaming: bytes, limit: memory.limit.map { $0 / 2 })
        var isAscii = false
        let parsed = SvgMarkup.read(bytes, isAscii: &isAscii) { event in
            guard styles.visit(event, in: bytes) else { return false }
            if needsSlots || styles.classes.isEmpty {
                switch event {
                case let .start(name, attributes): document.start(name, attributes)
                case let .end(name): document.end(name)
                case .text: break
                }
            }
            return true
        }
        guard parsed, !memory.isExceeded, styles.slots.count <= 4096, !needsSlots || !styles.slots.isEmpty,
              let utf16Units = isAscii ? bytes.count : svgUtf16Units(bytes) else { return nil }
        slots = styles.slots
        if slots.count > 1, let text = String(data: data, encoding: .utf8) {
            neatSlot = max(0, min(slots.count - 1, slots.count / 2 + (text as NSString).hash % 5 - 2))
        } else {
            neatSlot = 0
        }
        let needsHide = hidesSlots && styles.hasGiftPatterns
        if needsHide || (!needsSlots && !styles.classes.isEmpty) {
            if needsHide { Self.hideSlots(&bytes) }
            let styled: [UInt8]
            if needsSlots {
                guard memory.allows(text: bytes.count) else { return nil }
                styled = bytes
            } else {
                guard let applied = styles.applied(to: bytes[...], knownUnits: needsHide ? nil : utf16Units) else { return nil }
                styled = applied
            }
            document = SvgDocument(styled, limit: memory.limit.map { $0 / 2 })
        } else {
            guard memory.allows(text: needsSlots ? bytes.count : utf16Units) else { return nil }
            document.finish()
        }
        memory.isExceeded = memory.isExceeded || document.memory.isExceeded
        guard !memory.isExceeded, document.width >= 1, document.height >= 1 else { return nil }
        size = CGSize(width: CGFloat(document.width), height: CGFloat(document.height))
        shapes = document.shapes
    }

    private static func hideSlots(_ bytes: inout [UInt8]) {
        guard let start = bytes[...].range(of: "<g id=\"giftpatterns\"")?.lowerBound, let end = bytes[start...].range(of: "</g>")?.upperBound else { return }
        let group = bytes[start ..< end], longColor = "fill=\"#ff00ff\"".utf8, shortColor = "fill=\"#f0f\"".utf8, none = "fill=\"none\"".utf8
        var hidden: [UInt8] = [], index = start
        hidden.reserveCapacity(end - start)
        while index < end {
            if group[index] | 32 == UInt8(ascii: "f") {
                if group.starts(longColor, at: index, ignoresCase: true) {
                    hidden.append(contentsOf: none)
                    index += longColor.count
                    continue
                } else if group.starts(shortColor, at: index, ignoresCase: true) {
                    hidden.append(contentsOf: none)
                    index += shortColor.count
                    continue
                }
            }
            hidden.append(group[index])
            index += 1
        }
        bytes.replaceSubrange(start ..< end, with: hidden)
    }

    func draw<Canvas: SvgPathDrawing>(on canvas: Canvas, ink: (_ alpha: CGFloat, _ isStroke: Bool) -> Void) {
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

    func recorded(width: Int32, height: Int32) -> [UInt8] {
        var total = 8
        for shape in shapes {
            if shape.hasFill {
                total &+= 4
                var hasClosed = false
                for path in shape.paths {
                    total &+= 9 &+ ((path.points.count &- 2) / 6) &* 25
                    if path.isClosed, !hasClosed { hasClosed = true; total &+= 9 }
                }
            }
            if shape.hasStroke {
                total &+= 12
                for path in shape.paths { total &+= 11 &+ ((path.points.count &- 2) / 6) &* 25 &+ (path.isClosed ? 1 : 0) }
            }
        }
        var bytes = [UInt8](repeating: 0, count: total), pos = 0
        @inline(__always) func putByte(_ value: UInt8) { bytes[pos] = value; pos &+= 1 }
        @inline(__always) func putWord(_ value: UInt32) {
            bytes[pos] = UInt8(truncatingIfNeeded: value)
            bytes[pos &+ 1] = UInt8(truncatingIfNeeded: value >> 8)
            bytes[pos &+ 2] = UInt8(truncatingIfNeeded: value >> 16)
            bytes[pos &+ 3] = UInt8(truncatingIfNeeded: value >> 24)
            pos &+= 4
        }
        @inline(__always) func trace(_ points: [Float]) {
            putByte(4); putWord(points[0].bitPattern); putWord(points[1].bitPattern)
            var index = 2
            let count = points.count
            while index < count {
                putByte(6)
                putWord(points[index].bitPattern); putWord(points[index &+ 1].bitPattern)
                putWord(points[index &+ 2].bitPattern); putWord(points[index &+ 3].bitPattern)
                putWord(points[index &+ 4].bitPattern); putWord(points[index &+ 5].bitPattern)
                index &+= 6
            }
        }
        putWord(UInt32(bitPattern: width)); putWord(UInt32(bitPattern: height))
        for shape in shapes {
            let alpha = UInt8(max(0, min(255, CGFloat(shape.opacity) * 255)))
            if shape.hasFill {
                putByte(1); putByte(alpha); putByte(3)
                var isOpen = true
                for path in shape.paths {
                    trace(path.points)
                    if path.isClosed, isOpen {
                        isOpen = false
                        putByte(5); putWord(shape.paths[0].points[0].bitPattern); putWord(shape.paths[0].points[1].bitPattern)
                    }
                }
                putByte(shape.isEvenOdd ? 8 : 9)
            }
            if shape.hasStroke {
                putByte(2); putByte(alpha); putWord(shape.miterLimit.bitPattern); putWord(shape.strokeWidth.bitPattern); putByte(shape.cap); putByte(shape.join)
                for path in shape.paths {
                    putByte(3); trace(path.points)
                    if path.isClosed { putByte(7) }
                    putByte(10)
                }
            }
        }
        return bytes
    }

    private static func trace<Canvas: SvgPathDrawing>(_ path: SvgPath, on canvas: Canvas) {
        let points = path.points
        canvas.move(to: point(points, 0))
        var index = 2
        let count = points.count
        while index < count {
            canvas.curve(point(points, index), point(points, index + 2), to: point(points, index + 4))
            index += 6
        }
    }

    private static func point(_ points: [Float], _ index: Int) -> CGPoint { CGPoint(x: CGFloat(points[index]), y: CGFloat(points[index + 1])) }
}
