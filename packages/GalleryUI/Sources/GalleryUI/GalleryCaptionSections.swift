import Foundation
import CoreText
import InlineStickerLayer
import InputTextView
import LoomUI
import TelegramContext
import LoomAppKit; import TelegramTheme

struct GalleryCaptionSectionLayout {
    let text: LoomHostTextLayout?
    let headers: [(rect: CGRect, firstLine: NSRange)]
    let dates: [String: TextViewFormattedDateData]
    let links: [String: LoomCaptionContent.Link]

    static func linkTarget(serial: Int, _ target: String) -> String {
        "s\(serial).\(target)"
    }

    static func dateTarget(serial: Int, _ index: Int) -> String {
        "d\(serial).\(index)"
    }

    init(_ section: GalleryMessageCaption.Section, serial: Int, tint: CGColor, spoilerColor: CGColor,
         emojis: inout [String: InlineStickerItem], onReveal: @escaping () -> Void) {
        let content = section.content
        let shape = section.shape
        let paint = LoomCaptionSurface.Presentation()
        paint.spoilersVisible = true
        paint.hasSelection = section.presentation.hasSelection
        let surface = LoomCaptionSurface(content: content, shape: shape, presentation: paint, drawsBlockChrome: !section.canDisclose)
        headers = section.canDisclose ? [] : surface.codeHeaders

        var links: [String: LoomCaptionContent.Link] = [:]
        for (index, link) in content.links.enumerated() {
            links[Self.linkTarget(serial: serial, String(index))] = link
        }
        self.links = links
        var hits = content.hitLinks.map { (range: $0.range, target: Self.linkTarget(serial: serial, $0.target)) }
        var dates: [String: TextViewFormattedDateData] = [:]
        for (range, date) in content.formattedDates {
            let target = Self.dateTarget(serial: serial, dates.count)
            dates[target] = date
            hits.append((range, target))
        }
        self.dates = dates

        guard let hosted = surface.hosted, content.shaped.length > 0 else {
            text = nil
            return
        }
        var placed: [(range: NSRange, id: String, rect: CGRect)] = []
        if !content.marks.isEmpty {
            let layout = shape.blocks.isEmpty ? hosted : Self.markerLayout(content: content, shape: shape)
            for mark in content.marks {
                guard let item = mark.value as? InlineStickerItem, item.customEmojiAttribute != nil,
                      let rect = layout?.embeddedRect(for: mark.range)?.toScreenPixel, rect.width > 10 else { continue }
                let id = "galleryCaption.emoji.\(serial).\(placed.count)"
                emojis[id] = item
                placed.append((mark.range, id, rect))
            }
        }

        let spoilers: [(range: NSRange, rect: CGRect)]
        if section.presentation.spoilersVisible {
            spoilers = []
        } else {
            let ranges = shape.lines.flatMap { line in content.spoilers.compactMap { $0.intersection(line.range) } }
            spoilers = Array(zip(ranges, surface.spoilerRects)).map { (range: $0.0, rect: $0.1) }
        }

        text = LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins, size: hosted.size, lineHeight: hosted.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true, links: hits, fills: hosted.fills,
                                  spoilers: spoilers, spoilerColor: spoilerColor, emojis: placed, decoration: hosted.decoration,
                                  inlineMediaTint: tint, onSpoilerReveal: onReveal)
    }

    private static func markerLayout(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape) -> LoomHostTextLayout? {
        let origins = shape.lines.map { line in
            CGPoint(x: CGFloat(CTLineGetPenOffsetForFlush(line.line, line.flush, shape.size.width)) + line.frame.minX, y: line.frame.minY)
        }
        return LoomHostTextLayout(lines: shape.lines.map(\.line), origins: origins, size: shape.size, lineHeight: shape.lineHeight,
                                  string: content.shaped.string, paletteIdentity: 0, supported: true)
    }
}

final class GalleryCaptionImages: LoomImageSource {
    private let fallback: LoomImageSource?
    private weak var context: (any AccountContextProtocol)?
    var emojis: [String: InlineStickerItem] = [:]

    init(context: any AccountContextProtocol, fallback: LoomImageSource?) {
        self.context = context
        self.fallback = fallback
    }

    func handles(_ name: String) -> Bool {
        fallback?.handles(name) == true
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        return fallback?.loadImage(name, size: size, scale: scale, update: update)
    }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, options: LoomImageOptions, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        guard let fallback else { return nil }
        return fallback.appliesTransforms(name) ? fallback.loadImage(name, size: size, scale: scale, options: options, update: update) : fallback.loadImage(name, size: size, scale: scale, update: update)
    }

    func appliesTransforms(_ name: String) -> Bool {
        fallback?.appliesTransforms(name) == true
    }

    func imageSize(_ name: String, scale: CGFloat) -> CGSize? {
        return fallback?.imageSize(name, scale: scale)
    }

    func inlineMedia(_ id: String, size: CGSize, tint: CGColor) -> LoomInlineMedia? {
        guard let source = emojis[id] else { return fallback?.inlineMedia(id, size: size, tint: tint) }
        guard let context else { return nil }
        return LoomAnimatedEmoji.make(source, size: size, tint: tint, context: context)
    }
}

extension VideoCaptionTiming {
    convenience init() {
        self.init { text, fontSize in
            let font = CTFontCreateUIFontForLanguage(.emphasizedSystem, fontSize, nil) ?? CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
            let line = LoomCoreTextBackend.line(text, coreFont: font)
            return Line(width: CTLineGetTypographicBounds(line, nil, nil, nil)) { index in
                Double(CTLineGetOffsetForStringIndex(line, index, nil))
            }
        }
    }
}
