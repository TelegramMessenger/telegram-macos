import Foundation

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

        func names(in theme: LinuxIconTheme, genericIcons: [String: String]) -> [String] {
            names(in: theme, database: Database(generic: genericIcons))
        }

        func names(in theme: LinuxIconTheme, database: Database = system) -> [String] {
            let name: String
            switch self {
            case let .path(path):
                guard !path.utf8.contains(0) else { return [] }
                if path.isEmpty { return ["unknown"] }
                var directory = ObjCBool(false)
                if FileManager.default.fileExists(atPath: path, isDirectory: &directory), directory.boolValue {
                    return ["folder", "inode-directory"]
                }
                name = (path as NSString).lastPathComponent
            case let .fileExtension(value):
                let ext = value.hasPrefix(".") ? String(value.dropFirst()) : value
                if ext.isEmpty { return ["unknown"] }
                guard ext.utf8.count <= 255, !ext.unicodeScalars.contains(where: { $0 == "/" || $0 == "\\" || $0.value == 0 }) else { return [] }
                name = "file." + ext
            }
            guard let mime = theme.mimeType(forFileName: name) else { return ["unknown"] }
            return database.names(for: mime.lowercased())
        }
    }

    private static let system = Database(ProcessInfo.processInfo.environment, home: NSHomeDirectory())

    struct Database {
        private var aliases: [String: String] = [:]
        private var icons: [String: String] = [:]
        private var parents: [String: [String]] = [:]
        private(set) var generic: [String: String] = [:]

        init(generic: [String: String]) { self.generic = generic }

        init(_ environment: [String: String], home: String) {
            func value(_ name: String, _ fallback: String) -> String { environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? fallback }
            let dataHome = environment["XDG_DATA_HOME"] ?? ""
            let directories = [dataHome.hasPrefix("/") ? dataHome : home + "/.local/share"] + value("XDG_DATA_DIRS", "/usr/local/share:/usr/share").components(separatedBy: ":")
            for directory in directories where directory.hasPrefix("/") && !directory.split(separator: "/").contains("..") {
                func read(_ file: String, icon: Bool, _ add: (String, String) -> Void) {
                    guard let data = FileManager.default.contents(atPath: directory + "/mime/" + file) else { return }
                    for line in String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline) {
                        let row = line.prefix { $0 != "#" }
                        let fields = icon ? row.split(separator: ":", omittingEmptySubsequences: false) : row.split(whereSeparator: \.isWhitespace)
                        guard fields.count == 2 else { continue }
                        let type = fields[0].trimmingCharacters(in: .whitespaces).lowercased()
                        let target = fields[1].trimmingCharacters(in: .whitespaces)
                        guard Self.validType(type), icon ? Self.validName(target) : Self.validType(target) else { continue }
                        add(type, icon ? target : target.lowercased())
                    }
                }
                read("aliases", icon: false) { aliases[$0] = aliases[$0] ?? $1 }
                read("icons", icon: true) { icons[$0] = icons[$0] ?? $1 }
                read("subclasses", icon: false) { parents[$0, default: []].append($1) }
                read("generic-icons", icon: true) { generic[$0] = generic[$0] ?? $1 }
            }
        }

        private static func validName<S: StringProtocol>(_ name: S) -> Bool {
            !name.isEmpty && name.utf8.count <= 255 && name != "." && name != ".." &&
                name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".+-_".contains($0)) }
        }

        private static func validType(_ type: String) -> Bool {
            let parts = type.split(separator: "/", omittingEmptySubsequences: false)
            return type.utf8.count <= 255 && parts.count == 2 && parts.allSatisfy(validName)
        }

        private func canonical(_ type: String) -> String {
            var current = type, visited = Set<String>()
            while let next = aliases[current] {
                guard visited.insert(current).inserted else { return type }
                current = next
            }
            return current
        }

        func names(for type: String) -> [String] {
            guard Self.validType(type) else { return ["unknown"] }
            let mime = canonical(type), mediaIcon = String(mime.prefix { $0 != "/" }) + "-x-generic"
            var queue = [mime], visited: Set = [mime], index = 0
            var names: [String] = [], seen = Set<String>()
            func append(_ name: String?) {
                if let name, seen.insert(name).inserted { names.append(name) }
            }
            while index < queue.count {
                let current = queue[index]
                index += 1
                append(icons[current])
                append(current.replacingOccurrences(of: "/", with: "-"))
                append(generic[current] ?? (current == mime && mediaIcon != "application-x-generic" ? mediaIcon : nil))
                for parent in parents[current] ?? [] {
                    if queue.count >= 128 { break }
                    let next = canonical(parent)
                    if visited.insert(next).inserted { queue.append(next) }
                }
            }
            append(mediaIcon)
            append("unknown")
            return names
        }
    }

    static func genericIcons(_ environment: [String: String], home: String) -> [String: String] {
        Database(environment, home: home).generic
    }

    static func image<Image>(for input: Input, size: CGSize, theme: LinuxIconTheme, genericIcons: [String: String],
                             load: (LinuxThemeIcon, Int) -> Image?) -> Image? {
        image(for: input, size: size, theme: theme, database: Database(generic: genericIcons), load: load)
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
