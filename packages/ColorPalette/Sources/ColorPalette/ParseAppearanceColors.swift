import Foundation
import Colors
import PlatformServices
import Strings

private let paletteSizeLimit = 1024 * 1024
private let paletteLineLimit = 1024

public func importPalette(_ path: String) -> ColorPalette? {
    let file = URL(fileURLWithPath: path).followingLinks
    guard let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= paletteSizeLimit,
          let data = try? String(contentsOf: file) else { return nil }
    return importPalette(contents: data)
}

public func importPalette(contents data: String) -> ColorPalette? {
    guard data.utf8.count <= paletteSizeLimit else { return nil }

    var isDark = false
    var tinted = false
    var paletteName: String?
    var copyright = "Telegram"
    var wallpaper: PaletteWallpaper?
    var parent = TelegramBuiltinTheme.dayClassic
    var colors: [String: PlatformColor] = [:]
    var outgoing: [PlatformColor] = []

    for line in data.utf8.split(separator: UInt8(ascii: "\n")).map({ String(Substring($0)) }) where line.utf8.count <= paletteLineLimit && !line.trimmed.hasPrefix("//") {
        let fields = line.components(separatedBy: "=")
        guard fields.count >= 2 else { continue }
        let name = fields[0].trimmed
        let value = (fields.count == 2 ? fields[1] : fields[1...].joined(separator: "=")).trimmed

        switch name {
        case "bubbleBackground_outgoing":
            outgoing = value.components(separatedBy: ",").compactMap(PlatformColor.init(hexString:))
        case "name":
            paletteName = value
        case "isDark":
            isDark = Int32(value) == 1
        case "tinted":
            tinted = Int32(value) == 1
        case "copyright":
            copyright = value
        case "wallpaper":
            wallpaper = PaletteWallpaper(value)
        case "parent":
            parent = TelegramBuiltinTheme(rawValue: value) ?? .dayClassic
        default:
            let components = value.components(separatedBy: ":")
            let alpha: Float
            switch components.count {
            case 1:
                alpha = 1
            case 2:
                guard let parsedAlpha = Float(components[1].trimmed) else { continue }
                alpha = max(0, min(1, parsedAlpha))
            default:
                continue
            }
            if let hex = UInt32(String(components[0].trimmed.suffix(6)), radix: 16) {
                colors[name] = PlatformColor(hex, CGFloat(alpha))
            }
        }
    }

    guard let name = paletteName else { return nil }
    return makeThemePalette(
        isNative: false, isDark: isDark, tinted: tinted, name: name, parent: parent,
        wallpaper: wallpaper, copyright: copyright, accentList: [],
        outgoingColors: outgoing,
        color: { colors[$0] }
    )
}
