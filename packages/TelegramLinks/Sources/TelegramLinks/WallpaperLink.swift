import Foundation
import Strings
import TelegramCore

public enum ParsedWallpaperLink {
    case slug(String, WallpaperSettings)
    case gradient(Int64?, [UInt32], WallpaperSettings)
}

func wallpaperLinkColors(_ value: String) -> [UInt32] {
    let components = value.components(separatedBy: "~")
    if components.count > 1 {
        return components.compactMap(parseWallpaperLinkColor)
    }
    let hyphenated = value.components(separatedBy: "-")
    guard hyphenated.count <= 2 else {
        return []
    }
    return hyphenated.compactMap(parseWallpaperLinkColor)
}

private func parseWallpaperLinkColor(_ value: String) -> UInt32? {
    HexColorLiteral.rgba("#" + value).map { ($0 & 0xff) << 24 | $0 >> 8 }
}
