import Foundation
import PlatformServices

package struct ChatExportName {
    package enum LengthUnit {
        case utf8
        case decomposedUTF16
        case windows

        package static func forVolume(containing directory: URL) -> Self {
            #if os(macOS)
            if #available(macOS 13.3, *),
               let volume = try? directory.resourceValues(forKeys: [.volumeIsLocalKey, .volumeTypeNameKey, .isSymbolicLinkKey]),
               volume.isSymbolicLink == false, let local = volume.volumeIsLocal, let type = volume.volumeTypeName {
                return local && (type == "apfs" || type == "hfs") ? .decomposedUTF16 : .utf8
            }
            var fileSystem = statfs()
            var path = directory
            while statfs(path.path, &fileSystem) != 0 {
                guard errno == ENOENT else { return .utf8 }
                let parent = path.deletingLastPathComponent()
                guard parent.path != path.path else { return .utf8 }
                path = parent
            }
            guard fileSystem.f_flags & UInt32(MNT_LOCAL) != 0 else { return .utf8 }
            let type = fileSystem.f_fstypename
            let bytes = [type.0, type.1, type.2, type.3, type.4].prefix { $0 != 0 }
            let name = String(decoding: bytes.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return name == "apfs" || name == "hfs" ? .decomposedUTF16 : .utf8
            #elseif os(Windows)
            return .windows
            #else
            return .utf8
            #endif
        }

        fileprivate func length(_ value: some StringProtocol) -> Int {
            switch self {
            case .utf8:
                return value.utf8.count
            case .decomposedUTF16:
                return value.decomposedStringWithCanonicalMapping.utf16.count
            case .windows:
                return value.utf16.count
            }
        }

        fileprivate func valid(_ name: String) -> String {
            return self == .windows ? PlatformDownloadName.windowsComponent(name) ?? "_" : name
        }
    }

    private let prefix: String
    private let stem: Substring
    private let fileExtension: Substring
    private let isDirectory: Bool

    package init(_ name: String, prefix: String = "", defaultExtension: String = "", isDirectory: Bool = false) {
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

    package var neutral: ChatExportName {
        let isPlain = fileExtension.count <= 16 && fileExtension.dropFirst().allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        return ChatExportName(isDirectory ? "chat" : "file" + (isPlain ? fileExtension : ""), prefix: prefix, isDirectory: isDirectory)
    }

    package func createdFolder(in directory: URL) -> URL {
        let url = availableURL(in: directory)
        let isCreated = (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil
        return isCreated ? url : neutral.availableURL(in: directory)
    }

    private static func clean(_ name: String) -> String {
        var result = name
        for character in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", "\0", "\n", "\r", "\t"] {
            result = result.replacingOccurrences(of: character, with: "_", options: .literal)
        }
        result = result.trimmingCharacters(in: .whitespaces)
        return result.isEmpty ? "chat" : result
    }

    package func component(lengthUnit: LengthUnit, suffix: String = "") -> String {
        return lengthUnit.valid(componentBuilder(lengthUnit: lengthUnit)(suffix))
    }

    private func componentBuilder(lengthUnit: LengthUnit) -> (String) -> String {
        let availableWithPrefix = 255 - lengthUnit.length(prefix)
        let measuredStem = lengthUnit == .decomposedUTF16 ? Substring(stem.decomposedStringWithCanonicalMapping) : stem
        let stemLength = lengthUnit == .utf8 ? measuredStem.utf8.count : measuredStem.utf16.count
        let extensionLength = lengthUnit.length(fileExtension)
        var lastFit: (limit: Int, head: String)?
        return { suffix in
            let available = availableWithPrefix - lengthUnit.length(suffix)
            let keepsExtension = extensionLength < available
            let stemLimit = available - (keepsExtension ? extensionLength : 0)
            let extensionPart = keepsExtension ? fileExtension : ""
            guard stemLength > stemLimit else {
                return prefix + stem + suffix + extensionPart
            }

            if let lastFit, lastFit.limit == stemLimit {
                return lastFit.head + suffix + extensionPart
            }
            var remaining = stemLimit
            let fitting = measuredStem.prefix { character in
                remaining -= lengthUnit == .utf8 ? character.utf8.count : character.utf16.count
                return remaining >= 0
            }
            let shortened = (lengthUnit == .decomposedUTF16 ? stem.prefix(fitting.count) : fitting).trimmingCharacters(in: .whitespaces)
            let fallback = stemLimit >= "chat".count ? "chat" : "_"
            let head = prefix + (shortened.isEmpty ? fallback : shortened)
            lastFit = (stemLimit, head)
            return head + suffix + extensionPart
        }
    }

    private func lengthUnitForCollisions(in directory: URL) -> LengthUnit {
        #if os(macOS)
        let limit = 255 - "_\(Int.max)".utf8.count
        if prefix.utf8.count + stem.utf8.count + fileExtension.utf8.count > limit
            || (prefix + stem + fileExtension).decomposedStringWithCanonicalMapping.utf16.count > limit {
            return .forVolume(containing: directory)
        }
        return .utf8
        #else
        return .forVolume(containing: directory)
        #endif
    }

    package func availableURL(in directory: URL, lengthUnit: LengthUnit? = nil) -> URL {
        let lengthUnit = lengthUnit ?? lengthUnitForCollisions(in: directory)
        let component = componentBuilder(lengthUnit: lengthUnit)
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "" : "_\(attempt)"
            let url = directory.appendingPathComponent(lengthUnit.valid(component(suffix)), isDirectory: isDirectory)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            attempt += 1
        }
    }
}
