import Colors
import Foundation
import LoomCore
import LoomUI
import PlatformServices
import RichTextEditorCore

@available(macOS 12, *)
extension RGBAColor {
    var platformColor: PlatformColor { PlatformColor(red: red, green: green, blue: blue, alpha: alpha) }
}

extension PlatformColor {
    var rgba: RGBAColor {
        let color = sRGB
        return RGBAColor(red: color.redComponent, green: color.greenComponent, blue: color.blueComponent, alpha: color.alphaComponent)
    }

    public static func system(_ color: PlatformSystemColor) -> PlatformColor { Platform.current.application.systemColor(color, appearance: nil) }
}

extension LoomFont {
    static let editorDefault = LoomFont.systemFont(ofSize: 16)
    var hasColorGlyphs: Bool { Platform.current.textStyles.isColorGlyphFont(self) }

    func styled(bold: Bool? = nil, italic: Bool? = nil, weight: LoomFontWeight? = nil) -> LoomFont {
        .attribute(Platform.current.textStyles.font(self, bold: bold, italic: italic, weight: weight?.rawValue)) ?? self
    }
}

@available(macOS 12, *)
enum FontResolver {
    static func font(family: String?, size: CGFloat, bold: Bool, italic: Bool, serif: Bool = false, weight: LoomFontWeight = .regular) -> LoomFont {
        let system = LoomFont.systemFont(ofSize: size, weight: serif && !bold && !italic ? weight : .regular)
        let base = family.flatMap { LoomFont.named($0, size: size) } ?? (serif ? system.designed("serif", size: size) : system)
        return base.styled(bold: bold ? true : nil, italic: italic ? true : nil, weight: weight == .regular ? nil : weight)
    }
}
