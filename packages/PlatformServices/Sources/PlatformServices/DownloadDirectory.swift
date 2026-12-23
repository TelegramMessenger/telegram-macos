import Foundation

public extension PlatformWorkspace {
    var defaultDownloadDirectory: String { DownloadDirectory.current }
    var revealsFiles: Bool { true }
}

enum DownloadDirectory {
    static let current: String = {
        #if os(Linux)
        return resolve(home: FileManager.default.homeDirectoryForCurrentUser.path,
                       configHome: ProcessInfo.processInfo.environment["XDG_CONFIG_HOME"])
        #elseif os(Windows)
        return resolve(downloads: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first)
        #else
        return resolve(downloads: nil)
        #endif
    }()

    static func resolve(downloads: URL?) -> String {
        downloads?.path ?? ("~/Downloads/" as NSString).expandingTildeInPath
    }

    static func resolve(home: String, configHome: String?) -> String {
        let root = configHome.flatMap { $0.hasPrefix("/") ? $0 : nil } ?? home + "/.config"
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
        for line in text.split(whereSeparator: \.isNewline).reversed() {
            if let path = downloadPath(line, home: home) { return path }
        }
        return fallback
    }

    private static func downloadPath(_ line: Substring, home: String) -> String? {
        var input = line.drop(while: \.isWhitespace)
        let key = "XDG_DOWNLOAD_DIR"
        guard input.hasPrefix(key) else { return nil }
        input = input.dropFirst(key.count).drop(while: \.isWhitespace)
        guard input.popFirst() == "=" else { return nil }
        input = input.drop(while: \.isWhitespace)
        guard input.popFirst() == "\"" else { return nil }
        var path = ""
        if input.hasPrefix("$HOME/") || input.hasPrefix("$HOME\"") {
            path = home
            input = input.dropFirst(5)
        } else if input.first != "/" {
            return nil
        }
        while let character = input.popFirst() {
            switch character {
            case "\"":
                let tail = input.drop(while: \.isWhitespace)
                guard tail.isEmpty || tail.first == "#", !path.utf8.contains(0) else { return nil }
                while path.last == "/" && path != "/" { path.removeLast() }
                return path
            case "\\":
                guard let escaped = input.popFirst() else { return nil }
                path.append(escaped)
            case "$", "`": return nil
            default: path.append(character)
            }
        }
        return nil
    }
}
