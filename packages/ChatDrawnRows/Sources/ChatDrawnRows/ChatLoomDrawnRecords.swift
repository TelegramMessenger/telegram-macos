import AppKit
import LoomCore
import ChatCore
import TelegramTheme

public enum ChatLoomDrawnRecord {
    public static let markShape = LoomShape.of(sorted: ["h", "n", "w", "x", "y"])
    public static let mediaShape = LoomShape.of(sorted: ["h", "s", "w", "x", "y"])
    public static let partShape = LoomShape.of(sorted: ["s", "x", "y"])
    public static let boxShape = LoomShape.of(sorted: ["bar", "c", "h", "r", "w", "x", "y"])
    public static let backdropShape = LoomShape.of(sorted: ["assetScale", "direct", "fill", "fm", "h", "mask", "out", "slice", "w", "x", "y"])
    public static let rectShape = LoomShape.of(sorted: ["h", "w", "x", "y"])
    public static let coloredRectShape = LoomShape.of(sorted: ["c", "h", "w", "x", "y"])

    public static func bubbleFacts(_ item: ChatHistoryMessageRow) -> Value {
        let above: Bool
        let below: Bool
        switch item.itemType {
        case let .Short(_, _, header):
            above = header == .short
            below = true
        case let .Full(_, _, header):
            above = header == .short
            below = false
        }
        let style = MessageBubbleShape.current
        return .record([
            "incoming": .bool(item.isIncoming), "bubbled": .bool(item.isBubbled), "hasBubble": .bool(item.hasBubble),
            "above": .bool(above), "below": .bool(below), "radius": number(style.radius),
            "small": number(style.smallRadius), "tail": .string(style.tail.rawValue)
        ])
    }

    @inline(__always)
    public static func validRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width > 0 && rect.height > 0
    }

    @inline(__always)
    public static func validNonNegativeRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.maxX.isFinite && rect.maxY.isFinite && rect.width >= 0 && rect.height >= 0
    }

    @inline(__always)
    public static func measured(_ layout: ChatDrawnSelectableText) -> CGSize? {
        let size = layout.layoutSize
        guard layout.lineCount > 0, size.width > 0, size.height > 0, size.width.isFinite, size.height.isFinite else { return nil }
        return size
    }

    @inline(__always)
    public static func number(_ value: CGFloat) -> Value {
        .double(Double(value))
    }

    @inline(__always)
    public static func color(_ value: NSColor) -> Value {
        .string(ChatLoomTextBubble.color(value))
    }

    @inline(__always)
    public static func color(_ value: NSColor?) -> Value {
        value.map { .string(ChatLoomTextBubble.color($0)) } ?? .null
    }

    @inline(__always)
    public static func rect(_ frame: CGRect) -> Value {
        .record(LoomRecord(shape: rectShape, values: [
            number(frame.height), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    public static func coloredRect(_ frame: CGRect, color fillColor: NSColor) -> Value {
        .record(LoomRecord(shape: coloredRectShape, values: [
            color(fillColor), number(frame.height), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    public static func backdrop(_ backdrop: ChatLoomBubbleBackdrop, fill: String, mask: String, direct: Bool, fillMode: String) -> Value {
        .record(LoomRecord(shape: backdropShape, values: [
            number(backdrop.assetScale), .bool(direct), .string(fill), .string(fillMode),
            number(backdrop.frame.height), .string(mask), .bool(backdrop.outgoing), .string(backdrop.slice),
            number(backdrop.frame.width), number(backdrop.frame.minX), number(backdrop.frame.minY)
        ]))
    }

    @inline(__always)
    public static func mark(_ name: Value, frame: CGRect) -> Value {
        .record(LoomRecord(shape: markShape, values: [
            number(frame.height), name, number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    public static func mark(_ name: String, frame: CGRect) -> Value {
        mark(.string(name), frame: frame)
    }

    @inline(__always)
    public static func media(_ source: String, frame: CGRect) -> Value {
        .record(LoomRecord(shape: mediaShape, values: [
            number(frame.height), .string(source), number(frame.width), number(frame.minX), number(frame.minY)
        ]))
    }

    @inline(__always)
    public static func partRecord(_ span: Value, origin: CGPoint) -> LoomRecord {
        LoomRecord(shape: partShape, values: [span, number(origin.x), number(origin.y)])
    }

    @inline(__always)
    public static func part(_ span: Value, origin: CGPoint) -> Value {
        .record(partRecord(span, origin: origin))
    }

    @inline(__always)
    public static func box(frame: CGRect, color fillColor: NSColor, radius: CGFloat, bar: ChatLoomReplyBar?) -> Value {
        .record(LoomRecord(shape: boxShape, values: [
            bar?.value ?? .null,
            color(fillColor), number(frame.height), number(radius), number(frame.width),
            number(frame.minX), number(frame.minY)
        ]))
    }
}

extension CGRect {
    public func roundedCenter(_ size: CGSize) -> CGRect {
        CGRect(x: minX + round((width - size.width) / 2), y: minY + round((height - size.height) / 2), width: size.width, height: size.height)
    }
}

extension Array where Element == CGImage {
    mutating func place(_ image: CGImage) -> Int {
        append(image)
        return count - 1
    }
}
