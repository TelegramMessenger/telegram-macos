import Foundation

public protocol WindowsBrowserShell: WindowsShellBus {
    func defaultProgID(forURLScheme scheme: String) -> String?
    func openBrowserItem(_ uri: String, progID: String)
}

struct WindowsBrowser {
    static let scheme = "windows-browser"
    let application: URL
    let progID: String

    init?(webScheme: String, shell: WindowsBrowserShell) {
        guard webScheme == "https" || webScheme == "http",
              let id = shell.defaultProgID(forURLScheme: webScheme),
              !id.isEmpty, id.utf16.count <= 255,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }),
              id.first != ".", id.last != ".",
              let url = URL(string: "\(Self.scheme)://\(webScheme)/\(id)") else { return nil }
        application = url
        progID = id
    }

    init?(application: URL, shell: WindowsBrowserShell) {
        guard let scheme = application.host else { return nil }
        self.init(webScheme: scheme, shell: shell)
        guard self.application == application else { return nil }
    }

    static func webScheme(_ url: URL) -> String? {
        guard let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              url.user == nil, url.password == nil else { return nil }
        return scheme
    }

    static func fileURI(_ url: URL) -> String? {
        guard !url.hasDirectoryPath, !url.absoluteString.contains("%00"),
              let path = WindowsFilePath.windowsPath(from: url),
              path.count > 3, WindowsFilePath.isLocalItem(path) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)?.absoluteString
    }
}
