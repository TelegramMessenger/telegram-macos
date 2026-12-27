import Foundation
import Colors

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
        guard case let .object(members) = try PaletteJSON.parse(data) else {
            throw Error.invalid("json")
        }
        var name: String?
        var parent = TelegramBuiltinTheme.dayClassic
        var isDark = false
        var tinted = false
        var wallpaper: PaletteWallpaper?
        var copyright = "Telegram"
        var accentList: [PaletteAccentColor] = []
        var colors: [(name: String, color: PlatformColor)] = []
        var outgoing: [PlatformColor] = []
        for (key, value) in members {
            switch (key, value) {
            case let ("name", .string(text)):
                name = text
            case let ("parent", .string(text)):
                parent = TelegramBuiltinTheme(rawValue: text) ?? .dayClassic
            case let ("isDark", .bool(flag)):
                isDark = flag
            case let ("tinted", .bool(flag)):
                tinted = flag
            case let ("wallpaper", .string(text)):
                wallpaper = try PaletteFile.required(PaletteWallpaper(text), key)
            case let ("copyright", .string(text)):
                copyright = text
            case let ("accentList", .array(list)):
                accentList = try list.map(PaletteFile.accent)
            case let ("colors", .object(entries)):
                colors.reserveCapacity(entries.count)
                for (key, value) in entries {
                    switch value {
                    case let .string(text):
                        colors.append((key, try PaletteFile.required(PaletteFile.color(text), key)))
                    case let .array(list) where key == "bubbleBackground_outgoing":
                        outgoing = try list.map { try PaletteFile.required($0.string.flatMap(PaletteFile.color), key) }
                    default:
                        throw Error.invalid(key)
                    }
                }
            default:
                throw Error.invalid(key)
            }
        }
        self.name = try PaletteFile.required(name, "name")
        self.parent = parent
        self.isDark = isDark
        self.tinted = tinted
        self.wallpaper = wallpaper
        self.copyright = copyright
        self.accentList = accentList
        self.entries = colors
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
        var parsed = [String: PlatformColor]()
        for (key, value) in hexColors {
            let digits = value.dropFirst()
            let text: String
            if value.hasPrefix("#"), digits.count == 8, digits.suffix(2).allSatisfy(\.isHexDigit), let alpha = UInt8(digits.suffix(2), radix: 16) {
                text = "#" + digits.prefix(6) + ":" + String(Double(alpha) / 255)
            } else {
                text = value
            }
            parsed[key] = color(text)
        }
        guard !parsed.isEmpty else { return base }
        let outgoing = parsed["bubbleBackground_outgoing"].map { [$0] } ?? []
        return makeThemePalette(isNative: false, isDark: base.isDark, tinted: base.tinted, name: base.name, parent: base.parent,
                                wallpaper: base.wallpaper, copyright: base.copyright, accentList: accentList ?? base.accentList,
                                outgoingColors: outgoing, from: base, color: { parsed[$0] })
    }

    public static func color(_ text: String) -> PlatformColor? {
        let utf8 = text.utf8
        guard utf8.first == UInt8(ascii: "#") else {
            return darker(text)
        }
        var rgb: UInt32 = 0
        var digits = 0
        for byte in utf8.dropFirst().prefix(6) {
            guard let digit = hexDigit(byte) else {
                return nil
            }
            rgb = rgb << 4 | digit
            digits += 1
        }
        guard digits == 6 else {
            return nil
        }
        let rest = utf8.dropFirst(7)
        guard let separator = rest.first else {
            return PlatformColor(rgb)
        }
        guard separator == UInt8(ascii: ":"), let alpha = Double(String(decoding: rest.dropFirst(), as: UTF8.self)), alpha >= 0, alpha <= 1 else {
            return nil
        }
        return PlatformColor(rgb, CGFloat(alpha))
    }

    private static func darker(_ text: String) -> PlatformColor? {
        guard text.hasPrefix("darker("), text.hasSuffix(")") else {
            return nil
        }
        let arguments = text.dropFirst("darker(".count).dropLast().split(separator: ",", omittingEmptySubsequences: false)
        guard arguments.count == 2, let base = color(arguments[0].trimmingCharacters(in: .whitespaces)),
              let amount = Double(arguments[1].trimmingCharacters(in: .whitespaces)), amount.isFinite else {
            return nil
        }
        return base.darker(amount: CGFloat(amount))
    }

    fileprivate static func hexDigit(_ byte: UInt8) -> UInt32? {
        switch byte {
        case UInt8(ascii: "0")...UInt8(ascii: "9"):
            return UInt32(byte - UInt8(ascii: "0"))
        case UInt8(ascii: "a")...UInt8(ascii: "f"):
            return UInt32(byte - UInt8(ascii: "a") + 10)
        case UInt8(ascii: "A")...UInt8(ascii: "F"):
            return UInt32(byte - UInt8(ascii: "A") + 10)
        default:
            return nil
        }
    }

    func builtinPalette() throws -> ColorPalette {
        let keys = PaletteColor.all
        guard entries.count == keys.count, zip(entries, keys).allSatisfy({ $0.name == $1.stringValue }) else {
            throw Error.invalid("colors must list \(keys.map(\.stringValue).joined(separator: ", ")) in this order")
        }
        guard !outgoing.isEmpty else {
            throw Error.invalid("bubbleBackground_outgoing")
        }
        let info = PaletteInfo(
            isNative: true, isDark: isDark, tinted: tinted, name: name, parent: parent,
            wallpaper: try PaletteFile.required(wallpaper, "wallpaper"), copyright: copyright, accentList: accentList
        )
        return ColorPalette(normalizing: info, colors: entries.map(\.color), outgoing: outgoing)
    }

    static func builtin(_ resource: String) -> ColorPalette {
        do {
            let embedded = Bundle.main.resourceURL?.appendingPathComponent("ColorPalette_ColorPalette.bundle/Contents/Resources/Palettes/\(resource).json", isDirectory: false)
            let data = try embedded.flatMap { try? Data(contentsOf: $0) } ?? Data(contentsOf: required(resourceBundle.url(forResource: resource, withExtension: "json", subdirectory: "Palettes"), resource))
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

    private static func accent(_ value: PaletteJSON) throws -> PaletteAccentColor {
        switch value {
        case let .string(text):
            return PaletteAccentColor(try required(color(text), "accentList"))
        case let .object(members):
            var accent: PlatformColor?
            var messages: [PlatformColor]?
            for (key, value) in members {
                switch (key, value) {
                case let ("accent", .string(text)):
                    accent = try required(color(text), "accentList")
                case let ("messages", .array(list)):
                    messages = try list.map { try required($0.string.flatMap(color), "accentList") }
                default:
                    throw Error.invalid("accentList")
                }
            }
            return PaletteAccentColor(try required(accent, "accentList"), messages)
        default:
            throw Error.invalid("accentList")
        }
    }

    private static func required<T>(_ value: T?, _ key: String) throws -> T {
        guard let value = value else {
            throw Error.invalid(key)
        }
        return value
    }
}

enum PaletteJSON {
    case string(String)
    case bool(Bool)
    case array([PaletteJSON])
    case object([(String, PaletteJSON)])

    var string: String? {
        if case let .string(text) = self {
            return text
        }
        return nil
    }

    static func parse(_ data: Data) throws -> PaletteJSON {
        var reader = Reader(bytes: [UInt8](data))
        let value = try reader.value()
        reader.skipSpace()
        guard reader.index == reader.bytes.count else {
            throw reader.failure
        }
        return value
    }

    private struct Reader {
        let bytes: [UInt8]
        var index = 0

        var failure: PaletteFile.Error {
            return .invalid("json at byte \(index)")
        }

        mutating func value() throws -> PaletteJSON {
            skipSpace()
            guard index < bytes.count else {
                throw failure
            }
            switch bytes[index] {
            case UInt8(ascii: "{"):
                index += 1
                var members: [(String, PaletteJSON)] = []
                while try next(closing: UInt8(ascii: "}"), first: members.isEmpty) {
                    skipSpace()
                    let key = try string()
                    skipSpace()
                    try expect(UInt8(ascii: ":"))
                    members.append((key, try value()))
                }
                return .object(members)
            case UInt8(ascii: "["):
                index += 1
                var items: [PaletteJSON] = []
                while try next(closing: UInt8(ascii: "]"), first: items.isEmpty) {
                    items.append(try value())
                }
                return .array(items)
            case UInt8(ascii: "\""):
                return .string(try string())
            default:
                if consume("true") {
                    return .bool(true)
                }
                if consume("false") {
                    return .bool(false)
                }
                throw failure
            }
        }

        mutating func skipSpace() {
            while index < bytes.count {
                switch bytes[index] {
                case 0x20, 0x0a, 0x0d, 0x09:
                    index += 1
                default:
                    return
                }
            }
        }

        private mutating func next(closing: UInt8, first: Bool) throws -> Bool {
            skipSpace()
            if index < bytes.count, bytes[index] == closing {
                index += 1
                return false
            }
            if !first {
                try expect(UInt8(ascii: ","))
            }
            return true
        }

        private mutating func expect(_ byte: UInt8) throws {
            guard index < bytes.count, bytes[index] == byte else {
                throw failure
            }
            index += 1
        }

        private mutating func consume(_ word: String) -> Bool {
            let end = index + word.utf8.count
            guard end <= bytes.count, bytes[index ..< end].elementsEqual(word.utf8) else {
                return false
            }
            index = end
            return true
        }

        private mutating func string() throws -> String {
            try expect(UInt8(ascii: "\""))
            let start = index
            while index < bytes.count, bytes[index] != UInt8(ascii: "\""), bytes[index] != UInt8(ascii: "\\"), bytes[index] >= 0x20 {
                index += 1
            }
            if index < bytes.count, bytes[index] == UInt8(ascii: "\"") {
                index += 1
                return String(decoding: bytes[start ..< index - 1], as: UTF8.self)
            }
            var text = [UInt8](bytes[start ..< index])
            while index < bytes.count {
                let byte = bytes[index]
                index += 1
                switch byte {
                case UInt8(ascii: "\""):
                    return String(decoding: text, as: UTF8.self)
                case UInt8(ascii: "\\"):
                    text.append(contentsOf: try escape().utf8)
                case 0 ..< 0x20:
                    throw failure
                default:
                    text.append(byte)
                }
            }
            throw failure
        }

        private mutating func escape() throws -> String {
            guard index < bytes.count else {
                throw failure
            }
            let byte = bytes[index]
            index += 1
            switch byte {
            case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"):
                return String(UnicodeScalar(byte))
            case UInt8(ascii: "n"):
                return "\n"
            case UInt8(ascii: "t"):
                return "\t"
            case UInt8(ascii: "r"):
                return "\r"
            case UInt8(ascii: "b"):
                return "\u{08}"
            case UInt8(ascii: "f"):
                return "\u{0C}"
            case UInt8(ascii: "u"):
                var scalar = try hex4()
                if (0xD800 ..< 0xDC00).contains(scalar), consume("\\u") {
                    let low = try hex4()
                    if (0xDC00 ..< 0xE000).contains(low) {
                        scalar = 0x10000 + ((scalar - 0xD800) << 10) + (low - 0xDC00)
                    }
                }
                guard let unicode = Unicode.Scalar(scalar) else {
                    throw failure
                }
                return String(Character(unicode))
            default:
                throw failure
            }
        }

        private mutating func hex4() throws -> UInt32 {
            var value: UInt32 = 0
            for _ in 0 ..< 4 {
                guard index < bytes.count, let digit = PaletteFile.hexDigit(bytes[index]) else {
                    throw failure
                }
                value = value << 4 | digit
                index += 1
            }
            return value
        }
    }
}
