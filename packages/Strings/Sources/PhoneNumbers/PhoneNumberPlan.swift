import Foundation
import PlatformServices

final class PhoneNumberPlan {
    private static let cache: PlatformCache<NSNumber, PhoneNumberPlan> = {
        let cache = PlatformCache<NSNumber, PhoneNumberPlan>()
        cache.countLimit = 32
        return cache
    }()

    let extensionLabel: String
    private let regions: [String]
    private let prefix: NSRegularExpression?
    private let prefixReplacement: String
    private let validNumber: NSRegularExpression?
    private let rules: [(pattern: NSRegularExpression, format: String)]

    static func plan(for callingCode: Int) -> PhoneNumberPlan? {
        let key = NSNumber(value: callingCode)
        if let plan = cache.object(forKey: key) { return plan }
        guard let row = phoneNumberTable[callingCode], let plan = try? PhoneNumberPlan(row: row) else { return nil }
        cache.setObject(plan, forKey: key)
        return plan
    }

    private init(row: String) throws {
        let fields = row.components(separatedBy: ";")
        regions = fields[0].components(separatedBy: "/")
        prefix = fields[1].isEmpty ? nil : try NSRegularExpression(pattern: "^(?:\(fields[1]))")
        prefixReplacement = fields[2]
        validNumber = fields[3].isEmpty ? nil : try Self.entire(fields[3])
        extensionLabel = fields[4].isEmpty ? " ext. " : fields[4]
        rules = try stride(from: 5, to: fields.count, by: 3).map {
            (try NSRegularExpression(pattern: "^(?=\(fields[$0]))\(fields[$0 + 1])$"), fields[$0 + 2])
        }
    }

    func withoutNationalPrefix(_ number: String) -> String {
        guard let match = prefix?.firstMatch(in: number) else { return number }
        var result = String(number.dropFirst(match.range.length))
        if match.numberOfRanges > 1, let group = Range(match.range(at: 1), in: number), !group.isEmpty {
            result = prefixReplacement + number[group] + result
        }
        if let validNumber = validNumber, validNumber.matches(number), !validNumber.matches(result) { return number }
        return result
    }

    func formatted(_ number: String) -> String {
        for (pattern, format) in rules {
            if let match = pattern.firstMatch(in: number) {
                return pattern.replacementString(for: match, in: number, offset: 0, template: format)
            }
        }
        return number
    }

    func regionCode(for number: String) -> String? {
        guard regions.count > 1 else { return regions[0] }
        let index = stride(from: 0, to: regions.count, by: 2).first { (try? Self.entire(regions[$0 + 1]))?.matches(number) == true }
        return index.map { regions[$0] }
    }

    private static func entire(_ pattern: String) throws -> NSRegularExpression {
        return try NSRegularExpression(pattern: "^(?:\(pattern))$")
    }
}

extension NSRegularExpression {
    func firstMatch(in text: String) -> NSTextCheckingResult? {
        return firstMatch(in: text, range: NSRange(location: 0, length: text.utf16.count))
    }

    func matches(_ text: String) -> Bool {
        return firstMatch(in: text) != nil
    }
}
