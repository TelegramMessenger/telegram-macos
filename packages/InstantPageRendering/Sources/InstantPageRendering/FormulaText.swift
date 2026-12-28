import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices

public final class FormulaText: PlatformFormulaText {
    public static func install() { Platform.formulaText = FormulaText() }

    public func width(of text: String, size: CGFloat) -> CGFloat {
        LoomTextShapers.current.clusters(of: Self.line(text), style: LoomClusterStyle(font: .systemFont(ofSize: size))).reduce(0) { $0 + $1.advance }
    }

    public func mask(of text: String, size: CGFloat, scale: CGFloat, x: CGFloat, color: PlatformColor) -> PlatformTextMask? {
        let line = Self.line(text), font = LoomFont.systemFont(ofSize: size)
        #if !os(macOS)
        if let backend = LoomPictureBackends.current as? LoomContextPictureBackend,
           LoomTextShapers.current.clusters(of: line, style: LoomClusterStyle(font: font)).contains(where: \.hasColor),
           let layout = LoomCoreTextBackend.Label(line, font: font, color: color.cgColor).layout(width: .greatestFiniteMagnitude),
           let baseline = layout.origins.first, layout.size.width * layout.size.height * scale * scale <= 4_194_304,
           let left = Int(exactly: ((x - baseline.x) * scale).rounded()), let top = Int(exactly: (-baseline.y * scale).rounded()),
           let image = backend.image(of: layout, in: CGRect(origin: .zero, size: layout.size), scale: scale),
           let pixels = PlatformImage(image).pixels {
            return PlatformTextMask(x: left, y: top,
                                    width: image.width, height: image.height, bytes: Array(pixels.premultipliedRGBA), isRGBA: true)
        }
        #endif
        return LoomTextShapers.current.mask(of: line, font: font, scale: scale, x: x).map {
            PlatformTextMask(x: $0.x, y: $0.y, width: $0.width, height: $0.height, bytes: $0.bytes)
        }
    }

    public func readsRightToLeft(_ text: String) -> Bool {
        LoomTextShapers.current.readingParts(of: Self.line(text)).contains { $0.level % 2 == 1 }
    }

    private static func line(_ text: String) -> String { String(text.map { $0.isNewline ? " " : $0 }) }
}
