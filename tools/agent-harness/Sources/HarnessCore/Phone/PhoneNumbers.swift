import Foundation

public enum PhoneNumbers {
    public enum Problem: Error, Equatable {
        case notInternational
        case invalid
        case tooShort
        case emergency
        case serviceNumber
        case premium
    }

    public static let minimumDigits = 8
    public static let maximumDigits = 15

    static let emergency: Set<String> = ["000", "100", "101", "102", "103", "104", "108", "110", "111", "112", "113", "114", "115", "117", "118", "119", "120", "122", "123", "125", "127", "128", "130", "131", "132", "133", "143", "144", "150", "151", "155", "160", "166", "175", "177", "190", "191", "192", "193", "194", "197", "198", "199", "911", "922", "933", "995", "997", "998", "999", "1122", "1669", "15", "17", "18", "060"]

    static let premiumPrefixes: [String] = [
        "1900", "1976",
        "449", "44871", "44872", "44873",
        "49900", "49137", "49138",
        "3389",
        "3989", "39144", "39166",
        "34803", "34806", "34807", "34905",
        "61190",
        "7809",
        "4390",
        "4190",
        "3290",
        "3190",
        "48700", "48701", "48703", "48704",
        "881", "882", "883", "979", "870"
    ]

    public static func normalize(_ raw: String) -> Result<String, Problem> {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = trimmed.filter(\.isNumber)
        if emergency.contains(digits) {
            return .failure(.emergency)
        }
        let allowed = CharacterSet(charactersIn: "+0123456789 -().")
        guard !trimmed.isEmpty, trimmed.unicodeScalars.allSatisfy(allowed.contains) else {
            return .failure(.invalid)
        }
        var international: String
        if trimmed.hasPrefix("+") {
            international = digits
        } else if digits.hasPrefix("00") {
            international = String(digits.dropFirst(2))
        } else {
            return .failure(digits.count < minimumDigits ? .tooShort : .notInternational)
        }
        international = international.filter(\.isNumber)
        guard !international.hasPrefix("0") else {
            return .failure(.invalid)
        }
        guard international.count >= minimumDigits else {
            return .failure(.tooShort)
        }
        guard international.count <= maximumDigits else {
            return .failure(.invalid)
        }
        if let problem = check(international) {
            return .failure(problem)
        }
        return .success("+" + international)
    }

    static func check(_ digits: String) -> Problem? {
        if digits.hasPrefix("1"), digits.count == 11 {
            let area = digits.dropFirst().prefix(3)
            if area.hasSuffix("11") {
                return .serviceNumber
            }
        }
        if premiumPrefixes.contains(where: { digits.hasPrefix($0) }) {
            return .premium
        }
        return nil
    }

    public static func message(_ problem: Problem) -> String {
        switch problem {
        case .notInternational:
            return "Give the number in international format with the country code, like +1 415 555 0123." //TODOLANG
        case .invalid:
            return "That isn't a phone number Dictator can call." //TODOLANG
        case .tooShort:
            return "Short numbers and service codes can't be called. Give the full number with the country code." //TODOLANG
        case .emergency:
            return "Dictator never calls emergency numbers. If this is an emergency, the user must call them directly." //TODOLANG
        case .serviceNumber:
            return "Dictator doesn't call N11 service numbers (211, 311, 411, 911 and so on)." //TODOLANG
        case .premium:
            return "Dictator doesn't call premium-rate or satellite numbers." //TODOLANG
        }
    }

    public static func localizedMessage(_ problem: Problem) -> CoreL10n.Message {
        switch problem {
        case .notInternational: return CoreL10n.message("phone.number.international")
        case .invalid: return CoreL10n.message("phone.number.invalid")
        case .tooShort: return CoreL10n.message("phone.number.short")
        case .emergency: return CoreL10n.message("phone.number.emergency")
        case .serviceNumber: return CoreL10n.message("phone.number.service")
        case .premium: return CoreL10n.message("phone.number.premium")
        }
    }

    public static func masked(_ e164: String) -> String {
        guard e164.count > 7 else {
            return e164
        }
        return String(e164.prefix(e164.count - 4).prefix(5)) + "…" + String(e164.suffix(4))
    }
}
