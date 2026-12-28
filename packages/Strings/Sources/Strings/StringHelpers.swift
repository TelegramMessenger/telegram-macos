import Foundation
import PlatformServices

public extension String {
    static func prettySized(with size:Int64, afterDot: Int8 = 1, removeToken: Bool = false, round: Bool = false, forceDecimal: Bool = false) -> String {
        return prettySized(with: Int(size), afterDot: afterDot, removeToken: removeToken, round: round, forceDecimal: forceDecimal)
    }

    static func prettySized(with size:Int, afterDot: Int8 = 1, removeToken: Bool = false, round: Bool = false, forceDecimal: Bool = false) -> String {
        var converted:Double = Double(size)
        var factor:Int = 0

        let tokens:[String] = ["B", "KB", "MB", "GB", "TB"]

        let base: Double = round ? 1000 : 1024
        while converted >= base && factor < tokens.count - 1 {
            converted /= base
            factor += 1
        }
        let format = "%.\(afterDot)f"
        var number = String(format: format, converted)
        if factor < tokens.count - 1, Double(number) ?? 0 >= base {
            converted /= base
            factor += 1
            number = String(format: format, converted)
        }
        if removeToken { return number }
        if converted.rounded() == converted && !(forceDecimal && factor > 0) {
            number = String(format: "%.0f", converted)
        }
        return number.replacingOccurrences(of: ".", with: SystemLanguage.formats.decimalSeparator ?? ".") + " " + tokens[factor]
    }

    var trimmed: String {
        let spaces = CharacterSet.whitespacesAndNewlines, text = replacingOccurrences(of: "\u{2028}", with: "\n")
        var rest = Substring(text.unicodeScalars.drop(while: spaces.contains))
        while let last = rest.indices.last, let space = rest.unicodeScalars[last...].firstIndex(where: spaces.contains) {
            rest = rest[..<space]
        }
        return String(rest)
    }

    var fullTrimmed: String {
        var copy: String = self

        if copy.isEmpty {
            return copy
        }

        while let _ = copy.range(of: "\n\n\n") {
            copy = copy.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return copy
    }
}

public extension String {
    var isDirectory: Bool {
        var isDir: ObjCBool = false
        _ = FileManager.default.fileExists(atPath: self, isDirectory: &isDir)
        return isDir.boolValue
    }
}

public extension String {
    var persistentHashValue: UInt64 {
        var result = UInt64 (5381)
        let buf = [UInt8](self.utf8)
        for b in buf {
            result = 127 * (result & 0x00ffffffffffffff) + UInt64(b)
        }
        return result
    }
}
