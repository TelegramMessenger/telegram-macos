import Foundation
import PhoneNumbers

public func formatPhoneNumber(_ string: String) -> String {
    guard let number = PhoneNumber(string) else { return string }
    let formatted = number.international
    if phoneNumberDigits(formatted) == phoneNumberDigits(string) {
        return formatted
    }
    return phoneNumberAsTyped(string, countryCode: String(number.callingCode)) ?? string
}

private func phoneNumberDigits(_ string: String) -> String {
    return String(string.filter { ("0"..."9").contains($0) })
}

private func phoneNumberAsTyped(_ string: String, countryCode: String) -> String? {
    guard phoneNumberDigits(string).hasPrefix(countryCode) else {
        return nil
    }
    var rest = Substring(string.drop(while: { !("0"..."9").contains($0) }))
    var remaining = countryCode.count
    while remaining > 0, let first = rest.first {
        if ("0"..."9").contains(first) {
            remaining -= 1
        }
        rest = rest.dropFirst()
    }
    let national = rest.trimmingCharacters(in: .whitespaces)
    return national.isEmpty ? "+" + countryCode : "+" + countryCode + " " + national
}
