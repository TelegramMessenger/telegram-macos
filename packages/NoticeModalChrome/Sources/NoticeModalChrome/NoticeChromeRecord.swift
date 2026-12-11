import ColorPalette
import LoomCore
import TelegramTheme
import TGUIKit

public enum NoticeChromeRecord {
    public static func fields(colors: ColorPalette, forceDark: Bool) -> [String: Value] {
        [
            "isDark": .bool(colors.isDark),
            "forceDark": .bool(forceDark),
            "tint": .string(colors.background.loomSRGBHex),
            "rim": .string(colors.text.withAlphaComponent(0.12).loomSRGBHex),
            "shadowColor": .string(colors.text.loomSRGBHex),
            "hairline": .double(Double(System.pixel)),
        ]
    }
}
