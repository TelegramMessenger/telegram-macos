import Foundation

public extension PlatformWorkspace {
    var defaultDownloadDirectory: String { DownloadDirectory.current }
    var revealsFiles: Bool { true }
}

enum DownloadDirectory {
    #if os(Linux) || os(Android)
    static let current = resolve(home: FileManager.default.homeDirectoryForCurrentUser.path, environment: ProcessInfo.processInfo.environment)
    #elseif os(Windows)
    static let current = resolve(downloads: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
    #else
    static let current = resolve(downloads: nil)
    #endif

    static func resolve(downloads: URL?) -> String {
        downloads?.path ?? ("~/Downloads/" as NSString).expandingTildeInPath
    }

    static func resolve(home defaultHome: String, environment: [String: String] = [:]) -> String {
        func absolute(_ key: String) -> String? { environment[key].flatMap { $0.unicodeScalars.first == "/" ? $0 : nil } }
        let home = absolute("HOME") ?? defaultHome
        let root = absolute("XDG_CONFIG_HOME") ?? home + "/.config"
        let file = URL(fileURLWithPath: root + "/user-dirs.dirs").resolvingSymlinksInPath().path
        let fallback = home + "/Downloads"
        let limit = 65536
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: file),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let size = attributes[.size] as? NSNumber, size.intValue <= limit,
              let handle = FileHandle(forReadingAtPath: file) else { return fallback }
        defer { handle.closeFile() }
        let data = handle.readData(ofLength: limit + 1)
        guard data.count <= limit, let text = String(data: data, encoding: .utf8) else { return fallback }
        let lines = text.unicodeScalars.split(separator: "\n")
        return lines.reversed().lazy.compactMap { downloadPath($0, home: home) }.first ?? fallback
    }

    private static func downloadPath(_ line: Substring.UnicodeScalarView, home: String) -> String? {
        let parts = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, String(parts[0]).trimmingCharacters(in: .whitespaces) == "XDG_DOWNLOAD_DIR" else { return nil }
        var input = parts[1].drop(while: \.properties.isWhitespace)
        guard input.popFirst() == "\"" else { return nil }
        var path = ""
        if input.starts(with: "$HOME/".unicodeScalars) || input.starts(with: "$HOME\"".unicodeScalars) {
            path = home
            input = input.dropFirst(5)
        } else if input.first != "/" { return nil }
        while let scalar = input.popFirst() {
            switch scalar {
            case "\"":
                let tail = input.drop(while: \.properties.isWhitespace)
                guard tail.isEmpty || tail.first == "#", !path.utf8.contains(0) else { return nil }
                while path.last == "/" && path != "/" { path.removeLast() }
                return path
            case "\\":
                guard let escaped = input.popFirst() else { return nil }
                path.unicodeScalars.append(escaped)
            case "$", "`": return nil
            default: path.unicodeScalars.append(scalar)
            }
        }
        return nil
    }
}
