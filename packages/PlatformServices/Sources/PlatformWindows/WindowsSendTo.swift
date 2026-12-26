import Foundation

public enum WindowsShellLink {
    public static func data(target: String, arguments: String, workingDirectory: String, description: String, icon: String) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { data.append(contentsOf: (0 ..< T.bitWidth / 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        func utf16(_ text: String, terminated: Bool) -> Data {
            var bytes = Data()
            for unit in text.utf16 + (terminated ? [0] : []) { bytes.append(contentsOf: [UInt8(truncatingIfNeeded: unit), UInt8(unit >> 8)]) }
            return bytes
        }
        func counted(_ text: String) { add(UInt16(text.utf16.count)); data.append(utf16(text, terminated: false)) }
        let hasLinkInfo: UInt32 = 1 << 1, hasName: UInt32 = 1 << 2, hasWorkingDirectory: UInt32 = 1 << 4, hasArguments: UInt32 = 1 << 5, hasIcon: UInt32 = 1 << 6, isUnicode: UInt32 = 1 << 7
        add(UInt32(0x4C))
        data.append(contentsOf: [0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46])
        add(hasLinkInfo | hasName | hasWorkingDirectory | hasArguments | hasIcon | isUnicode)
        add(UInt32(0))
        data.append(Data(count: 24))
        add(UInt32(0))
        add(Int32(0))
        add(UInt32(1))
        data.append(Data(count: 12))
        let ansi = Data(target.unicodeScalars.map { $0.isASCII ? UInt8($0.value) : UInt8(ascii: "?") } + [0])
        let volume = 0x14, header = 0x24, local = header + volume, suffix = local + ansi.count, localUnicode = suffix + 1
        let unicode = utf16(target, terminated: true), suffixUnicode = localUnicode + unicode.count, size = suffixUnicode + 2
        add(UInt32(size)); add(UInt32(header)); add(UInt32(1)); add(UInt32(header)); add(UInt32(local)); add(UInt32(0)); add(UInt32(suffix)); add(UInt32(localUnicode)); add(UInt32(suffixUnicode))
        add(UInt32(volume)); add(UInt32(3)); add(UInt32(0)); add(UInt32(0x10)); add(UInt32(0))
        data.append(ansi); data.append(0); data.append(unicode); data.append(utf16("", terminated: true))
        counted(description); counted(workingDirectory); counted(arguments); counted(icon)
        add(UInt32(0))
        return data
    }
}

public struct WindowsSendTo {
    public static let shortcut = "Telegram.lnk"

    private let folder: String?, program: String, marker: String
    private let files = FileManager.default

    public init(folder: String?, program: String, marker: String) {
        (self.folder, self.program, self.marker) = (folder, program, marker)
    }

    public static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let data = environment.first(where: { $0.key.uppercased() == "APPDATA" })?.value, !data.isEmpty else { return nil }
        return data + "\\Microsoft\\Windows\\SendTo"
    }

    @discardableResult
    public func installOnce() -> Bool {
        guard !files.fileExists(atPath: marker), let folder, files.fileExists(atPath: folder), program.contains("\\") || program.contains("/") else { return false }
        let path = folder + "/" + Self.shortcut
        let directory = (program.replacingOccurrences(of: "\\", with: "/") as NSString).deletingLastPathComponent.replacingOccurrences(of: "/", with: "\\")
        var isNew = false
        if !files.fileExists(atPath: path) {
            let link = WindowsShellLink.data(target: program.replacingOccurrences(of: "/", with: "\\"), arguments: "--share", workingDirectory: directory, description: "Send the files to Telegram", icon: program.replacingOccurrences(of: "/", with: "\\"))
            guard files.createFile(atPath: path, contents: link) else { return false }
            isNew = true
        }
        guard files.createFile(atPath: marker, contents: Data()) else { return isNew }
        return isNew
    }
}
