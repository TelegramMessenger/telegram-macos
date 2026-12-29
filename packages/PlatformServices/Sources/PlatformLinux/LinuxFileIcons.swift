import Foundation
import PlatformServices
import TelegramRust

public struct LinuxThemeIcon: Equatable {
    public let identifier: String
    public let pixels: ClosedRange<Int>

    public init(identifier: String, pixels: ClosedRange<Int>) {
        self.identifier = identifier
        self.pixels = pixels
    }
}

public protocol LinuxIconTheme: AnyObject {
    func mimeType(forFileName name: String) -> String?
    func icons(named name: String) -> [LinuxThemeIcon]
}

enum LinuxFileIcons {
    enum Input {
        case path(String)
        case fileExtension(String)

        func names(in theme: LinuxIconTheme, database: Database = system) -> [String] {
            let name: String
            let query: () -> String?
            switch self {
            case let .path(path):
                guard !path.utf8.contains(0) else { return [] }
                if path.isEmpty { return ["unknown"] }
                var directory = ObjCBool(false)
                if FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue {
                    return ["folder", "inode-directory"]
                }
                name = path.pathWithSingleSlashes.lastPathComponent
                query = { database.mimeType(forName: name) }
            case let .fileExtension(value):
                let ext = value.hasPrefix(".") ? String(value.dropFirst()) : value
                if ext.isEmpty { return ["unknown"] }
                guard ext.utf8.count <= 255, !ext.unicodeScalars.contains(where: { $0 == "/" || $0 == "\\" || $0.value == 0 }) else { return [] }
                name = "file." + ext
                query = { database.mimeType(forExtension: value) }
            }
            guard let mime = theme.mimeType(forFileName: name) ?? query() else { return ["unknown"] }
            return database.names(for: mime.lowercased())
        }
    }

    private static let system = Database(ProcessInfo.processInfo.environment, home: NSHomeDirectory())

    final class Database {
        private let id: UInt64

        init(_ environment: [String: String], home: String) {
            func value(_ name: String, _ fallback: String) -> String { environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? fallback }
            let dataHome = environment["XDG_DATA_HOME"] ?? ""
            let directories = [dataHome.hasPrefix("/") ? dataHome : home + "/.local/share"] + value("XDG_DATA_DIRS", "/usr/local/share:/usr/share").components(separatedBy: ":")
            var input: [UInt8] = []
            for directory in directories where directory.hasPrefix("/") && !directory.split(separator: "/").contains("..") {
                for file in ["aliases", "icons", "subclasses", "generic-icons", "globs2"] {
                    let data = Self.contents(directory + "/mime/" + file) ?? Data()
                    withUnsafeBytes(of: UInt32(data.count).littleEndian) { input.append(contentsOf: $0) }
                    input += data
                }
            }
            input.append(0)
            id = telegram_mime_load(0, input, input.count).object ?? 0
        }

        deinit { _ = loom_bridge_free(id) }

        static func contents(_ path: String, limit: Int = 16 * 1024 * 1024) -> Data? {
            Platform.current.regularFiles.readFile(URL(fileURLWithPath: path).resolvingSymlinksInPath(), maximumBytes: limit).map { Data($0.bytes) }
        }

        private func ask(_ question: (UInt64, UnsafePointer<UInt8>, Int) -> TelegramRustAnswer, _ text: String) -> String? {
            let input = [UInt8](text.utf8) + [0]
            return question(id, input, input.count - 1).bytes.map { String(decoding: $0, as: UTF8.self) }
        }

        func mimeType(forName name: String) -> String? {
            ask(telegram_mime_of_name, name)
        }

        func names(for type: String) -> [String] {
            ask(telegram_mime_icon_names, type)?.components(separatedBy: "\n") ?? ["unknown"]
        }

        func mimeType(forExtension ext: String) -> String? {
            ask(telegram_mime_of_extension, ext)
        }

        func filenameExtension(forMIMEType type: String) -> String? {
            ask(telegram_mime_extension, type)
        }
    }

    static func mimeType(forExtension ext: String) -> String? {
        system.mimeType(forExtension: ext)
    }

    static func filenameExtension(forMIMEType type: String) -> String? {
        system.filenameExtension(forMIMEType: type)
    }

    static func image<Image>(for input: Input, size: CGSize, theme: LinuxIconTheme, database: Database = system,
                             load: (LinuxThemeIcon, Int) -> Image?) -> Image? {
        guard size.width > 0, size.height > 0, size.width <= 1024, size.height <= 1024 else { return nil }
        let pixels = Int(max(size.width, size.height).rounded(.up))
        var attempted = Set<String>()
        for name in input.names(in: theme, database: database) {
            let candidates = theme.icons(named: name).filter { $0.pixels.lowerBound > 0 }
            func distance(_ icon: LinuxThemeIcon) -> Int {
                max(0, icon.pixels.lowerBound - pixels, pixels - icon.pixels.upperBound)
            }
            for icon in candidates.sorted(by: { distance($0) < distance($1) }) where attempted.insert(icon.identifier).inserted {
                if let image = load(icon, pixels) { return image }
            }
        }
        return nil
    }
}
