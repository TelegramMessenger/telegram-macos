import Foundation
#if os(macOS)
import Darwin
#endif

struct ChatExportName {
    enum LengthUnit {
        case utf8
        case decomposedUTF16

        static func forVolume(containing directory: URL) -> Self {
            #if os(macOS)
            var fileSystem = statfs()
            var path = directory
            while statfs(path.path, &fileSystem) != 0 {
                guard errno == ENOENT else { return .utf8 }
                let parent = path.deletingLastPathComponent()
                guard parent.path != path.path else { return .utf8 }
                path = parent
            }
            if fileSystem.f_flags & UInt32(MNT_LOCAL) != 0 {
                let type = fileSystem.f_fstypename
                let bytes = [type.0, type.1, type.2, type.3, type.4].prefix { $0 != 0 }
                let name = String(decoding: bytes.map(UInt8.init(bitPattern:)), as: UTF8.self)
                if name == "apfs" || name == "hfs" {
                    return .decomposedUTF16
                }
            }
            #endif
            return .utf8
        }

        fileprivate func length(_ value: some StringProtocol) -> Int {
            switch self {
            case .utf8:
                return value.utf8.count
            case .decomposedUTF16:
                return value.decomposedStringWithCanonicalMapping.utf16.count
            }
        }
    }

    private let prefix: String
    private let stem: Substring
    private let fileExtension: Substring
    private let isDirectory: Bool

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
    }

    private static func clean(_ name: String) -> String {
        var result = name
        for character in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\n", "\r", "\t"] {
            result = result.replacingOccurrences(of: character, with: "_", options: .literal)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "chat" : result
    }

    func component(lengthUnit: LengthUnit, suffix: String = "") -> String {
        return componentBuilder(lengthUnit: lengthUnit)(suffix)
    }

    private func componentBuilder(lengthUnit: LengthUnit) -> (String) -> String {
        let availableWithPrefix = 255 - lengthUnit.length(prefix)
        let stemLength = lengthUnit.length(stem)
        let extensionLength = lengthUnit.length(fileExtension)
        return { suffix in
            let available = availableWithPrefix - lengthUnit.length(suffix)
            let keepsExtension = extensionLength < available
            let stemLimit = available - (keepsExtension ? extensionLength : 0)
            let extensionPart = keepsExtension ? fileExtension : ""
            guard stemLength > stemLimit else {
                return prefix + stem + suffix + extensionPart
            }

            var remaining = stemLimit
            let shortened = stem.prefix { character in
                remaining -= lengthUnit.length(String(character))
                return remaining >= 0
            }.trimmingCharacters(in: .whitespaces)
            let fallback = stemLimit >= "chat".count ? "chat" : "_"
            return prefix + (shortened.isEmpty ? fallback : shortened) + suffix + extensionPart
        }
    }

    func availableURL(in directory: URL, lengthUnit: LengthUnit? = nil) -> URL {
        let component = componentBuilder(lengthUnit: lengthUnit ?? .forVolume(containing: directory))
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "" : "_\(attempt)"
            let url = directory.appendingPathComponent(component(suffix), isDirectory: isDirectory)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            attempt += 1
        }
    }
}
