import Foundation
import LoomCore
import LoomUI

extension LoomCaptionSurface {
    func concealed(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape) -> [(range: NSRange, rect: CGRect)] {
        let ranges = shape.lines.flatMap { line in content.spoilers.compactMap { $0.intersection(line.range) } }
        return zip(ranges, spoilerRects).map { (range: $0.0, rect: $0.1) }
    }

    public func value(_ content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape,
                      emojiId: (Any) -> String?) -> (layout: LoomHostTextLayout?, codeHeaders: [(frame: CGRect, text: String)]) {
        guard let hosted else { return (nil, []) }
        let size = hosted.size
        let bounds = CGRect(origin: .zero, size: size)
        let spoilerBounds = CGRect(x: 0, y: 0, width: size.width + 4, height: size.height + 6)
        let headers = codeHeaders.compactMap { header -> (frame: CGRect, text: String)? in
            let frame = header.rect.intersection(bounds)
            guard !frame.isEmpty else { return nil }
            return (frame, content.codeText(from: header.firstLine))
        }
        let spoilers = concealed(content, shape: shape).filter { !$0.rect.isEmpty }
        let layout = LoomHostTextLayout(lines: hosted.lines, origins: hosted.origins,
            size: size, lineHeight: hosted.lineHeight, string: content.shaped.string, paletteIdentity: 0, supported: true,
            links: hosted.links, fills: hosted.fills,
            spoilers: spoilers, decoration: hosted.decoration, spoilerMaskBounds: spoilerBounds)
        let emojis: [(range: NSRange, id: String, rect: CGRect)] = content.marks.compactMap { mark in
            guard let id = emojiId(mark.value),
                  let rect = layout?.embeddedRect(for: mark.range), rect.width > 10 else { return nil }
            return (mark.range, id, rect)
        }
        guard let layout, !emojis.isEmpty else { return (layout, headers) }
        let marked = LoomHostTextLayout(lines: layout.lines, origins: layout.origins, size: layout.size, lineHeight: layout.lineHeight,
                                        string: content.shaped.string, paletteIdentity: 0, supported: true, links: layout.links,
                                        fills: layout.fills, spoilers: spoilers, emojis: emojis,
                                        decoration: layout.decoration, spoilerMaskBounds: spoilerBounds)
        return (marked, headers)
    }
}
