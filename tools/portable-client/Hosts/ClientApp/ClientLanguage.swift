import Foundation
#if os(Windows)
import WinSDK
#endif

struct ClientLanguage: Equatable {
    static let system: ClientLanguage = {
        #if os(Windows)
        ClientLanguage(preferred: names())
        #elseif os(Linux)
        ClientLanguage(environment: ProcessInfo.processInfo.environment)
        #else
        ClientLanguage(preferred: Locale.preferredLanguages)
        #endif
    }()

    let identifier: String

    var code: String { String(identifier.prefix { $0 != "-" }) }
    var locale: Locale { Locale(identifier: identifier) }
    var documents: Locale { Locale(identifier: identifier + "-u-hc-h23") }

    init(preferred names: [String]) { identifier = names.lazy.compactMap(Self.tag).first ?? "en" }

    init(environment: [String: String]) {
        let locale = ["LC_ALL", "LC_MESSAGES", "LANG"].lazy.compactMap { environment[$0] }.first { !$0.isEmpty } ?? ""
        let wanted = Self.tag(locale) == nil ? [] : (environment["LANGUAGE"] ?? "").split(separator: ":").map(String.init)
        self.init(preferred: wanted + [locale])
    }

    private static func tag(_ name: String) -> String? {
        let parts = name.split(separator: "@", maxSplits: 1, omittingEmptySubsequences: false)
        let fields = (parts.first ?? "").prefix { $0 != "." }.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "_" || $0 == "-" }).map(String.init)
        guard let language = fields.first?.lowercased(), 2 ... 3 ~= language.count,
              fields.allSatisfy({ !$0.isEmpty && $0.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) } }) else { return nil }
        let script = parts.count > 1 ? ["latin": "Latn", "cyrillic": "Cyrl"][parts[1].lowercased()] : nil
        return ([language, script].compactMap { $0 } + fields.dropFirst()).joined(separator: "-")
    }

    #if os(Windows)
    private static func names() -> [String] {
        var count: ULONG = 0, length: ULONG = 0
        guard GetUserPreferredUILanguages(DWORD(MUI_LANGUAGE_NAME), &count, nil, &length), length > 0 else { return [] }
        var text = [WCHAR](repeating: 0, count: Int(length))
        guard GetUserPreferredUILanguages(DWORD(MUI_LANGUAGE_NAME), &count, &text, &length) else { return [] }
        return text.split(separator: 0).map { String(decoding: $0, as: UTF16.self) }
    }
    #endif
}

extension Environment {
    private static let locale = ClientLanguage.system.documents
    var loomLocale: Locale { Self.locale }
}
