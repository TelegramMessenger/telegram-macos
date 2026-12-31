import Foundation
import PlatformServices

enum WindowsFilePath {
    static func windowsPath(from url: URL) -> String? {
        guard url.isFileURL, url.query == nil, url.fragment == nil,
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              parts.user == nil, parts.password == nil, parts.port == nil,
              !parts.percentEncodedPath.lowercased().contains("%2f"),
              !parts.percentEncodedPath.lowercased().contains("%5c"),
              !parts.percentEncodedPath.contains("%00") else { return nil }
        var path = parts.path.replacingOccurrences(of: "/", with: "\\", options: .literal)
        if let host = parts.host, !host.isEmpty,
           !(host.lowercased() == "localhost" && hasDriveRoot(path.dropFirst())) {
            path = "\\\\" + host + path
        } else if path.hasPrefix("\\"), !path.hasPrefix("\\\\") {
            path.removeFirst()
        }
        if path.utf8.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    static func fileURL(from rawPath: String, isDirectory: Bool) -> URL? {
        guard let path = normalizeReturnedPath(rawPath) else { return nil }
        var parts = URLComponents()
        parts.scheme = "file"
        parts.host = ""
        var normalized = (path.hasPrefix("\\\\") ? "" : "/") + path.replacingOccurrences(of: "\\", with: "/", options: .literal)
        if isDirectory, !normalized.hasSuffix("/") {
            normalized.append("/")
        }
        parts.path = normalized
        return parts.url
    }

    static func normalizeReturnedPath(_ raw: String, trimmingTrailingSeparator: Bool = false) -> String? {
        guard !raw.isEmpty, raw.utf16.count < 32_768,
              !raw.utf8.contains(where: { $0 < 32 }) else { return nil }
        var path = raw
        if path.hasPrefix("\\\\?\\") {
            let remainder = String(path.dropFirst(4))
            if remainder.count > 4, remainder.prefix(4).lowercased() == "unc\\" {
                path = "\\\\" + remainder.dropFirst(4)
            } else {
                path = remainder
            }
        }
        if trimmingTrailingSeparator, path.count > 3, path.hasSuffix("\\") {
            path.removeLast()
        }
        return validWindowsPath(path) ? path : nil
    }

    static func validWindowsPath(_ path: String) -> Bool {
        guard path.utf16.count < 32_768,
              !path.utf8.contains(where: { $0 < 32 || $0 == 47 }) else { return false }
        if path.hasPrefix("\\\\") { return hasShare(path) }
        return hasDriveRoot(path[...])
    }

    private static func hasShare(_ path: String) -> Bool {
        let parts = path.unicodeScalars.dropFirst(2).split(separator: "\\", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty, parts[1].first != "\\" else { return false }
        return ![".", "?"].contains(String(parts[0]))
    }

    private static func hasDriveRoot(_ path: Substring) -> Bool {
        let prefix = Array(path.utf8.prefix(3))
        return prefix.count == 3 && (65...90).contains(prefix[0] & 0xdf) && prefix[1] == 58 && prefix[2] == 92
    }
}

extension WindowsFilePath {
    static func isLocalItem(_ path: String) -> Bool {
        guard !path.hasPrefix("\\") else { return false }
        let relative = path.unicodeScalars.dropFirst(3)
        return relative.isEmpty || relative.split(separator: "\\", omittingEmptySubsequences: false).allSatisfy(isItemName)
    }

    private static func isItemName(_ name: Substring.UnicodeScalarView) -> Bool {
        !name.isEmpty && name.last != "." && name.last != " " && !name.contains(where: { "<>:\"|?*".unicodeScalars.contains($0) })
            && !PlatformDownloadName.isWindowsDeviceName(String(name))
    }
}
