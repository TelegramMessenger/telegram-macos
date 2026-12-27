import Foundation
import TelegramRust

package struct ChatExportName {
    package enum LengthUnit: UInt8 {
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
    }

    private static let anyVolume: UInt8 = 3

    private let name: String
    private let prefix: String
    private let defaultExtension: String
    private let isDirectory: Bool
    private var isNeutral = false

    package init(_ name: String, prefix: String = "", defaultExtension: String = "", isDirectory: Bool = false) {
        self.name = name
        self.prefix = prefix
        self.defaultExtension = defaultExtension
        self.isDirectory = isDirectory
    }

    package var neutral: ChatExportName {
        var name = self
        name.isNeutral = true
        return name
    }

    package func createdFolder(in directory: URL) -> URL {
        let url = availableURL(in: directory)
        let isCreated = (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil
        return isCreated ? url : neutral.availableURL(in: directory)
    }

    package func component(lengthUnit: LengthUnit, suffix: String = "") -> String {
        return component(unit: lengthUnit.rawValue, suffix: suffix) ?? prefix + "_" + suffix
    }

    private func component(unit: UInt8, suffix: String) -> String? {
        let text = ExportText {
            $0.put(tag: unit)
            $0.put(isDirectory)
            $0.put(isNeutral)
            for part in [name, prefix, defaultExtension, suffix] { $0.put(part) }
        }
        return (try? text.answer(telegram_export_name)).map { String(decoding: $0, as: UTF8.self) }
    }

    private func lengthUnitForCollisions(in directory: URL) -> LengthUnit {
        #if os(macOS)
        return component(unit: Self.anyVolume, suffix: "") == nil ? .forVolume(containing: directory) : .utf8
        #else
        return .forVolume(containing: directory)
        #endif
    }

    package func availableURL(in directory: URL, lengthUnit: LengthUnit? = nil) -> URL {
        let lengthUnit = lengthUnit ?? lengthUnitForCollisions(in: directory)
        var attempt = 1
        while true {
            let suffix = attempt == 1 ? "" : "_\(attempt)"
            let url = directory.appendingPathComponent(component(lengthUnit: lengthUnit, suffix: suffix), isDirectory: isDirectory)
            if !FileManager.default.fileExists(atPath: url.path) {
                return url
            }
            attempt += 1
        }
    }
}
