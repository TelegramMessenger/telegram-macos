import Foundation
import TelegramRust

public enum LoomSkinFolder {
    public struct Failure: Error, CustomStringConvertible {
        public let description: String
        init(_ description: String) { self.description = description }
    }

    public static let parts = ["manifest.json", "theme.json", "style.json", "palette.json"]
    public static let single = "skin.json"
    public static let maximumFiles = 4096
    public static let maximumFolderBytes = 16 << 20
    private static let sourceGroups: [(kind: String, directory: String, suffix: String)] = [
        ("screens", "", ".loom"), ("replacements", "replacements", ".loom"), ("components", "components", ".loom"), ("icons", "icons", ".svg")
    ]
    public static var contractVersions: [String: Int] { LoomSkinContracts.all.mapValues(\.version) }

    private static func matches(_ name: String, suffix: String) -> Bool {
        suffix == ".loom" ? LoomScreenExamples.isScreenSource(name) : name.hasSuffix(suffix)
    }

    public static func isFolder(_ url: URL) -> Bool {
        ([single] + parts).contains { FileManager.default.fileExists(atPath: url.appendingPathComponent($0).path) }
    }

    public static func read(_ folder: URL, limit: Int = 2 << 20) throws -> [String: String] {
        let manager = FileManager.default
        var files = [String: String]()
        var total = 0
        func add(_ url: URL, as path: String) throws {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true else { return }
            total += values.fileSize ?? 0
            guard total <= limit, files.count < maximumFiles else { throw Failure("Reduce the skin folder to \(limit) bytes.") }
            guard let text = String(data: try Data(contentsOf: url), encoding: .utf8) else { throw Failure("Save \(path) as UTF-8.") }
            files[path] = LoomTelegramResources.normalized(text)
        }
        for name in [single] + parts where manager.fileExists(atPath: folder.appendingPathComponent(name).path) {
            try add(folder.appendingPathComponent(name), as: name)
        }
        for group in sourceGroups {
            let directory = group.directory.isEmpty ? folder : folder.appendingPathComponent(group.directory)
            let entries = (try? manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []
            for url in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) where matches(url.lastPathComponent, suffix: group.suffix) {
                try add(url, as: group.directory.isEmpty ? url.lastPathComponent : group.directory + "/" + url.lastPathComponent)
            }
        }
        return files
    }

    public static func packed(_ files: [String: String], versions: [String: Int] = contractVersions) throws -> Data {
        var input = request(versions)
        for (path, text) in files {
            append(path, to: &input)
            append(text, to: &input)
        }
        return Data(try result(telegram_skin_folder_pack(0, input, input.count)))
    }

    public static func package(_ files: [String: String], versions: [String: Int] = contractVersions) throws -> [String: Any] {
        var outline = files
        for path in files.keys where path.hasSuffix(".loom") || path.hasSuffix(".svg") { outline[path] = "" }
        guard var object = try JSONSerialization.jsonObject(with: packed(outline, versions: versions)) as? [String: Any] else {
            throw Failure("The skin folder could not be converted.")
        }
        for group in sourceGroups {
            guard let entries = object[group.kind] as? [String: Any] else { continue }
            let directory = group.directory.isEmpty ? "" : group.directory + "/"
            object[group.kind] = Dictionary(uniqueKeysWithValues: entries.map { name, value in
                (name, (value as? String == "" ? files[directory + name + group.suffix] : nil) ?? value)
            })
        }
        return object
    }

    public static func data(_ package: [String: Any]) throws -> Data {
        try JSONSerialization.data(withJSONObject: package, options: [.sortedKeys])
    }

    public static func files(_ package: [String: Any], versions: [String: Int] = contractVersions) throws -> [String: String] {
        try files(data(package), versions: versions)
    }

    public static func files(_ package: Data, versions: [String: Int] = contractVersions) throws -> [String: String] {
        var input = request(versions)
        input.append(contentsOf: package)
        var rest = try result(telegram_skin_folder_split(0, input, input.count))
        var files = [String: String]()
        func field() throws -> String {
            guard rest.count >= 4 else { throw Failure("The skin folder could not be converted.") }
            let length = rest.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
            rest = rest.dropFirst(4)
            guard rest.count >= length else { throw Failure("The skin folder could not be converted.") }
            defer { rest = rest.dropFirst(length) }
            return String(decoding: rest.prefix(length), as: UTF8.self)
        }
        while !rest.isEmpty {
            let path = try field()
            files[path] = try field()
        }
        return files
    }

    private static func append(_ text: String, to input: inout [UInt8]) {
        append(text.utf8.count, to: &input)
        input.append(contentsOf: text.utf8)
    }

    private static func append(_ count: Int, to input: inout [UInt8]) {
        for shift in stride(from: 0, to: 32, by: 8) { input.append(UInt8(truncatingIfNeeded: count >> shift)) }
    }

    private static func request(_ versions: [String: Int]) -> [UInt8] {
        var input = [UInt8]()
        append(versions.count, to: &input)
        for (name, version) in versions {
            append(name, to: &input)
            append(String(version), to: &input)
        }
        return input
    }

    private static func result(_ answer: TelegramRustAnswer) throws -> ArraySlice<UInt8> {
        guard let bytes = answer.bytes, let state = bytes.first else { throw Failure("The skin folder could not be converted.") }
        guard state == 0 else { throw Failure(String(decoding: bytes.dropFirst(), as: UTF8.self)) }
        return bytes.dropFirst()
    }
}
