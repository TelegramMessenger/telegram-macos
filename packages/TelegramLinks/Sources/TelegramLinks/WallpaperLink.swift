import Foundation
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

private let wallpaperHexCharacters = CharacterSet(charactersIn: "#0123456789abcdef")

private func parseWallpaperLinkColor(_ value: String) -> UInt32? {
    let hex = "#" + value
    let length = hex.utf16.count
    guard (7 ... 9).contains(length),
          hex.lowercased().unicodeScalars.allSatisfy(wallpaperHexCharacters.contains) else {
        return nil
    }

    let scanner = Scanner(string: String(hex.prefix(7)))
    scanner.scanLocation = 1
    var rgb: UInt32 = 0
    guard scanner.scanHexInt32(&rgb) else {
        return nil
    }

    var alpha: UInt32 = 255
    if length == 9 {
        let scanner = Scanner(string: hex)
        scanner.scanLocation = 7
        alpha = 0
        scanner.scanHexInt32(&alpha)
    }
    return (alpha << 24) | rgb
}
