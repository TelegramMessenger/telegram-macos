import Foundation
import Colors
import PlatformServices
import TelegramRust

public struct PaletteFile {
    public enum Error: Swift.Error, Equatable {
        case invalid(String)
    }

    public let name: String
    public let parent: TelegramBuiltinTheme
    public let isDark: Bool
    public let tinted: Bool
    public let wallpaper: PaletteWallpaper?
    public let copyright: String
    public let accentList: [PaletteAccentColor]
    public let entries: [(name: String, color: PlatformColor)]
    public let outgoing: [PlatformColor]

    public var colors: [String: PlatformColor] {
        return Dictionary(entries, uniquingKeysWith: { $1 })
    }

    public init(json data: Data) throws {
        try self.init(kind: 0, [UInt8](data))
    }

    init(text: String) throws {
        try self.init(kind: 1, Array(text.utf8))
    }

    private init(kind: UInt64, _ input: [UInt8]) throws {
        try self.init(answer: telegram_palette_file_read(kind, input, input.count).bytes ?? [])
    }

    init(answer raw: [UInt8]) throws {
        guard !raw.isEmpty else { throw Error.invalid("json") }
        var reader = TelegramRustReader(raw)
        reader.offset = 1
        if raw[0] == 1 {
            throw Error.invalid(reader.string() ?? "json")
        }
        guard raw[0] == 0,
              let name = reader.string(),
              let parentCode = reader.u8(),
              let flags = reader.u8(),
              let wallpaperTag = reader.u8() else {
            throw Error.invalid("json")
        }
        let wallpaper: PaletteWallpaper?
        switch wallpaperTag {
        case 0: wallpaper = nil
        case 1: wallpaper = PaletteWallpaper.none
        case 2: wallpaper = PaletteWallpaper.builtin
        case 3:
            guard let url = reader.string() else { throw Error.invalid("wallpaper") }
            wallpaper = PaletteWallpaper.url(url)
        case 4:
            guard let value = reader.color() else { throw Error.invalid("wallpaper") }
            wallpaper = PaletteWallpaper.color(value)
        default:
            throw Error.invalid("wallpaper")
        }
        guard let copyright = reader.string(),
              let accentCount = reader.items(of: 33) else {
            throw Error.invalid("json")
        }
        var accents: [PaletteAccentColor] = []
        accents.reserveCapacity(accentCount)
        for _ in 0 ..< accentCount {
            guard let accent = reader.color(), let hasMessages = reader.u8() else { throw Error.invalid("accentList") }
            var messages: [PlatformColor]?
            if hasMessages != 0 {
                guard let count = reader.items(of: 32) else { throw Error.invalid("accentList") }
                var list: [PlatformColor] = []
                list.reserveCapacity(count)
                for _ in 0 ..< count {
                    guard let value = reader.color() else { throw Error.invalid("accentList") }
                    list.append(value)
                }
                messages = list
            }
            accents.append(PaletteAccentColor(accent, messages))
        }
        guard let entryCount = reader.items(of: 36) else { throw Error.invalid("json") }
        var entries: [(name: String, color: PlatformColor)] = []
        entries.reserveCapacity(entryCount)
        for _ in 0 ..< entryCount {
            guard let key = reader.string(), let value = reader.color() else { throw Error.invalid("json") }
            entries.append((key, value))
        }
        guard let outgoingCount = reader.items(of: 32) else { throw Error.invalid("json") }
        var outgoing: [PlatformColor] = []
        outgoing.reserveCapacity(outgoingCount)
        for _ in 0 ..< outgoingCount {
            guard let value = reader.color() else { throw Error.invalid("json") }
            outgoing.append(value)
        }
        let themes: [TelegramBuiltinTheme] = [.day, .dayClassic, .dark, .nightAccent, .system, .monochrome, .monochromeDark]
        self.name = name
        self.parent = Int(parentCode) < themes.count ? themes[Int(parentCode)] : .dayClassic
        self.isDark = (flags & 1) != 0
        self.tinted = (flags & 2) != 0
        self.wallpaper = wallpaper
        self.copyright = copyright
        self.accentList = accents
        self.entries = entries
        self.outgoing = outgoing
    }

    public func palette(isNative: Bool = false, from source: ColorPalette? = nil) -> ColorPalette {
        let colors = self.colors
        return makeThemePalette(
            isNative: isNative, isDark: isDark, tinted: tinted, name: name, parent: parent,
            wallpaper: wallpaper, copyright: copyright, accentList: accentList,
            outgoingColors: outgoing, from: source, color: { colors[$0] }
        )
    }

    public static func patched(_ base: ColorPalette, hexColors: [String: String], accentList: [PaletteAccentColor]? = nil) -> ColorPalette {
        guard !hexColors.isEmpty else { return base }
        var input: [UInt8] = []
        input.append(littleEndian: UInt32(hexColors.count))
        for (key, value) in hexColors {
            input.append(counted: key.utf8)
            input.append(counted: value.utf8)
        }
        guard let raw = telegram_palette_file_patched(0, input, input.count).bytes else { return base }
        var reader = TelegramRustReader(raw)
        guard let count = reader.items(of: 36), count > 0 else { return base }
        var parsed: [String: PlatformColor] = [:]
        parsed.reserveCapacity(count)
        for _ in 0 ..< count {
            guard let key = reader.string(), let value = reader.color() else { return base }
            parsed[key] = value
        }
        let outgoing = parsed["bubbleBackground_outgoing"].map { [$0] } ?? []
        return makeThemePalette(isNative: false, isDark: base.isDark, tinted: base.tinted, name: base.name, parent: base.parent,
                                wallpaper: base.wallpaper, copyright: base.copyright, accentList: accentList ?? base.accentList,
                                outgoingColors: outgoing, from: base, color: { parsed[$0] })
    }

