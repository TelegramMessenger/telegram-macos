import Foundation
import Localization

public enum LocalWebWidget {
    public static let hosts = ["cdnjs.cloudflare.com", "cdn.jsdelivr.net", "unpkg.com"]
    public static let maxBytes = 2 * 1024 * 1024
    public static let maxLive = 3
    public static let messageHandler = "widget"
    public static let defaultHeight: Int32 = 360
    public static let minHeight: Int32 = 120
    public static let maxHeight: Int32 = 1600
    public static let refusal = strings().localWebWidgetRefusal
    public static let fallback = strings().localWebWidgetFallback

    private static let prefixes: [String: String] = ["cdn.jsdelivr.net": "/npm/"]

    public static var contentSecurityPolicy: String {
        let sources = hosts.map { "https://\($0)" }.joined(separator: " ")
        return "default-src 'none'; script-src 'unsafe-inline' \(sources); style-src 'unsafe-inline' \(sources); img-src data: blob: \(sources); font-src data: \(sources); media-src data: blob:; worker-src blob:; connect-src 'none'; frame-src 'none'; child-src 'none'; object-src 'none'; base-uri 'none'; form-action 'none'"
    }

    public static var contentRules: String {
        var rules: [[String: Any]] = [["trigger": ["url-filter": ".*"], "action": ["type": "block"]]]
        var filters = ["^about:", "^data:", "^blob:"]
        for host in hosts {
            filters.append("^https://" + host.replacingOccurrences(of: ".", with: "\\.") + (prefixes[host] ?? "/"))
        }
        for filter in filters {
            rules.append(["trigger": ["url-filter": filter], "action": ["type": "ignore-previous-rules"]])
        }
        let data = (try? JSONSerialization.data(withJSONObject: rules, options: [.sortedKeys])) ?? Data("[]".utf8)
        return String(decoding: data, as: UTF8.self)
    }

    public static func allowsLoad(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "about", "data", "blob":
            return true
        case "https":
            guard let host = url.host?.lowercased(), hosts.contains(host) else {
                return false
            }
            return url.path.hasPrefix(prefixes[host] ?? "/")
        default:
            return false
        }
    }

    public static func allowsNavigation(_ url: URL?, initial: Bool) -> Bool {
        guard initial else {
            return false
        }
        return url == nil || url?.scheme?.lowercased() == "about"
    }

    public static var bridgeScript: String {
        return """
        (function () {
          var post = function (message) {
            try { window.webkit.messageHandlers.\(messageHandler).postMessage(message); } catch (error) {}
          };
          var last = 0;
          var measure = function () {
            var body = document.body, root = document.documentElement;
            var height = Math.ceil(Math.max(body ? body.scrollHeight : 0, root ? root.scrollHeight : 0));
            if (height > 0 && Math.abs(height - last) > 1) {
              last = height;
              post({ type: "size", height: height });
            }
          };
          window.TelegramWebWidget = {
            resize: function (height) { post({ type: "size", height: Math.ceil(Number(height) || 0) }); },
            done: function () { post({ type: "done" }); }
          };
          window.addEventListener("load", function () {
            measure();
            if (window.ResizeObserver && document.body) {
              new ResizeObserver(measure).observe(document.body);
            }
          });
        })();
        """
    }

    public static func page(_ html: String) -> String {
        let meta = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(contentSecurityPolicy)\">"
        let lowered = html.lowercased()
        if let head = lowered.range(of: "<head"), let close = lowered[head.upperBound...].firstIndex(of: ">") {
            let offset = lowered.distance(from: lowered.startIndex, to: close)
            let index = html.index(html.startIndex, offsetBy: offset + 1)
            return String(html[..<index]) + meta + String(html[index...])
        }
        if let root = lowered.range(of: "<html"), let close = lowered[root.upperBound...].firstIndex(of: ">") {
            let offset = lowered.distance(from: lowered.startIndex, to: close)
            let index = html.index(html.startIndex, offsetBy: offset + 1)
            return String(html[..<index]) + "<head>" + meta + "</head>" + String(html[index...])
        }
        return "<head>" + meta + "</head>" + html
    }

    public static func height(_ reported: Int) -> Int32 {
        return Int32(clamping: max(Int(minHeight), min(Int(maxHeight), reported)))
    }

    public static func blocksSending(_ records: [AIAssistantRecord]) -> Bool {
        return records.contains { $0.widget?.isWeb == true }
    }
}

public final class LocalWebWidgetPool<Key: Hashable> {
    public let limit: Int
    public private(set) var live: [Key] = []

    public init(limit: Int = LocalWebWidget.maxLive) {
        self.limit = max(1, limit)
    }

    public func activate(_ key: Key) -> [Key] {
        live.removeAll { $0 == key }
        live.append(key)
        guard live.count > limit else {
            return []
        }
        let evicted = Array(live.prefix(live.count - limit))
        live.removeFirst(live.count - limit)
        return evicted
    }

    public func release(_ key: Key) {
        live.removeAll { $0 == key }
    }

    public func isLive(_ key: Key) -> Bool {
        return live.contains(key)
    }
}
