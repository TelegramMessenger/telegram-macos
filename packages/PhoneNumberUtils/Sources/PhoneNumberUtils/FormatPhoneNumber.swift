import Foundation
import libphonenumber

let phoneNumberUtil = NBPhoneNumberUtil()

public func formatPhoneNumber(_ string: String) -> String {
    guard string.utf16.prefix(4097).count <= 4096 else { return string }
    do {
        let number = try phoneNumberUtil.parse("+" + string, defaultRegion: nil)
        let formatted = try phoneNumberUtil.format(number, numberFormat: .INTERNATIONAL)
        if phoneNumberDigits(formatted) == phoneNumberDigits(string) {
            return formatted
        }
        return phoneNumberAsTyped(string, countryCode: number.countryCode?.stringValue ?? "") ?? string
    } catch _ {
        return string
    }
}

private func phoneNumberDigits(_ string: String) -> String {
    return String(string.filter { ("0"..."9").contains($0) })
}

private func phoneNumberAsTyped(_ string: String, countryCode: String) -> String? {
    guard !countryCode.isEmpty, phoneNumberDigits(string).hasPrefix(countryCode) else {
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

public func isViablePhoneNumber(_ string: String) -> Bool {
    guard string.utf16.prefix(4097).count <= 4096 else { return false }
    return phoneNumberUtil.isViablePhoneNumber(string)
}
