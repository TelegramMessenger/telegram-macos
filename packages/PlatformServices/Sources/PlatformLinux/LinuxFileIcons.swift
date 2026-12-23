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

        func names(in theme: LinuxIconTheme) -> [String] {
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
            let generic = parts[0] + "-x-generic"
            return specific == generic ? [specific, "unknown"] : [specific, String(generic), "unknown"]
        }
    }

    static func image<Image>(for input: Input, size: CGSize, theme: LinuxIconTheme,
                             load: (LinuxThemeIcon, Int) -> Image?) -> Image? {
        guard size.width > 0, size.height > 0, size.width <= 1024, size.height <= 1024 else { return nil }
        let pixels = Int(max(size.width, size.height).rounded(.up))
        var attempted = Set<String>()
        for name in input.names(in: theme) {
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
