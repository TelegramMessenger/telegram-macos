import Foundation
import LoomCore
import PlatformServices
import Localization

public extension Value {
    var localizedArgument: CVarArg {
        switch self {
        case let .int(value): return value
        case let .double(value): return value
        case let .bool(value): return value ? 1 : 0
        default: return text
        }
    }

    static func localized(_ key: String, _ arguments: [Value]) -> String? {
        let text = translate(key: key, arguments.map { $0.localizedArgument })
        return text == "UndefinedKey" ? nil : text
    }
}

public final class LoomStrings: LoomEnvironment {
    public static let shared = LoomStrings()
    public var loomLocale: Locale { SystemLanguage.formats }

    public func localized(_ key: String) -> String { _NSLocalizedString(key) }
    public func formatted(_ key: String, _ args: [Value]) -> String? { Value.localized(key, args) }
}
