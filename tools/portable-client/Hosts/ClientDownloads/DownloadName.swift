import Foundation

public struct DownloadName: Equatable {
    public enum System {
        case windows, other

        public static var current: System {
            #if os(Windows)
            return .windows
            #else
            return .other
            #endif
        }

        func length(_ text: some StringProtocol) -> Int { self == .windows ? text.utf16.count : text.utf8.count }

        func room(in folder: URL?) -> Int {
            guard self == .windows, let folder else { return 255 }
            return min(255, max(32, 258 - folder.path.utf16.count))
        }
    }

    private static let replaced = Set("<>:\"/\\|?*".unicodeScalars)
    private static let devices = Set(["CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$"] + ["COM", "LPT"].flatMap { port in "0123456789¹²³".map { "\(port)\($0)" } })

    private let system: System
    private let stem: String
    private let ending: String

    public init(_ name: String, fallback: String = "file", system: System = .current) {
        self.system = system
        var clean = Self.trimmed(String(String.UnicodeScalarView(name.unicodeScalars.map { Self.isUnsafe($0) ? "_" : $0 })))
        if clean.hasPrefix(".") { clean = "_" + clean.drop { $0 == "." } }
        if clean.allSatisfy({ $0 == "_" }) { clean = fallback }
        if system == .windows, Self.devices.contains(clean.prefix { $0 != "." }.trimmingCharacters(in: .whitespaces).uppercased()) { clean = "_" + clean }
        let dot = clean.lastIndex(of: ".").flatMap { index in
            let suffix = clean[index...].dropFirst()
            return (1 ... 16).contains(suffix.count) && suffix.allSatisfy { $0.isLetter || $0.isNumber } ? index : nil
        } ?? clean.endIndex
        (stem, ending) = (String(clean[..<dot]), String(clean[dot...]))
    }

    public func text(_ copy: Int = 0, in folder: URL? = nil) -> String {
        let tail = (copy > 0 ? " (\(copy))" : "") + ending
        var room = system.room(in: folder) - system.length(tail), kept = ""
        for character in stem {
            room -= system.length(String(character))
            if room < 0 { break }
            kept.append(character)
        }
        kept = Self.trimmed(kept)
        return (kept.isEmpty ? "_" : kept) + tail
    }

    private static func isUnsafe(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .lineSeparator, .paragraphSeparator: return true
        default: return scalar.properties.isBidiControl || replaced.contains(scalar)
        }
    }

    private static func trimmed(_ text: String) -> String {
        var text = Substring(text).drop(while: \.isWhitespace)
        while let last = text.last, last == "." || last.isWhitespace { text.removeLast() }
        return String(text)
    }
}
