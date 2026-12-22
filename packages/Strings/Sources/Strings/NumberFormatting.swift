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
    func prettyFormatter(_ n: Int64, iteration: Int, rounded: Bool = false) -> String {
        let keys = ["K", "M", "B", "T"]
        var d = Double((n / 100)) / 10.0
        if rounded {
            d = floor(d)
        }
        let isRound:Bool = (Int(d) * 10) % 10 == 0
        if d < 1000 || iteration >= keys.count - 1 {
            if d == 1 {
                return "\(Int(d))\(keys[iteration])"
            } else {
                var result = "\((d > 99.9 || isRound || (!isRound && d > 9.99)) ? d * 10 / 10 : d)"
                if result.hasSuffix(".0") {
                    result = result.prefix(result.count - 2)
                }
                return result + "\(keys[iteration])"
            }
        }
        else {
            return self.prettyFormatter(Int64(d), iteration: iteration + 1, rounded: rounded)
        }
    }

    var prettyNumber:String {
        if self < 1000 {
            return "\(self)"
        }

        return self.prettyFormatter(self, iteration: 0).replacingOccurrences(of: ".", with: Locale.current.decimalSeparator ?? ".")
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
