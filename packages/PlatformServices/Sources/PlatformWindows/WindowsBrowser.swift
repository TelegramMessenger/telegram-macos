import Foundation

public protocol WindowsBrowserShell: AnyObject {
    func browserProgID(for scheme: String) -> String?
    func openBrowserURI(_ uri: String, using progID: String) -> Bool
}

public final class WindowsBrowser {
    private let shell: WindowsBrowserShell

    public init(shell: WindowsBrowserShell) {
        self.shell = shell
    }

    public static func isBrowserURL(_ url: URL) -> Bool {
        switch url.scheme?.lowercased() {
        case "http", "https": return url.host?.isEmpty == false
        default: return false
        }
    }

    public func progID(for url: URL) -> String? {
        guard Self.isBrowserURL(url), let scheme = url.scheme?.lowercased() else { return nil }
        for candidate in [scheme, scheme == "https" ? "http" : "https"] {
            if let progID = shell.browserProgID(for: candidate), Self.isValidProgID(progID) {
                return progID
            }
        }
        return nil
    }

    @discardableResult
    public func open(_ url: URL, matching probe: URL) -> Bool {
        guard let progID = progID(for: probe), let uri = Self.encodedURI(url) else { return false }
        return shell.openBrowserURI(uri, using: progID)
    }

    static func isValidProgID(_ progID: String) -> Bool {
        guard !progID.isEmpty, progID.utf8.count <= 255 else { return false }
        return progID.utf8.allSatisfy { byte in
            (48 ... 57).contains(byte) || (65 ... 90).contains(byte) || (97 ... 122).contains(byte) || byte == 46 || byte == 95 || byte == 45
        }
    }

    static func encodedURI(_ url: URL) -> String? {
        if Self.isBrowserURL(url) { return url.absoluteString }
        guard url.isFileURL, let path = WindowsFilePath.windowsPath(from: url) else { return nil }
        if path.split(separator: "\\", omittingEmptySubsequences: true).last?.contains(":") == true { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)?.absoluteString
    }
}
