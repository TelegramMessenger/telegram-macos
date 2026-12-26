import Foundation
import PlatformServices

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
        let suffixes = ["K", "M", "B", "T"]
        var value = n
        var index = Swift.min(Swift.max(iteration, 0), suffixes.count - 1)
        while value >= 1_000_000 && index < suffixes.count - 1 {
            value /= 1_000
            index += 1
        }

        let suffix = suffixes[index]
        let (whole, tenth) = (value / 100).quotientAndRemainder(dividingBy: 10)
        if rounded || tenth == 0 {
            return "\(tenth < 0 ? whole - 1 : whole)\(suffix)"
        }
        let sign = value < 0 ? "-" : ""
        return "\(sign)\(abs(whole)).\(abs(tenth))\(suffix)"
    }

    var prettyNumber:String {
        if self < 1000 {
            return "\(self)"
        }

        return self.prettyFormatter(self, iteration: 0).replacingOccurrences(of: ".", with: SystemLanguage.formats.decimalSeparator ?? ".")
    }
    var separatedNumber: String {
        guard self >= 1000 else { return "\(self)" }
        return (self / 1000).separatedNumber + " " + String(self % 1000 + 1000).dropFirst()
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
    private static let separated = SystemFormats(separating)
    static var withSeparator: NumberFormatter { separated.value }

    internal static func separating(in locale: Locale) -> NumberFormatter {
        let formatter = NumberFormatter()
        formatter.locale = locale
        formatter.numberStyle = .decimal
        #if !canImport(Darwin)
        let groups = IntegerFormatStyle<Int>(locale: locale).format(1_000_000_000).split { !$0.isNumber }.map(\.count)
        if groups.count > 2 { (formatter.groupingSize, formatter.secondaryGroupingSize) = (groups[groups.count - 1], groups[groups.count - 2]) }
        #endif
        return formatter
    }
}

public extension BinaryInteger {
    var formattedWithSeparator: String {
        return Formatter.withSeparator.string(for: self) ?? ""
    }
}

public extension Double {
    var wholeSeconds: Int { isNaN ? 0 : Int(Swift.min(Swift.max(self, Double(Int32.min)), Double(Int32.max))) }
}
