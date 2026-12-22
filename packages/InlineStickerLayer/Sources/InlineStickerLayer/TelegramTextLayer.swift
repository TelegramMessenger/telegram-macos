#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation
import LoomCore
import InputView
import LoomUI
import TelegramTheme

public final class TelegramTextLayer: LoomDocumentLayer {
    private static let document = bundledStatusDocument("inline.paragraph")
    private static let keys = Set((TextInputAttributes.allAttributes + [TextInputAttributes.embedded, .link]).map(\.rawValue))
    private let registry = LoomHostText(limit: 1, keepsTextForRegistration: false)
    public private(set) var text: TelegramTextLayout?
    public var textSize: CGSize = .zero {
        didSet {
            if textSize != oldValue { bind() }
        }
    }

    public override var contentsScale: CGFloat {
        didSet {
            if contentsScale != oldValue { bind() }
        }
    }

    public func update(_ text: TelegramTextLayout?) {
        self.text = text
        let size = text?.size ?? .zero
        if size == textSize { bind() } else { textSize = size }
    }

    private func bind() {
        guard let document = Self.document, let text, !text.lines.isEmpty else {
            host = nil
            registry.removeAll()
            return
        }
        let origins = text.glyphOrigins(drawingSize: textSize)
        let marks: [Value] = text.shape.decorations.map { mark in
            ["origin": .double(origins[mark.line].x), "baseline": .double(text.lines[mark.line].frame.minY),
             "strike": .bool(mark.kind == .strikethrough), "x": .double(mark.frame.minX),
             "width": .double(mark.frame.width), "height": .double(mark.frame.height),
             "ink": mark.color.map { .string(loomHexColor($0)) } ?? .null]
        }
        guard let layout = LoomHostTextLayout(lines: text.lines.map(\.line), origins: origins, size: textSize,
            lineHeight: text.shape.lineHeight, string: text.label.string, paletteIdentity: 0, supported: true,
            vouchedKeys: Self.keys) else {
            host = nil
            return
        }
        let generation = registry.register("paragraph", layout.withFixedColors())
        let spans = LoomHostText.spans(id: "paragraph", generation: generation, text: text.label.string)
        if host == nil {
            host = LoomArtwork.host("inline.paragraph", document: document, state: [:], size: textSize, scale: contentsScale,
                rendersInitially: false, hostTextRegistry: registry)
        }
        host?.set("spans", spans)
        host?.set("marks", .list(marks))
        host?.set("backing", .double(contentsScale))
        host?.size = textSize
        host?.updateNow()
    }
}
