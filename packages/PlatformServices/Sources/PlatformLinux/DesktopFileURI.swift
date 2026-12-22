import Foundation

enum DesktopFileURI {
    static func fileURL(_ uri: String, isDirectory: Bool) -> URL? {
        let scheme = "file://"
        guard uri.lowercased().hasPrefix(scheme), !uri.contains("?"), !uri.contains("#") else { return nil }
        let rest = uri.dropFirst(scheme.count)
        guard let slash = rest.firstIndex(of: "/"), ["", "localhost"].contains(rest[..<slash].lowercased()),
              let path = String(rest[slash...]).removingPercentEncoding, !path.contains("\0") else { return nil }
        return URL(fileURLWithPath: path, isDirectory: isDirectory)
    }
}
