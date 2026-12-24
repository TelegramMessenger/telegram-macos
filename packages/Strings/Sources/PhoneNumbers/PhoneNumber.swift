import Foundation

public struct PhoneNumber {
    public let callingCode: Int
    private let plan: PhoneNumberPlan
    private let national: String
    private let extensionDigits: String?

    public init?(_ text: String) {
        guard let dialled = DialledText("+" + text), dialled.digits.count > 2, dialled.digits.first != "0" else { return nil }
        let codes = (1...3).lazy.compactMap { Int(dialled.digits.prefix($0)) }
        guard let code = codes.first(where: { phoneNumberTable[$0] != nil }), let plan = PhoneNumberPlan.plan(for: code) else { return nil }
        let rest = String(dialled.digits.dropFirst(String(code).count))
        guard rest.count > 1 else { return nil }
        let national = plan.withoutNationalPrefix(rest)
        guard (2...16).contains(national.count) else { return nil }
        self.callingCode = code
        self.plan = plan
        self.national = Self.withSingleLeadingZero(national)
        self.extensionDigits = dialled.extensionDigits
    }

    public var international: String {
        return "+\(callingCode) " + plan.formatted(national) + (extensionDigits.map { plan.extensionLabel + $0 } ?? "")
    }

    public var regionCode: String? {
        return plan.regionCode(for: national)
    }

    private static func withSingleLeadingZero(_ national: String) -> String {
        guard national.hasPrefix("0") else { return national }
        let significant = national.drop { $0 == "0" }
        return "0" + (significant.isEmpty ? "0" : significant)
    }
}
