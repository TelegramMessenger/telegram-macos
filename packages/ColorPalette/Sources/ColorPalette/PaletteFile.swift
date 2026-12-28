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
        let input = [UInt8](data)
        guard let raw = telegram_palette_file_read(0, input, input.count).bytes, !raw.isEmpty else {
            throw Error.invalid("json")
        }
        var reader = PaletteReader(bytes: raw, offset: 1)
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
              let accentCount = reader.u32().map(Int.init) else {
            throw Error.invalid("json")
        }
        var accents: [PaletteAccentColor] = []
        accents.reserveCapacity(accentCount)
        for _ in 0 ..< accentCount {
            guard let accent = reader.color(), let hasMessages = reader.u8() else { throw Error.invalid("accentList") }
            var messages: [PlatformColor]?
            if hasMessages != 0 {
                guard let count = reader.u32().map(Int.init) else { throw Error.invalid("accentList") }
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
        guard let entryCount = reader.u32().map(Int.init) else { throw Error.invalid("json") }
        var entries: [(name: String, color: PlatformColor)] = []
        entries.reserveCapacity(entryCount)
        for _ in 0 ..< entryCount {
            guard let key = reader.string(), let value = reader.color() else { throw Error.invalid("json") }
            entries.append((key, value))
        }
        guard let outgoingCount = reader.u32().map(Int.init) else { throw Error.invalid("json") }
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
        PaletteReader.pushU32(&input, UInt32(hexColors.count))
        for (key, value) in hexColors {
            PaletteReader.pushStr(&input, key)
            PaletteReader.pushStr(&input, value)
        }
        guard let raw = telegram_palette_file_patched(0, input, input.count).bytes else { return base }
        var reader = PaletteReader(bytes: raw)
        guard let count = reader.u32().map(Int.init), count > 0 else { return base }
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
        var reader = PaletteReader(bytes: out)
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

private struct PaletteReader {
    let bytes: [UInt8]
    var offset: Int = 0

    static func pushU32(_ out: inout [UInt8], _ value: UInt32) {
        out.append(UInt8(truncatingIfNeeded: value))
        out.append(UInt8(truncatingIfNeeded: value >> 8))
        out.append(UInt8(truncatingIfNeeded: value >> 16))
        out.append(UInt8(truncatingIfNeeded: value >> 24))
    }

    static func pushStr(_ out: inout [UInt8], _ text: String) {
        let utf8 = Array(text.utf8)
        pushU32(&out, UInt32(utf8.count))
        out.append(contentsOf: utf8)
    }

    mutating func u8() -> UInt8? {
        guard offset < bytes.count else { return nil }
        defer { offset += 1 }
        return bytes[offset]
    }

    mutating func u32() -> UInt32? {
        guard offset + 4 <= bytes.count else { return nil }
        let v = UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
        offset += 4
        return v
    }

    mutating func f64() -> Double? {
        guard let lo = u32(), let hi = u32() else { return nil }
        return Double(bitPattern: UInt64(lo) | (UInt64(hi) << 32))
    }

    mutating func string() -> String? {
        guard let count = u32().map(Int.init), offset + count <= bytes.count else { return nil }
        let start = offset
        offset += count
        return String(decoding: bytes[start ..< offset], as: UTF8.self)
    }

    mutating func color() -> PlatformColor? {
        guard let r = f64(), let g = f64(), let b = f64(), let a = f64() else { return nil }
        return PlatformColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: CGFloat(a))
    }
}
