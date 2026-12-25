import LoomCore
import PlatformServices

public enum ScrambledText {
    public static let all: [String] = ["ᔑ", "ʖ", "ᓵ", "↸", "ᒷ", "⎓", "⊣", "⍑", "╎", "⋮", "ꖌ", "ꖎ", "ᒲ", "リ", "ᑑ", "∷", "ᓭ", "ℸ", "⚍", "⍊", "∴", "⨅", "⟟", "⟒", "⏃", "⋏", "⍜", "⌇", "⊑", "⍀", "⟊", "☊"]

    public static let drawable: [String] = {
        let available = all.filter(Platform.current.fonts.typeface(named: nil, size: LoomFont.systemFontSize).renders)
        return available.isEmpty ? ["∴", "⋮", "∷"] : available
    }()
}
