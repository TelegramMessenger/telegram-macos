import Foundation

public protocol LinuxBrowserBus: PortalWorkspaceBus {
    func defaultDesktopID(for contentType: String) -> String?
    func openBrowser(_ desktopID: String, uris: [String])
}

enum LinuxBrowser {
    static let scheme = "linux-browser"

    static func webScheme(_ url: URL) -> String? {
        guard let value = url.scheme?.lowercased(), value == "https" || value == "http",
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return value
    }

    static func lookup(_ webScheme: String, on bus: LinuxBrowserBus) -> URL? {
        guard let id = bus.defaultDesktopID(for: "x-scheme-handler/" + webScheme),
              id.utf8.count <= 255, id.hasSuffix(".desktop"), id.first?.isLetter == true,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "+-._".contains($0)) }) else { return nil }
        return URL(string: "\(scheme)://\(webScheme)/\(id)")
    }

    static func resolve(_ target: URL, on bus: LinuxBrowserBus) -> String? {
        guard let webScheme = target.host, webScheme == "https" || webScheme == "http",
              let current = lookup(webScheme, on: bus), current == target else { return nil }
        return current.lastPathComponent
    }
}
