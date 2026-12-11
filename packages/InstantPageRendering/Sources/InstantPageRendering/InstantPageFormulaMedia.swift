import AppKit
import Postbox
import TelegramCore
import DocumentXPC

public func instantPageFormulaLatex(in media: Media?) -> String? {
    (media as? InstantPageFormulaMedia)?.latex
}

final class InstantPageFormulaMedia: EngineCustomMedia {
    private static let registration: Void = {
        declareEncodable(InstantPageFormulaMedia.self, f: { InstantPageFormulaMedia(decoder: $0) })
    }()

    static func register() {
        _ = registration
    }

    let id: MediaId?
    let peerIds: [PeerId] = []
    let latex: String
    private let raster: DocumentFormulaRaster?

    init(id: MediaId, latex: String, raster: DocumentFormulaRaster) {
        self.id = id
        self.latex = latex
        self.raster = raster
    }

    init(decoder: PostboxDecoder) {
        self.id = MediaId(namespace: decoder.decodeInt32ForKey("n", orElse: 0), id: decoder.decodeInt64ForKey("i", orElse: 0))
        self.latex = String(decoding: decoder.decodeStringForKey("latex", orElse: "").utf16.prefix(4096), as: UTF16.self)
        if let data = decoder.decodeBytesForKey("raster")?.makeData(), data.count <= 24 * 1024 * 1024,
           let value = try? JSONDecoder().decode(DocumentFormulaRaster.self, from: data), value.isValid {
            self.raster = value
        } else { self.raster = nil }
    }

    func encode(_ encoder: PostboxEncoder) {
        if let id {
            encoder.encodeInt32(id.namespace, forKey: "n")
            encoder.encodeInt64(id.id, forKey: "i")
        }
        encoder.encodeString(latex, forKey: "latex")
        if let raster, let data = try? JSONEncoder().encode(raster) {
            encoder.encodeBytes(MemoryBuffer(data: data), forKey: "raster")
        }
    }

    func isEqual(to other: Media) -> Bool {
        return self === other as AnyObject
    }

    func isSemanticallyEqual(to other: Media) -> Bool {
        return isEqual(to: other)
    }

    func attachment(fontSize: CGFloat, textColor: NSColor, mode: InstantPageMathMode) -> InstantPageMathAttachment? {
        guard let value = raster?.presentation(fontSize: fontSize, color: textColor) else { return nil }
        let image = NSImage(cgImage: value.image, size: value.size)
        let rendered = InstantPageMathRenderResult(image: image, size: value.size, width: value.size.width, ascent: value.ascent, descent: value.descent)
        return InstantPageMathAttachment(latex: latex, fontSize: fontSize * 1.12, textColor: textColor, mode: mode, rendered: rendered)
    }
}
