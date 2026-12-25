import ColorPalette
import Foundation
import LoomCore
import LoomTelegram
import LoomUI

public extension LoomTheme {
    static func telegram(_ colors: ColorPalette, nextIcon: LoomPixelImage?, images extra: @escaping (String) -> LoomPixelImage? = { _ in nil }) -> LoomTheme {
        var cg = colors.documentColors.mapValues(\.cgColor)
        LoomSkinThemeKeys.complete(&cg, dark: colors.isDark)
        let fonts: [String: (CGFloat, String)] = [
            "largeTitle": (18, "semibold"), "title": (15, "medium"), "title2": (14, "medium"), "headline": (13, "medium"),
            "body": (13, "regular"), "row": (14, "regular"), "callout": (12, "regular"), "subheadline": (12, "regular"),
            "caption": (11.5, "regular"), "footnote": (11, "regular"),
        ]
        return LoomTheme(colors: cg, fontSizes: fonts, isDark: colors.isDark, images: { name in
            name == "next" ? nextIcon : extra(name)
        })
    }
}
