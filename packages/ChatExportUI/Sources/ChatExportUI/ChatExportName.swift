import Foundation

struct ChatExportName {
    private let prefix: String
    private let stem: Substring
    private let fileExtension: Substring
    private let isDirectory: Bool
    private let stemLength: Int
    private let extensionLength: Int

    init(_ name: String, prefix: String = "", defaultExtension: String = "", isDirectory: Bool = false) {
        var cleaned = Self.clean(name)
        if !isDirectory, !cleaned.contains("."), !defaultExtension.isEmpty {
            cleaned += "." + Self.clean(defaultExtension)
        }
        if !isDirectory, let dot = cleaned.lastIndex(of: "."), dot != cleaned.startIndex, cleaned.index(after: dot) != cleaned.endIndex {
            stem = cleaned[..<dot]
            fileExtension = cleaned[dot...]
        } else {
            stem = cleaned[...]
            fileExtension = ""
        }
        self.prefix = prefix
        self.isDirectory = isDirectory
        stemLength = Self.length(stem)
        extensionLength = Self.length(fileExtension)
    }

    private static func clean(_ name: String) -> String {
        var result = name
        for character in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\n", "\r", "\t"] {
            result = result.replacingOccurrences(of: character, with: "_")
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "chat" : result
    }

    private static func length(_ value: some StringProtocol) -> Int {
        #if os(macOS)
        return value.decomposedStringWithCanonicalMapping.utf16.count
        #else
        return value.utf8.count
        #endif
    }

    func component(suffix: String = "") -> String {
        let available = 255 - Self.length(prefix) - Self.length(suffix)
        let keepsExtension = extensionLength < available
        let stemLimit = available - (keepsExtension ? extensionLength : 0)
        let extensionPart = keepsExtension ? fileExtension : ""
        guard stemLength > stemLimit else {
            return prefix + stem + suffix + extensionPart
        }

        var remaining = stemLimit
        let shortened = stem.prefix { character in
            remaining -= Self.length(String(character))
            return remaining >= 0
        }.trimmingCharacters(in: .whitespaces)
        let fallback = stemLimit >= "chat".count ? "chat" : "_"
        return prefix + (shortened.isEmpty ? fallback : shortened) + suffix + extensionPart
    }

    func availableURL(in directory: URL) -> URL {
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "" : "_\(attempt)"
            let url = directory.appendingPathComponent(component(suffix: suffix), isDirectory: isDirectory)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            attempt += 1
        }
    }
}
