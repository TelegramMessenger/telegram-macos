import Foundation

public extension String {
    static func prettySized(with size:Int64, afterDot: Int8 = 1, removeToken: Bool = false, round: Bool = false, forceDecimal: Bool = false) -> String {
        return prettySized(with: Int(size), afterDot: afterDot, removeToken: removeToken, round: round, forceDecimal: forceDecimal)
    }

    static func prettySized(with size:Int, afterDot: Int8 = 1, removeToken: Bool = false, round: Bool = false, forceDecimal: Bool = false) -> String {
        var converted:Double = Double(size)
        var factor:Int = 0

        let tokens:[String] = ["B", "KB", "MB", "GB", "TB"]

        if round {
            while converted >= 1000 && factor < tokens.count - 1 {
                converted /= 1000
                factor += 1
            }
        } else {
            while converted >= 1024.0 && factor < tokens.count - 1 {
                converted /= 1024.0
                factor += 1
            }
        }

        if factor == 0 {
        }

        if ceil(converted) - converted != 0.0 || removeToken || (forceDecimal && factor > 0) {
            if removeToken {
                return String(format: "%.\(afterDot)f", converted)
            } else {
                return String(format: "%.\(afterDot)f %@", converted, tokens[factor])
            }
        } else {
            if removeToken {
                return String(format: "%.0f", converted)
            } else {
                return String(format: "%.0f %@", converted, tokens[factor])
            }
        }
    }

    var trimmed:String {
        var string:String = self
        string = string.replacingOccurrences(of: "\u{2028}", with: "\n")
        while !string.isEmpty, let index = string.rangeOfCharacter(from: NSCharacterSet.whitespacesAndNewlines), index.lowerBound == string.startIndex {
            string = String(string[index.upperBound..<string.endIndex])
        }
        while !string.isEmpty, let index = string.rangeOfCharacter(from: NSCharacterSet.whitespacesAndNewlines, options: .literal, range: string.index(string.endIndex, offsetBy: -1) ..< string.endIndex) {
            string = String(string[..<index.lowerBound])
        }

        return string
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
