import Foundation

public extension Int32 {
    var decemial: Double {
        return Double(self) / 10
    }
}

public extension Double {
    var string: String {
        return self.truncatingRemainder(dividingBy: 1) == 0 ? String(format: "%.0f", self) : String(self)
    }
}

public extension Int64 {
    var prettyNumber: String {
        guard self >= 1000 else { return "\(self)" }
        let units = ["K", "M", "B", "T"]
        var unit = 0
        var tenths = self / 100
        while tenths >= 10_000, unit < units.count - 1 {
            tenths /= 1000
            unit += 1
        }
        let (whole, tenth) = tenths.quotientAndRemainder(dividingBy: 10)
        let fraction = tenth == 0 ? "" : "\(Locale.current.decimalSeparator ?? ".")\(tenth)"
        return "\(whole)\(fraction)\(units[unit])"
    }
    var separatedNumber: String {
        if self < 1000 {
            return "\(self)"
        }
        let string = "\(self)"

        let length: Int = string.length
        var result:String = ""
        var index:Int = 0
        while index < length {
            let modulo = length % 3
            if index == 0 && modulo != 0 {
                result = string.nsstring.substring(with: NSMakeRange(index, modulo))
                index += modulo
            } else {
                let count:Int = 3
                let value = string.nsstring.substring(with: NSMakeRange(index, count))
                if index == 0 {
                    result = value
                } else {
                    result += " " + value
                }
                index += count
            }
        }
        return result
    }
}

public extension Int {
    var prettyNumber: String {
        Int64(self).prettyNumber
    }

    var separatedNumber: String {
        Int64(self).separatedNumber
    }
}

public extension Formatter {
    static let withSeparator: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = NSLocale.current
        formatter.numberStyle = .decimal
        return formatter
    }()
}

public extension BinaryInteger {
    var formattedWithSeparator: String {
        return Formatter.withSeparator.string(for: self) ?? ""
    }
}
