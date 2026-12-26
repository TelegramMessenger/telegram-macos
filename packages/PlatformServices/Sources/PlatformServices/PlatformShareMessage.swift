import Foundation

public enum PlatformShareMessage {
    public static let head = "telegram-files-1"
    public static let byteLimit = PlatformLinkMessage.byteLimit
    public static let fileLimit = 500

    public enum Refusal: Error, Equatable {
        case noFiles
        case tooLong(bytes: Int, limit: Int)
        case tooMany(count: Int, limit: Int)
        case notAPath(String)
    }

    public enum Argument: Equatable {
        case file(String)
        case refused(argument: String, reason: String)
    }

    public static func encode(_ paths: [String], windows: Bool = isWindows) -> Result<[UInt8], Refusal> {
        guard !paths.isEmpty else { return .failure(.noFiles) }
        guard paths.count <= fileLimit else { return .failure(.tooMany(count: paths.count, limit: fileLimit)) }
        if let wrong = paths.first(where: { !isAbsolutePath($0, windows: windows) }) { return .failure(.notAPath(wrong)) }
        let bytes = Array(([head] + paths).joined(separator: "\0").utf8)
        return bytes.count <= byteLimit ? .success(bytes) : .failure(.tooLong(bytes: bytes.count, limit: byteLimit))
    }

    public static func decode(_ bytes: [UInt8], windows: Bool = isWindows) -> [String]? {
        guard bytes.count <= byteLimit, bytes.starts(with: Array(head.utf8)), let text = String(bytes: bytes, encoding: .utf8) else { return nil }
        let parts = text.unicodeScalars.split(separator: "\0", omittingEmptySubsequences: false).map { String($0) }
        guard parts.count > 1, parts.count <= fileLimit + 1, parts[0] == head, parts.dropFirst().allSatisfy({ isAbsolutePath($0, windows: windows) }) else { return nil }
        return Array(parts.dropFirst())
    }

    public static func isAbsolutePath(_ path: String, windows: Bool = isWindows) -> Bool {
        guard !path.isEmpty, !path.unicodeScalars.contains("\0") else { return false }
        if windows {
            let scalars = Array(path.unicodeScalars)
            return scalars.count >= 3 && scalars[0].properties.isAlphabetic && scalars[0].isASCII && scalars[1] == ":" && (scalars[2] == "\\" || scalars[2] == "/")
                && !path.unicodeScalars.contains { $0.properties.generalCategory == .control }
        }
        return path.hasPrefix("/")
    }

    public static func resolve(_ arguments: [String], in folder: String, windows: Bool = isWindows) -> [Argument] {
        arguments.map { argument in
            guard !argument.isEmpty, !argument.unicodeScalars.contains("\0") else { return .refused(argument: argument, reason: "is not a file name") }
            if isLink(argument, windows: windows) { return .refused(argument: argument, reason: "is a link, not a file") }
            if isAbsolutePath(argument, windows: windows) { return .file(argument) }
            guard isRelative(argument, windows: windows), isAbsolutePath(folder, windows: windows) else { return .refused(argument: argument, reason: "is not a path that every program can read") }
            let separator = windows ? "\\" : "/"
            return .file(folder + (folder.hasSuffix(separator) ? "" : separator) + argument)
        }
    }

    static func isRelative(_ path: String, windows: Bool) -> Bool {
        guard windows else { return !path.hasPrefix("/") }
        return !path.hasPrefix("\\") && !path.hasPrefix("/") && !(path.unicodeScalars.count >= 2 && path.unicodeScalars.dropFirst().first == ":")
    }

    static func isLink(_ argument: String, windows: Bool) -> Bool {
        if argument.lowercased().hasPrefix("tg:") { return true }
        guard !argument.hasPrefix("/"), !argument.hasPrefix("."), let range = argument.range(of: "://") else { return false }
        return !argument[..<range.lowerBound].contains("/")
    }

    public static var isWindows: Bool {
        #if os(Windows)
        true
        #else
        false
        #endif
    }
}

public enum PlatformShareDelivery: Equatable {
    case delivered
    case refused(PlatformShareMessage.Refusal)
    case noAnswer
}
