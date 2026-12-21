import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI

enum LoomContextInkDrawing {
    static func document(_ id: String) -> Document? {
        try? LoomScreenSource.bundled(id: id, bundle: .module).bundledDocument()
    }
}

public final class QuoteFadeInk {
    private static let document = LoomContextInkDrawing.document("input.quote-fade.ink")

    public let rect: CGRect
    public let ink: LoomContextInk

    public init?(size: CGSize, origin: CGFloat) {
        guard let document = Self.document, size.width > 0, size.height > 0 else { return nil }
        rect = CGRect(origin: .zero, size: size)
        ink = LoomContextInk(document: document)
        ink.prepare(state: ["size": .list([.double(Double(size.width)), .double(Double(size.height))]), "origin": .double(Double(origin))],
                    size: size, theme: .light)
    }
}

public final class CaptionBlocksInk {
    private static let document = LoomContextInkDrawing.document("input.caption-blocks.ink")
    private static let headerFont = "captionBlockHeader"
    private static let fallbackHeaderFont = NSFont.systemFont(ofSize: 13, weight: .medium)
    private static let quoteIcon = LoomImageNames.named("Icon_Quote")?.precomposed()
    private static let copyIcon = LoomImageNames.named("Icon_CopyCode")?.precomposed()
    private static let theme: LoomTheme = {
        var theme = LoomTheme.light
        theme.images = { name in
            switch name {
            case "icon.quote": return quoteIcon
            case "icon.copyCode": return copyIcon
            default: return nil
            }
        }
        return theme
    }()

    public let ink: LoomContextInk

    public init?(blocks: [(frame: CGRect, data: TextViewBlockQuoteData)], size: CGSize) {
        guard let document = Self.document, !blocks.isEmpty else { return nil }
        var headerFont: NSFont?
        let records = blocks.enumerated().map { index, block -> Value in
            let colors = block.data.colors
            let header = block.data.header.map { layout -> Value in
                let label = layout.label
                if headerFont == nil { headerFont = label.firstFont }
                let font = headerFont ?? Self.fallbackHeaderFont
                let color = label.firstColor ?? colors.main
                return .record(["title": .string(label.string), "color": Self.hex(color),
                                "width": .double(Double(layout.size.width)), "height": .double(Double(layout.size.height)),
                                "ascent": .double(Double(font.ascender)), "descent": .double(Double(-font.descender))])
            }
            return .record([
                "id": .int(index), "x": .double(Double(block.frame.minX)), "y": .double(Double(block.frame.minY)),
                "width": .double(Double(block.frame.width)), "height": .double(Double(block.frame.height)),
                "code": .bool(block.data.isCode), "main": Self.hex(colors.main),
                "secondary": colors.secondary.map(Self.hex) ?? .null, "tertiary": colors.tertiary.map(Self.hex) ?? .null,
                "secondaryAlpha": colors.secondary.map { .double(Double($0.alphaComponent)) } ?? .null,
                "header": header ?? .null,
            ])
        }
        ink = LoomContextInk(document: document)
        ink.prepare(state: [
            "blocks": .list(records),
            "icons": .record(["quote": Self.iconSize(Self.quoteIcon), "copy": Self.iconSize(Self.copyIcon)]),
            "size": .list([.double(Double(size.width)), .double(Double(size.height))]),
        ], size: size, theme: Self.theme, fonts: [Self.headerFont: headerFont ?? Self.fallbackHeaderFont])
    }

    private static func hex(_ color: NSColor) -> Value {
        .string(color.loomSRGBHex(uppercase: false))
    }

    private static func iconSize(_ image: CGImage?) -> Value {
        let size = image?.backingSize ?? .zero
        return .record(["w": .double(Double(size.width)), "h": .double(Double(size.height))])
    }
}
