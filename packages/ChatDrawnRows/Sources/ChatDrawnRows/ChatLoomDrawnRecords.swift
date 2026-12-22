import PlatformServices; import Colors
import Foundation
import LoomCore
import LoomTelegram
import ChatCore
import TelegramTheme

public enum ChatLoomDrawnRecord {
    struct Frame: LoomEncodableRecord {
        let x, y, w, h: Double

        init(_ frame: CGRect) {
            (x, y, w, h) = (frame.minX, frame.minY, frame.width, frame.height)
        }
    }

    struct Placed<Facts: Encodable>: LoomEncodableRecord {
        let frame: CGRect
        let facts: Facts

        func encode(to encoder: any Encoder) throws {
            try Frame(frame).encode(to: encoder)
            try facts.encode(to: encoder)
        }
    }

    private struct Bubble: LoomEncodableRecord {
        let incoming, bubbled, hasBubble, above, below: Bool
        let radius, small: Double
        let tail: String
    }

    private struct Fill: Encodable { let c: String }
    private struct Mark: Encodable {
        let n: String
        let flipY: Bool?
    }

    private struct Media: Encodable { let s: String }

    private struct Part: LoomEncodableRecord {
        let s: Value
        let x, y: Double
        let r: String?
    }

    private struct Box: Encodable {
        let c: String
        let r: Double
        let bar: Value?
    }

    private struct Backdrop: Encodable {
        let assetScale: Double
        let direct, out: Bool
        let fill, fm, mask, slice: String
    }

    static func placed(_ frame: CGRect, _ facts: some Encodable) -> Value {
        Placed(frame: frame, facts: facts).loomValue
    }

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
        return Bubble(incoming: item.isIncoming, bubbled: item.isBubbled, hasBubble: item.hasBubble, above: above, below: below,
                      radius: style.radius, small: style.smallRadius, tail: style.tail.rawValue).loomValue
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
    public static func color(_ value: PlatformColor) -> Value {
        .string(ChatLoomTextBubble.color(value))
    }

    @inline(__always)
    public static func color(_ value: PlatformColor?) -> Value {
        value.map { .string(ChatLoomTextBubble.color($0)) } ?? .null
    }

    public static func rect(_ frame: CGRect) -> Value {
        Frame(frame).loomValue
    }

    public static func coloredRect(_ frame: CGRect, color: PlatformColor) -> Value {
        placed(frame, Fill(c: ChatLoomTextBubble.color(color)))
    }

    public static func backdrop(_ backdrop: ChatLoomBubbleBackdrop, fill: String, mask: String, direct: Bool, fillMode: String) -> Value {
        placed(backdrop.frame, Backdrop(assetScale: backdrop.assetScale, direct: direct, out: backdrop.outgoing,
                                        fill: fill, fm: fillMode, mask: mask, slice: backdrop.slice))
    }

    public static func mark(_ name: String, frame: CGRect, flipY: Bool? = nil) -> Value {
        placed(frame, Mark(n: name, flipY: flipY))
    }

    public static func media(_ source: String, frame: CGRect) -> Value {
        placed(frame, Media(s: source))
    }

    public static func part(_ span: Value, origin: CGPoint, region: ChatLoomTextBubble.Region? = nil) -> Value {
        Part(s: span, x: origin.x, y: origin.y, r: region?.rawValue).loomValue
    }

    public static func box(frame: CGRect, color: PlatformColor, radius: CGFloat, bar: ChatLoomReplyBar?) -> Value {
        placed(frame, Box(c: ChatLoomTextBubble.color(color), r: radius, bar: bar?.value))
    }
}

extension CGRect {
    public func roundedCenter(_ size: CGSize) -> CGRect {
        CGRect(x: minX + round((width - size.width) / 2), y: minY + round((height - size.height) / 2), width: size.width, height: size.height)
    }
}

extension Array where Element == LoomPixelImage {
    mutating func place(_ image: LoomPixelImage) -> Int {
        append(image)
        return count - 1
    }
}
