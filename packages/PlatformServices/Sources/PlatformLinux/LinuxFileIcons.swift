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
            guard let mime = theme.mimeType(forFileName: name)?.lowercased(), mime.utf8.count <= 255 else { return ["unknown"] }
            let parts = mime.split(separator: "/", omittingEmptySubsequences: false)
            guard parts.count == 2, parts.allSatisfy({ part in
                !part.isEmpty && part.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || ".+-_".contains($0)) }
            }) else { return ["unknown"] }
            let specific = parts.joined(separator: "-")
            var names = [specific]
            for name in [genericIcons[mime], String(parts[0]) + "-x-generic", "unknown"].compactMap({ $0 }) where !names.contains(name) { names.append(name) }
            return names
        }
    }

    private static let systemGenericIcons = genericIcons(ProcessInfo.processInfo.environment, home: NSHomeDirectory())

    static func genericIcons(_ environment: [String: String], home: String) -> [String: String] {
        func value(_ name: String, _ fallback: String) -> String { environment[name].flatMap { $0.isEmpty ? nil : $0 } ?? fallback }
        let directories = [value("XDG_DATA_HOME", home + "/.local/share")] + value("XDG_DATA_DIRS", "/usr/local/share:/usr/share").components(separatedBy: ":")
        var icons: [String: String] = [:]
        for directory in directories where directory.hasPrefix("/") {
            guard let data = FileManager.default.contents(atPath: directory + "/mime/generic-icons") else { continue }
            for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
                let fields = line.split(separator: ":", omittingEmptySubsequences: false)
                guard fields.count == 2, !fields[1].isEmpty, fields[1].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || ".+-_".contains($0)) }) else { continue }
                let type = fields[0].lowercased()
                if icons[type] == nil { icons[type] = String(fields[1]) }
            }
        }
        return icons
    }

    static func image<Image>(for input: Input, size: CGSize, theme: LinuxIconTheme, genericIcons: [String: String] = systemGenericIcons,
                             load: (LinuxThemeIcon, Int) -> Image?) -> Image? {
        guard size.width > 0, size.height > 0, size.width <= 1024, size.height <= 1024 else { return nil }
        let pixels = Int(max(size.width, size.height).rounded(.up))
        var attempted = Set<String>()
        for name in input.names(in: theme, genericIcons: genericIcons) {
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
