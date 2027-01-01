@_exported import CaptionText
import Colors
import Foundation
import InputView
import LoomUI
import PlatformServices
import TelegramTheme

extension LoomCaptionContent {
    public var original: NSAttributedString { source.attributed }
    public var spokenText: String { SpokenText.spokenText(text, embedded: marks.map { ($0.range, nil) }) }
}

extension LoomCaptionContent.Run {
    public var color: PlatformColor? { ink.map { PlatformColor($0) } }
}

extension LoomCaptionRuler {
    public static let native = LoomCaptionRuler(
        offset: { $0.offset(at: $1) }, index: { $0.index(at: $1) },
        pen: { $0.penOffset(flush: $1, width: $2) }
    )
}

extension LoomCaptionSurface {
    public init(content: LoomCaptionContent, shape: TextSystem.AttributedParagraphShape, presentation: Presentation,
                revealOnly: Bool = false, drawsBlockChrome: Bool = true, spoilerCanvasSize: CGSize? = nil, includesLinks: Bool = true) {
        self.init(content: content, shape: shape, includesLinks: includesLinks, ruler: .native,
                  plain: { (.normal(.text), TelegramTheme.presentation.colors.text.cgColor) }) { blocks, spoilerRects in
            let chrome = revealOnly || !drawsBlockChrome ? nil : CaptionBlocksInk(blocks: blocks, size: shape.size)
            return { ctx, pass, glyphs in
                if pass == .full, let chrome {
                    chrome.ink.draw(in: ctx, dirtyRect: ctx.boundingBoxOfClipPath, flipped: true)
                }
                ctx.saveGState()
                if revealOnly {
                    ctx.clip(to: spoilerRects)
                } else if !spoilerRects.isEmpty && (!presentation.spoilersVisible || presentation.isRevealingSpoilers) {
                    ctx.addRects(spoilerRects)
                    ctx.addRect(CGRect(origin: .zero, size: spoilerCanvasSize ?? shape.size))
                    ctx.clip(using: .evenOdd)
                }
                glyphs()
                ctx.restoreGState()
            }
        }
    }
}
