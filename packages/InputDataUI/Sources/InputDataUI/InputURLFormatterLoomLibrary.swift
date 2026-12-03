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

func inputDataExternalURL(_ string: String) -> String? {
    if let url = InputDataUIHooks.shared.detectExternalURL(string) {
        return url
    }
    let normalized = caseNormalizedURL(string)
    return normalized == string ? nil : InputDataUIHooks.shared.detectExternalURL(normalized)
}

public enum InputURLFormatterLoomLibrary {
    public static func install(_ libraries: LoomLibraries) {
        libraries.implement("inputURL.decode") { args in
            args[0].asString?.removingPercentEncoding.map(Value.string) ?? .null
        }
        libraries.implementAction("inputURL.readClipboard") { args, call in
            call.send(args[0].text, [urlFromPasteboard().map(Value.string) ?? .null])
        }
        libraries.implement("inputURL.inspect") { args in
            let raw = args[0].text
            let url = inputDataExternalURL(raw)
            let target = url ?? raw
            let hasScheme = hasURLScheme(target)
            let components = URLComponents(string: hasScheme ? target : "https://" + target)
            let host = (hasScheme || components?.user == nil) ? components?.host?.lowercased() : nil
            return .record(["url": url.map(Value.string) ?? .null, "host": host.flatMap { $0.isEmpty ? nil : .string($0) } ?? .null])
        }
    }
}
