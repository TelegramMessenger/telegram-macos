import Foundation

enum DesktopFileURI {
    static func fileURL(_ uri: String, isDirectory: Bool) -> URL? {
        let lower = uri.lowercased()
        guard lower.hasPrefix("file:/"), !lower.contains("%2f"), !uri.contains("?"), !uri.contains("#") else { return nil }
        let location = uri.dropFirst("file:".count)
        let rest = location.hasPrefix("//") ? location.dropFirst(2) : location
        guard let slash = rest.firstIndex(of: "/"), ["", "localhost"].contains(rest[..<slash].lowercased()),
              let path = String(rest[slash...]).removingPercentEncoding, !path.contains("\0") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: isDirectory)
    }
}
