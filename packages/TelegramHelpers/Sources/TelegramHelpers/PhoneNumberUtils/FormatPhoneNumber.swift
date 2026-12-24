import Foundation
#if canImport(libphonenumber)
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
#else

public func formatPhoneNumber(_ string: String) -> String {
    guard string.utf16.prefix(4097).count <= 4096, let countryCode = phoneNumberCallingCode(phoneNumberDigits(string)) else { return string }
    return phoneNumberAsTyped(string, countryCode: countryCode) ?? string
}
#endif

func phoneNumberCallingCode(_ digits: String) -> String? {
    let twoDigits: Set<String> = ["20", "27", "30", "31", "32", "33", "34", "36", "39", "40", "41", "43", "44", "45", "46", "47", "48", "49",
                                  "51", "52", "53", "54", "55", "56", "57", "58", "60", "61", "62", "63", "64", "65", "66",
                                  "81", "82", "84", "86", "90", "91", "92", "93", "94", "95", "98"]
    guard let first = digits.first, first != "0" else { return nil }
    let length = first == "1" || first == "7" ? 1 : twoDigits.contains(String(digits.prefix(2))) ? 2 : 3
    return digits.count > length ? String(digits.prefix(length)) : nil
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
