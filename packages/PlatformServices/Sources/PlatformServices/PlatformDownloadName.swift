import Foundation

public struct PlatformDownloadName {
    private static let componentLimit = 255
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
            name.unicodeScalars.append(scalar == "/" || scalar.value == 0 || (name.isEmpty && scalar == ".") ? "_" : scalar)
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
            guard !ext.unicodeScalars.contains(where: { Self.illegalFileNameScalars.contains($0) || $0.value < 32 }),
                  ext.last != ".", ext.last != " " else { return nil }
            suffix = ext.isEmpty ? "" : "." + ext
        }
        guard suffix.utf8.count + "_ (\(Self.lastIndex))".utf8.count <= Self.componentLimit else { return nil }
    }

    public var fileName: String { candidate(0) }

    public static func pathExtension(_ path: String) -> String {
        var utf8 = path.utf8[...]
        while utf8.last == UInt8(ascii: "/") {
            utf8 = utf8.dropLast()
        }
        guard !utf8.isEmpty else { return "" }
        let component: Substring.UTF8View
        if let slash = utf8.lastIndex(of: UInt8(ascii: "/")) {
            component = utf8[utf8.index(after: slash)...]
        } else {
            component = utf8
        }
        guard let dot = component.lastIndex(of: UInt8(ascii: ".")),
              dot != component.startIndex else {
            return ""
        }
        let next = component.index(after: dot)
        guard next != component.endIndex else { return "" }
        return String(decoding: component[next...], as: UTF8.self)
    }

    private func candidate(_ index: Int) -> String {
        let ending = index == 0 ? suffix : " (\(index))" + suffix
        var remaining = Self.componentLimit - ending.utf8.count
        let prefix = stem.prefix { character in
            remaining -= character.utf8.count
            return remaining >= 0
        }
        var name = (prefix.isEmpty ? "_" : String(prefix)) + ending
        if windows {
            name = Self.windowsComponent(name) ?? "_"
            if name.utf8.count > Self.componentLimit { return "_" + ending }
        }
        return name
    }

    public func copy(in folder: String, using copyItem: (String) throws -> Void) -> String? {
        guard !folder.isEmpty, !folder.utf8.contains(0) else { return nil }
        for index in 0...Self.lastIndex {
            let name = candidate(index)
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

    public static func windowsComponent(_ raw: String) -> String? {
        var cleaned = String(raw.map { character -> Character in
            if character.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 || Self.illegalFileNameScalars.contains($0) }) {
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
