import Foundation

public protocol WindowsBrowserShell: WindowsShellBus {
    func defaultProgID(forURLScheme scheme: String) -> String?
    func openBrowserItem(_ uri: String, progID: String)
}

extension WindowsBrowserShell {
    func browserID(_ scheme: String) -> String? {
        guard let id = defaultProgID(forURLScheme: scheme), !id.isEmpty, id.utf16.count <= 255,
              id.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "._-".contains($0)) }),
              id.first != ".", id.last != "." else { return nil }
        return id
    }
}

extension WindowsWorkspace {
    static func fileURI(_ url: URL) -> String? {
        guard !url.hasDirectoryPath, !url.absoluteString.contains("%00"),
              let path = WindowsFilePath.windowsPath(from: url),
              path.count > 3, WindowsFilePath.isLocalItem(path) else { return nil }
        return WindowsFilePath.fileURL(from: path, isDirectory: false)?.absoluteString
    }
}
