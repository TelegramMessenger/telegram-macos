import Cocoa
import LoomCore

private let pasteboardURLDetector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

private func urlFromPasteboard() -> String? {
    guard let value = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else {
        return nil
    }
    let range = NSRange(value.startIndex..., in: value)
    guard pasteboardURLDetector?.firstMatch(in: value, options: [], range: range)?.range == range else {
        return nil
    }
    return value
}

private func hasURLScheme(_ value: String) -> Bool {
    value.range(of: "^[A-Za-z][A-Za-z0-9+.-]*://", options: .regularExpression) != nil
}

public func caseNormalizedURL(_ input: String) -> String {
    let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
    let hasScheme = hasURLScheme(trimmed)
    guard var components = URLComponents(string: hasScheme ? trimmed : "https://" + trimmed) else {
        return trimmed.lowercased()
    }
    components.scheme = components.scheme?.lowercased()
    components.host = components.host?.lowercased()
    guard let normalized = components.url?.absoluteString else {
        return trimmed.lowercased()
    }
    return hasScheme ? normalized : String(normalized.dropFirst("https://".count))
}

public enum InputURLFormatterLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("inputURL.decode") { args in
            args[0].asString?.removingPercentEncoding.map(Value.string) ?? .null
        }
        libraries.implementAction("inputURL.readClipboard") { args, call in
            call.send(args[0].text, [urlFromPasteboard().map(Value.string) ?? .null])
        }
        libraries.implement("inputURL.detect") { args in
            InputDataUIHooks.shared.detectExternalURL(args[0].text).map(Value.string) ?? .null
        }
        libraries.implement("inputURL.normalize") { args in
            .string(caseNormalizedURL(args[0].text))
        }
        libraries.implement("inputURL.authority") { args in
            let target = args[0].text
            let hasScheme = hasURLScheme(target)
            let components = URLComponents(string: hasScheme ? target : "https://" + target)
            return .record([
                "hasScheme": .bool(hasScheme),
                "host": components?.host.map(Value.string) ?? .null,
                "user": components?.user.map(Value.string) ?? .null,
            ])
        }
    }
}