    public static func color(_ text: String) -> PlatformColor? {
        let input = Array(text.utf8)
        var out = [UInt8](repeating: 0, count: 32)
        guard telegram_palette_file_color(0, input, input.count, &out, 32) == TELEGRAM_RUST_DONE else { return nil }
        var reader = TelegramRustReader(out)
        return reader.color()
    }

    func builtinPalette() throws -> ColorPalette {
        let keys = PaletteColor.all
        guard entries.count == keys.count, zip(entries, keys).allSatisfy({ $0.name == $1.stringValue }) else {
            throw Error.invalid("colors must list \(keys.map(\.stringValue).joined(separator: ", ")) in this order")
        }
        guard !outgoing.isEmpty else {
            throw Error.invalid("bubbleBackground_outgoing")
        }
        guard let wallpaper else {
            throw Error.invalid("wallpaper")
        }
        let info = PaletteInfo(
            isNative: true, isDark: isDark, tinted: tinted, name: name, parent: parent,
            wallpaper: wallpaper, copyright: copyright, accentList: accentList
        )
        return ColorPalette(normalizing: info, colors: entries.map(\.color), outgoing: outgoing)
    }

    static func builtin(_ resource: String) -> ColorPalette {
        do {
            let embedded = Bundle.main.resourceURL?.appendingPathComponent("ColorPalette_ColorPalette.bundle/Contents/Resources/Palettes/\(resource).json", isDirectory: false)
            let data: Data
            if let loaded = embedded.flatMap({ try? Data(contentsOf: $0) }) {
                data = loaded
            } else if let url = resourceBundle.url(forResource: resource, withExtension: "json", subdirectory: "Palettes") {
                data = try Data(contentsOf: url)
            } else {
                throw Error.invalid(resource)
            }
            return try PaletteFile(json: data).builtinPalette()
        } catch {
            fatalError("Built-in palette \(resource) can't be loaded: \(error)")
        }
    }

    private static let resourceBundle: Bundle = {
        #if canImport(Darwin)
        let nested = { (host: Bundle) in host.resourceURL.flatMap { Bundle(url: $0.appendingPathComponent("ColorPalette_ColorPalette.bundle")) } }
        if let bundle = nested(Bundle(for: ColorPalette.self)) ?? (Bundle.allBundles + Bundle.allFrameworks).lazy.compactMap(nested).first { return bundle }
        #endif
        return .module
    }()
}

enum PaletteRule: UInt64 {
    case readable = 1, accent, media, text
}

extension ColorPalette {
    typealias Recolored = (colors: [PlatformColor], outgoing: [PlatformColor])

    static func ruled(_ rule: PaletteRule, flags: UInt8 = 0, given: [PlatformColor], _ color: (PaletteColor) -> PlatformColor) -> Recolored? {
        var input = [flags]
        input.append(list: given)
        if rule != .media { PaletteColor.all.forEach { input.append(color($0)) } }
        return recolored(by: telegram_palette_file_patched(rule.rawValue, input, input.count).bytes ?? [], color)
    }

    static func recolored(by answer: [UInt8], _ color: (PaletteColor) -> PlatformColor) -> Recolored? {
        var reader = TelegramRustReader(answer)
        guard let new = reader.spacedColors(), let taken = reader.slice(), let outgoing = reader.spacedColors(),
              reader.offset == answer.count, taken.count == PaletteColor.all.count,
              taken.allSatisfy({ $0 < new.count || $0 == .max }) else { return nil }
        return (zip(PaletteColor.all, taken).map { $1 == .max ? color($0) : new[Int($1)] }, outgoing)
    }
}

private let blendedSpace = PlatformColorSpace.named("kCGColorSpaceGenericRGB")

extension [UInt8] {
    mutating func append(_ color: PlatformColor) {
        let isBlended = color.space == blendedSpace
        append(isBlended ? 1 : 0)
        for value in (isBlended ? color : color.sRGB).components { append(littleEndian: Double(value).bitPattern) }
    }

    mutating func append(list colors: [PlatformColor]) {
        append(littleEndian: UInt32(colors.count))
        colors.forEach { append($0) }
    }
}

private extension TelegramRustReader {
    mutating func spacedColors() -> [PlatformColor]? {
        guard let count = items(of: 33) else { return nil }
        let colors = (0 ..< count).compactMap { _ -> PlatformColor? in
            guard let space = u8(), space < 2, let color = color() else { return nil }
            return space == 0 ? color : PlatformColor(space: blendedSpace, components: color.components)
        }
        return colors.count == count ? colors : nil
    }

    mutating func color() -> PlatformColor? {
        guard let r = f64(), let g = f64(), let b = f64(), let a = f64() else { return nil }
        return PlatformColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }
}
