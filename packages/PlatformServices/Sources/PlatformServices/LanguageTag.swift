import Foundation

package enum PlatformLanguageTag {
    package static func languageCode(_ raw: String) -> String? {
        let parts = raw.split(omittingEmptySubsequences: false) { $0 == "-" || $0 == "_" }
        guard raw.utf8.count <= 85, let language = parts.first, 2 ... 3 ~= language.count, language.allSatisfy({ $0.isASCII && $0.isLetter }),
              parts.dropFirst().allSatisfy({ 1 ... 8 ~= $0.count && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }), parts.last?.count != 1,
              !["und", "mul", "mis", "zxx"].contains(language.lowercased()) else { return nil }
        return Locale(identifier: String(language)).languageCode?.lowercased()
    }
}
