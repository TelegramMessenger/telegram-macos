import Foundation

public struct PlatformDownloadName {
    private static let componentLimit = 255
    private static let windowsPathLimit = 259
    private static let shortestStem = 16
    private static let lastIndex = 9999
    private let stem: String
    private let suffix: String
    private let windows: Bool

    public init?(_ raw: String, fallbackExtension: @autoclosure () -> String?) {
        #if os(Windows)
        self.init(raw, fallbackExtension: fallbackExtension(), windows: true)
        #else
        self.init(raw, fallbackExtension: fallbackExtension(), windows: false)
        #endif
    }

    init?(_ raw: String, fallbackExtension: @autoclosure () -> String?, windows: Bool) {
        self.windows = windows
        var name = ""
        for scalar in raw.unicodeScalars {
            name.unicodeScalars.append(scalar == "/" || scalar.value == 0 || Self.isBidiControl(scalar) || (name.isEmpty && scalar == ".") ? "_" : scalar)
        }
        if windows {
            name = Self.windowsComponent(name) ?? "_"
        }
        if name.last == "." { name.removeLast() }
        if name.isEmpty { name = "_" }
        if let dot = name.lastIndex(of: "."), dot != name.startIndex {
            stem = String(name[..<dot])
            suffix = String(name[dot...])
        } else {
            stem = name
            let ext = fallbackExtension() ?? ""
            guard !ext.unicodeScalars.contains(where: { Self.illegalFileNameScalars.contains($0) || $0.value < 32 || Self.isBidiControl($0) }),
                  ext.last != ".", ext.last != " " else { return nil }
            suffix = ext.isEmpty ? "" : "." + ext
        }
        guard units(suffix + "_ (\(Self.lastIndex))") <= Self.componentLimit else { return nil }
    }

    public var fileName: String { candidate(0) }

    private func units(_ text: String) -> Int { windows ? text.utf16.count : text.utf8.count }

    private func candidate(_ index: Int, in folder: String? = nil) -> String {
        let ending = index == 0 ? suffix : " (\(index))" + suffix
        var remaining = Self.componentLimit - units(ending)
        if windows, let folder {
            let room = Self.windowsPathLimit - units(folder + "/" + ending)
            if room >= Self.shortestStem { remaining = min(remaining, room) }
        }
        let prefix = stem.prefix { character in
            remaining -= units(String(character))
            return remaining >= 0
        }
        var name = (prefix.isEmpty ? "_" : String(prefix)) + ending
        if windows {
            name = Self.windowsComponent(name) ?? "_"
            if units(name) > Self.componentLimit { return "_" + ending }
        }
        return name
    }

    public func copy(in folder: String, using copyItem: (String) throws -> Void) -> String? {
        guard !folder.isEmpty, !folder.utf8.contains(0) else { return nil }
        for index in 0...Self.lastIndex {
            let name = candidate(index, in: folder)
            let path = (folder as NSString).appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: path) { continue }
            do {
                try copyItem(path)
                return path
            } catch let error as CocoaError where error.code == .fileWriteFileExists {
                continue
            } catch {
                return nil
            }
        }
        return nil
    }

    public static func isBidiControl(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x061C, 0x200E, 0x200F, 0x202A...0x202E, 0x2066...0x2069:
            return true
        default:
            return false
        }
    }

    public static func windowsComponent(_ raw: String) -> String? {
        var cleaned = String(raw.map { character -> Character in
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || Self.illegalFileNameScalars.contains($0) || Self.isBidiControl($0) }) {
                return "_"
            }
            return character
        })
        while let last = cleaned.last, last == " " || last == "." {
            cleaned.removeLast()
        }
        guard !cleaned.isEmpty else { return nil }
        var stem = cleaned.unicodeScalars.prefix { $0 != "." }
        while stem.last == " " { stem.removeLast() }
        if Self.reservedDeviceNames.contains(String(stem).uppercased()) {
            cleaned = "_" + cleaned
        }
        return cleaned
    }

    private static let illegalFileNameScalars = Set("<>:\"/\\|?*".unicodeScalars)
    private static let reservedDeviceNames: Set<String> = [
        "CON", "PRN", "AUX", "NUL", "CONIN$", "CONOUT$",
        "COM1", "COM2", "COM3", "COM4", "COM5", "COM6", "COM7", "COM8", "COM9", "COM¹", "COM²", "COM³",
        "LPT1", "LPT2", "LPT3", "LPT4", "LPT5", "LPT6", "LPT7", "LPT8", "LPT9", "LPT¹", "LPT²", "LPT³",
    ]
}
