import InstantPageCore; import LoomUI; import LoomCore; import Foundation; import Colors
import Postbox
import TelegramCore
import DocumentXPC
import PlatformServices
#if canImport(MacPixels)
import MacPixels
#endif

final class InstantPageFormulaMedia: EngineCustomMedia, InstantPageStoredFormula {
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

    func attachment(fontSize: CGFloat, textColor: PlatformColor) -> InstantPageMathAttachment? {
        guard let color = DocumentFormulaColor(textColor) else { return nil }
        guard let value = raster?.presentation(fontSize: Double(fontSize), color: color), let pixels = value.image.makeImage()?.cgImage else { return nil }
        let size = CGSize(width: value.width, height: value.height)
        let image = LoomImage(pixels, size: size)
        let rendered = InstantPageMathRenderResult(image: image, size: size, width: size.width, ascent: CGFloat(value.ascent), descent: CGFloat(value.descent))
        return InstantPageMathAttachment(rendered: rendered)
    }
}

public extension LoomImage {
    static func formula(_ drawing: PlatformFormulaDrawing, color: PlatformColor) -> LoomImage? {
        guard let ink = DocumentFormulaColor(color),
              let pixels = drawing.raster(scale: System.backingScale, color: PlatformColor(red: ink.red, green: ink.green, blue: ink.blue, alpha: ink.alpha))?.cgImage else { return nil }
        return LoomImage(pixels, size: drawing.size)
    }
}

private extension DocumentFormulaColor {
    init?(_ color: PlatformColor) {
        #if canImport(CoreGraphics)
        guard let converted = color.cgColor.converted(to: CGColorSpaceCreateDeviceRGB(), intent: .defaultIntent, options: nil), let components = converted.components, components.count == 4 else { return nil }
        self.init(red: Double(components[0]), green: Double(components[1]), blue: Double(components[2]), alpha: Double(components[3]))
        #else
        let color = color.sRGB
        self.init(red: Double(color.redComponent), green: Double(color.greenComponent), blue: Double(color.blueComponent), alpha: Double(color.alpha))
        #endif
    }
}
