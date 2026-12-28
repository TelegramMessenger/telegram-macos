import Foundation
import TelegramRust

package struct ChatExportName {
    package enum LengthUnit: UInt8 {
        case utf8 = 0
        case decomposedUTF16 = 1
        case windows = 2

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

    private let rawName: String
    private let prefix: String
    private let defaultExtension: String
    private let isDirectory: Bool
    private let isNeutral: Bool

    package init(_ name: String, prefix: String = "", defaultExtension: String = "", isDirectory: Bool = false) {
        self.init(rawName: name, prefix: prefix, defaultExtension: defaultExtension, isDirectory: isDirectory, isNeutral: false)
    }

    private init(rawName: String, prefix: String, defaultExtension: String, isDirectory: Bool, isNeutral: Bool) {
        self.rawName = rawName
        self.prefix = prefix
        self.defaultExtension = defaultExtension
        self.isDirectory = isDirectory
        self.isNeutral = isNeutral
    }

    package var neutral: ChatExportName {
        ChatExportName(rawName: rawName, prefix: prefix, defaultExtension: defaultExtension, isDirectory: isDirectory, isNeutral: true)
    }

    package func createdFolder(in directory: URL) -> URL {
        let url = availableURL(in: directory)
        let isCreated = (try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)) != nil
        return isCreated ? url : neutral.availableURL(in: directory)
    }

    private func baseInput() -> [UInt8] {
        var input: [UInt8] = []
        ExportWire.appendBool(isDirectory, to: &input)
        ExportWire.appendString(rawName, to: &input)
        ExportWire.appendString(prefix, to: &input)
        ExportWire.appendString(defaultExtension, to: &input)
        return input
    }

    package func component(lengthUnit: LengthUnit, suffix: String = "") -> String {
        var input = baseInput()
        ExportWire.appendU8(lengthUnit.rawValue, to: &input)
        ExportWire.appendString(suffix, to: &input)
        guard let out = telegram_export_text_name(isNeutral ? 2 : 0, input, input.count).bytes else { return "_" }
        return String(decoding: out, as: UTF8.self)
    }

    private func lengthUnitForCollisions(in directory: URL) -> LengthUnit {
        #if os(macOS)
        if !isNeutral {
            let input = baseInput()
            if let out = telegram_export_text_name(1, input, input.count).bytes, out.first == 1 {
                return .utf8
            }
        }
        return .forVolume(containing: directory)
        #else
        return .forVolume(containing: directory)
        #endif
    }

    package func availableURL(in directory: URL, lengthUnit: LengthUnit? = nil) -> URL {
        let unit = lengthUnit ?? lengthUnitForCollisions(in: directory)
        let first = directory.appendingPathComponent(component(lengthUnit: unit), isDirectory: isDirectory)
        if !FileManager.default.fileExists(atPath: first.path) { return first }
        if isNeutral {
            var attempt = 2
            while true {
                let url = directory.appendingPathComponent(component(lengthUnit: unit, suffix: "_\(attempt)"), isDirectory: isDirectory)
                if !FileManager.default.fileExists(atPath: url.path) { return url }
                attempt += 1
            }
        }
        var start = 2
        let batch = 64
        while true {
            var input = baseInput()
            ExportWire.appendU8(unit.rawValue, to: &input)
            ExportWire.appendU32(start, to: &input)
            ExportWire.appendU32(batch, to: &input)
            guard let out = telegram_export_text_name(3, input, input.count).bytes else { return first }
            var cursor = 0
            guard let count = ExportWire.readU32(out, &cursor) else { return first }
            for _ in 0 ..< count {
                guard let name = ExportWire.readString(out, &cursor) else { break }
                let url = directory.appendingPathComponent(name, isDirectory: isDirectory)
                if !FileManager.default.fileExists(atPath: url.path) { return url }
            }
            start += batch
        }
    }
}
