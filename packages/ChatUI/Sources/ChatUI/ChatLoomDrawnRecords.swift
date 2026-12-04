import AppKit
import LoomCore
import TGUIKit

enum ChatLoomDrawnRecord {
    static let markShape = LoomShape.of(sorted: ["h", "n", "w", "x", "y"])
    static let mediaShape = LoomShape.of(sorted: ["h", "s", "w", "x", "y"])
    static let partShape = LoomShape.of(sorted: ["s", "x", "y"])
    static let boxShape = LoomShape.of(sorted: ["bh", "bi", "bw", "bx", "by", "c", "h", "r", "w", "x", "y"])
    static let backdropShape = LoomShape.of(sorted: ["assetScale", "direct", "fill", "fm", "h", "mask", "slice", "w", "x", "y"])
    static let rectShape = LoomShape.of(sorted: ["h", "w", "x", "y"])
    static let coloredRectShape = LoomShape.of(sorted: ["c", "h", "w", "x", "y"])

    @inline(__always)
    static func validRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width > 0 && rect.height > 0
    }

    @inline(__always)
    static func validNonNegativeRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width >= 0 && rect.height >= 0
    }

    @inline(__always)
    static func measured(_ layout: TextViewLayout, requireZeroInsets: Bool = false) -> CGSize? {
        let size = layout.layoutSize
        guard !layout.lines.isEmpty, size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite,
              !requireZeroInsets || layout.layoutInsets == .zero else { return nil }
        return size
    }

    @inline(__always)
    static func number(_ value: CGFloat) -> Value {
        .double(Double(value))
    }

    @inline(__always)
    static func color(_ value: NSColor) -> Value {
        .string(ChatLoomTextBubble.color(value))
    }

    @inline(__always)
    static func color(_ value: NSColor?) -> Value {
        value.map { .string(ChatLoomTextBubble.color($0)) } ?? .null
    }

    @inline(__always)
    static func rect(_ frame: CGRect) -> Value {
        .record(LoomRecord(shape: rectShape, values: [
            number(frame.height), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    static func coloredRect(_ frame: CGRect, color fillColor: NSColor) -> Value {
        .record(LoomRecord(shape: coloredRectShape, values: [
            color(fillColor), number(frame.height), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    static func backdrop(_ backdrop: ChatLoomBubbleBackdrop, fill: String, mask: String, direct: Bool, fillMode: String) -> Value {
        .record(LoomRecord(shape: backdropShape, values: [
            number(backdrop.assetScale), .bool(direct), .string(fill), .string(fillMode),
            number(backdrop.frame.height), .string(mask), .string(backdrop.slice),
            number(backdrop.frame.width), number(backdrop.frame.minX), number(backdrop.frame.minY)
        ]))
    }

    @inline(__always)
    static func mark(_ name: Value, frame: CGRect) -> Value {
        .record(LoomRecord(shape: markShape, values: [
            number(frame.height), name, number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    static func mark(_ name: String, frame: CGRect) -> Value {
        mark(.string(name), frame: frame)
    }

    @inline(__always)
    static func media(_ source: String, frame: CGRect) -> Value {
        .record(LoomRecord(shape: mediaShape, values: [
            number(frame.height), .string(source), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    static func partRecord(_ span: Value, origin: CGPoint) -> LoomRecord {
        LoomRecord(shape: partShape, values: [span, number(origin.x), number(origin.y)])
    }

    @inline(__always)
    static func part(_ span: Value, origin: CGPoint) -> Value {
        .record(partRecord(span, origin: origin))
    }

    @inline(__always)
    static func box(frame: CGRect, color fillColor: NSColor, radius: CGFloat, barName: Value, barFrame bar: CGRect) -> Value {
        .record(LoomRecord(shape: boxShape, values: [
            number(bar.height), barName, number(bar.width), number(bar.minX), number(bar.minY),
            color(fillColor), number(frame.height), number(radius), number(frame.width),
            number(frame.minX), number(frame.minY)
        ]))
    }
}
