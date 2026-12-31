import Foundation
import LoomCore
import LoomUI

public enum LoomCaptionTarget {
    case date(TextViewFormattedDateData)
    case link(LoomCaptionContent.Link)
}

public struct LoomStoryCaptionFold {
    public static let sideInsets: CGFloat = 20
    public static let foldedLines = 2

    public let shape: TextSystem.AttributedParagraphShape
    public let overflows: Bool
    public let more: (content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape)?

    public init(_ content: LoomCaptionContent, width: CGFloat, revealed: Bool, more label: () -> LoomCaptionContent) {
        let width = width - Self.sideInsets
        let lineLimit = revealed ? nil : Self.foldedLines
        let full = content.measure(width: width, lineLimit: lineLimit)
        overflows = full.truncated
        if full.truncated, !revealed {
            let moreContent = label()
            let moreShape = moreContent.measure(width: .greatestFiniteMagnitude, lineLimit: nil)
            shape = content.measure(width: width, lineLimit: lineLimit, reserve: moreShape.size.width)
            more = (moreContent, moreShape)
        } else {
            shape = full
            more = nil
        }
    }

    public func moreRecord(_ text: Value) -> Value {
        guard let more else { return .null }
        return .record(["text": text, "w": .double(Double(more.shape.size.width)), "h": .double(Double(more.shape.size.height)), "rtl": .bool(shape.lines.last?.isRightToLeft == true)])
    }
}

public struct LoomStoryCaptionRepost {
    public let name: String
    public let channel: Bool
    public let group: Bool
    public private(set) var text: String
    public private(set) var textVisible: Bool

    public init(name: String, channel: Bool, group: Bool, placeholder: String, loadsText: Bool) {
        self.name = name
        self.channel = channel
        self.group = group
        text = placeholder
        textVisible = loadsText
    }

    public mutating func load(_ loaded: String?) {
        if let loaded { text = loaded }
        textVisible = loaded?.isEmpty == false
    }

    public var record: Value {
        .record([
            "name": .string(name),
            "channel": .bool(channel),
            "group": .bool(group),
            "text": .string(text),
            "textVisible": .bool(textVisible)
        ])
    }
}

open class LoomStoryCaptionState {
    public private(set) var content: LoomCaptionContent?
    public private(set) var paint = LoomCaptionSurface.Presentation()
    public private(set) var revealed = false
    public private(set) var animated = false
    public private(set) var serial = 0
    public private(set) var appear = false
    public private(set) var links: [String: LoomCaptionContent.Link] = [:]
    public private(set) var emojis: [AnyObject] = []
    public var width: CGFloat = -1
    public var repost: LoomStoryCaptionRepost?
    private var lineCount = -1
    private var headers: [(rect: CGRect, firstLine: NSRange)] = []

    public init() {}

    public func show(_ content: LoomCaptionContent, revealed: Bool, animated: Bool) {
        if self.content?.isEqual(to: content) != true {
            self.content = content
            paint = LoomCaptionSurface.Presentation()
            lineCount = -1
        }
        self.revealed = revealed
        self.animated = animated
    }

    public func clear() {
        content = nil
        lineCount = -1
        animated = false
    }

    public func removeTargets() {
        links = [:]
        headers = []
        emojis = []
    }

    public func settle(_ shape: TextSystem.AttributedParagraphShape) {
        guard shape.lines.count != lineCount else { return }
        lineCount = shape.lines.count
        serial += 1
        appear = animated
    }

    public func layout(_ content: LoomCaptionContent, surface: LoomCaptionSurface, tint: LoomColor,
                       spoilerColor: LoomColor, snap: (CGRect) -> CGRect, emoji: (Any) -> (source: String, registration: AnyObject)?) -> LoomHostTextLayout? {
        var links: [String: LoomCaptionContent.Link] = [:]
        for (index, link) in content.links.enumerated() {
            links[String(index)] = link
        }
        self.links = links
        headers = surface.codeHeaders
        guard let hosted = surface.hosted, content.shaped.length > 0 else { emojis = []; return nil }
        var placed: [(range: NSRange, id: String, rect: CGRect)] = []
        var registrations: [AnyObject] = []
        for mark in content.marks {
            guard let rect = hosted.embeddedRect(for: mark.range).map(snap), rect.width > 10, let frame = emoji(mark.value) else { continue }
            registrations.append(frame.registration)
            placed.append((mark.range, frame.source, rect))
        }
        emojis = registrations
        let paint = self.paint
        return LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true, links: content.hitLinks, fills: hosted.fills,
                                  spoilers: paint.spoilersVisible ? [] : surface.spoilers, spoilerColor: spoilerColor, emojis: placed,
                                  decoration: hosted.decoration, inlineMediaTint: tint, onSpoilerReveal: { paint.spoilersVisible = true })
    }

    public func fields(_ fold: LoomStoryCaptionFold, text: Value, more: Value, spoken: String) -> LoomRecord {
        let headers: [Value] = headers.enumerated().map { index, header in
            .record(["index": .int(index), "x": .double(Double(header.rect.minX)), "y": .double(Double(header.rect.minY)),
                     "w": .double(Double(header.rect.width)), "h": .double(Double(header.rect.height))])
        }
        return [
            "on": .bool(true), "revealed": .bool(revealed), "animated": .bool(animated),
            "overflows": .bool(fold.overflows), "serial": .int(serial), "appear": .bool(appear),
            "textW": .double(Double(fold.shape.size.width)), "textH": .double(Double(fold.shape.size.height)),
            "text": text, "more": more, "headers": .list(headers), "spoken": .string(spoken),
            "repost": repost?.record ?? .null,
        ]
    }

    public var emptyFields: LoomRecord {
        ["on": .bool(false), "animated": .bool(animated), "repost": repost?.record ?? .null]
    }

    public func target(_ id: String) -> LoomCaptionTarget? {
        guard let link = links[id] else { return nil }
        return (link.value as? TextViewFormattedDateData).map { .date($0) } ?? .link(link)
    }

    public func codeText(at index: Int) -> String? {
        guard headers.indices.contains(index) else { return nil }
        return content?.codeText(from: headers[index].firstLine)
    }
}
