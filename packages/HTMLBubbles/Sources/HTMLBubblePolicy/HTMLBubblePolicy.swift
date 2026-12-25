import Foundation

public struct HTMLContentSafeArea: Equatable {
    public let bottom: Double
    public let cornerLeft: Double
    public let cornerRight: Double

    public init(bottom: Double = 0, cornerLeft: Double = 0, cornerRight: Double = 0) {
        self.bottom = bottom
        self.cornerLeft = cornerLeft
        self.cornerRight = cornerRight
    }
}

public enum HTMLBubbleLayoutPolicy {
    package static func deliverLatest<Owner: AnyObject, Value>(_ key: KeyPath<Owner, Value>, of owner: Owner,
                                                              apply: @escaping (Owner, Value) -> Void) {
        let update = { [weak owner] in
            guard let owner else { return }
            apply(owner, owner[keyPath: key])
        }
        if Thread.isMainThread { update() } else { DispatchQueue.main.async(execute: update) }
    }

    public static let documentMinimumHeight: Double = 60
    public static let webKitFallbackHeight: Double = 320
    public static let heightChangeEpsilon: Double = 0.5
    public static let serviceBackoffStart: TimeInterval = 10
    public static let serviceBackoffLimit: TimeInterval = 300

    public static func contentSafeArea(timestampWidth: Double, timestampHeight: Double, overlays: Bool, rightToLeft: Bool) -> HTMLContentSafeArea {
        guard overlays, timestampWidth > 0, timestampHeight > 0 else {
            return HTMLContentSafeArea()
        }
        let bottom = min(64, ceil(timestampHeight + 8))
        let corner = min(200, ceil(timestampWidth + 8))
        return HTMLContentSafeArea(bottom: bottom, cornerLeft: rightToLeft ? corner : 0, cornerRight: rightToLeft ? 0 : corner)
    }

    public static func widthPrefix(_ width: Double) -> String {
        return "\(Int(width))|"
    }

    public static func twidgetKey(width: Double, theme: String) -> String {
        return "\(widthPrefix(width))\(theme)"
    }

    @inlinable public static func matchingLayout<Layout>(liveKey: String?, layouts: [String: Layout], width: Double) -> Layout? {
        let prefix = widthPrefix(width)
        if let liveKey, liveKey.hasPrefix(prefix), let layout = layouts[liveKey] {
            return layout
        }
        return layouts.first { $0.key.hasPrefix(prefix) }?.value
    }

    public static func heightChanged(from previous: Double, to current: Double) -> Bool {
        return current > 0 && abs(current - previous) > heightChangeEpsilon
    }

    public static func nextServiceBackoff(current: TimeInterval, start: TimeInterval = serviceBackoffStart, limit: TimeInterval = serviceBackoffLimit) -> TimeInterval {
        return current == 0 ? start : min(current * 2, limit)
    }
}

public enum HTMLBubbleLinks {
    public static let contentLinkSchemes: Set<String> = ["https"]

    public static func contentLink(_ url: String) -> String? {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
        guard let colon = trimmed.firstIndex(of: ":"),
              contentLinkSchemes.contains(trimmed[..<colon].lowercased()),
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
            return nil
        }
        return trimmed
    }

    public static func parseChatLink(_ url: String) -> (String, [String: String])? {
        guard url.hasPrefix("chat:") else {
            return nil
        }
        let rest = "chat://x/" + url.dropFirst(5)
        let components = URLComponents(string: rest) ?? rest.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URLComponents(string: $0) }
        guard let components else {
            return nil
        }
        var params: [String: String] = [:]
        for item in components.queryItems ?? [] {
            params[item.name] = item.value ?? ""
        }
        let command = components.path.split(separator: "/").last.map(String.init) ?? "/"
        return (command, params)
    }
}

public enum HTMLBubbleMarkup {
    public static func containsBodyTag(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        let count = bytes.count
        if count < 5 {
            return false
        }
        var i = 0
        while i <= count - 5 {
            if bytes[i] == 0x3C, bytes[i + 1] | 0x20 == 0x62, bytes[i + 2] | 0x20 == 0x6F, bytes[i + 3] | 0x20 == 0x64, bytes[i + 4] | 0x20 == 0x79 {
                return true
            }
            i += 1
        }
        return false
    }

    public static func wrap(_ body: String, dark: Bool, outgoing: Bool, activeKeys: [String]) -> String {
        if containsBodyTag(body) {
            return body.drop(while: { $0.isWhitespace }).range(of: "<!doctype", options: [.caseInsensitive, .anchored]) == nil ? "<!doctype html>" + body : body
        }
        var classes = [dark ? "lc-dark" : "lc-light", outgoing ? "lc-out" : "lc-in"]
        classes.append(contentsOf: activeKeys.map { "on-\($0)" })
        return "<!doctype html><body class=\"\(classes.joined(separator: " "))\">" + body
    }

    public static func escape(_ text: String) -> String {
        return text.replacingOccurrences(of: "&", with: "&amp;", options: .literal)
            .replacingOccurrences(of: "<", with: "&lt;", options: .literal)
            .replacingOccurrences(of: ">", with: "&gt;", options: .literal)
            .replacingOccurrences(of: "\n", with: "<br>", options: .literal)
    }
}

public struct HTMLBubbleUserActionGate {
    public static let defaultInputWindow: TimeInterval = 2
    public static let defaultMinimumInterval: TimeInterval = 0.7

    public let inputWindow: TimeInterval
    public let minimumInterval: TimeInterval
    private var lastAllowed: TimeInterval = -.infinity

    public init(inputWindow: TimeInterval = defaultInputWindow, minimumInterval: TimeInterval = defaultMinimumInterval) {
        self.inputWindow = inputWindow
        self.minimumInterval = minimumInterval
    }

    public mutating func allow(now: TimeInterval, sinceInput: TimeInterval) -> Bool {
        guard sinceInput >= 0, sinceInput <= inputWindow, now - lastAllowed >= minimumInterval else {
            return false
        }
        lastAllowed = now
        return true
    }

    public mutating func reset() {
        lastAllowed = -.infinity
    }
}
