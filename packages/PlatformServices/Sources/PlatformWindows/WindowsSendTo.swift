import Foundation
import PlatformServices

public enum WindowsShellLink {
    static let pathLimit = 260

    public static func data(target: String, arguments: String, workingDirectory: String, description: String, icon: String) -> Data {
        var data = Data()
        func add<T: FixedWidthInteger>(_ value: T) { data.append(contentsOf: (0 ..< T.bitWidth / 8).map { UInt8(truncatingIfNeeded: value >> ($0 * 8)) }) }
        func counted(_ text: String) { add(UInt16(text.utf16.count)); text.utf16.forEach { add($0) } }
        let hasName: UInt32 = 1 << 2, hasWorkingDirectory: UInt32 = 1 << 4, hasArguments: UInt32 = 1 << 5, hasIcon: UInt32 = 1 << 6, isUnicode: UInt32 = 1 << 7, hasEnvironmentTarget: UInt32 = 1 << 9
        add(UInt32(0x4C))
        data.append(contentsOf: [0x01, 0x14, 0x02, 0x00, 0x00, 0x00, 0x00, 0x00, 0xC0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x46])
        add(hasName | hasWorkingDirectory | hasArguments | hasIcon | isUnicode | hasEnvironmentTarget)
        add(UInt32(0))
        data.append(Data(count: 24))
        add(UInt32(0))
        add(Int32(0))
        add(UInt32(1))
        data.append(Data(count: 12))
        counted(description); counted(workingDirectory); counted(arguments); counted(icon)
        add(UInt32(0x314)); add(UInt32(0xA000_0001))
        for scalar in target.unicodeScalars { add(scalar.isASCII ? UInt8(scalar.value) : UInt8(ascii: "?")) }
        data.append(Data(count: pathLimit - target.unicodeScalars.count))
        target.utf16.forEach { add($0) }
        data.append(Data(count: 2 * (pathLimit - target.utf16.count)))
        add(UInt32(0))
        return data
    }
}

public struct WindowsSendTo {
    public static let shortcut = "Telegram.lnk"

    private let folder: String?, program: String, marker: String

    public init(folder: String?, program: String, marker: String) {
        (self.folder, self.program, self.marker) = (folder, program, marker)
    }

    public static func folder(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        guard let data = environment.first(where: { $0.key.uppercased() == "APPDATA" })?.value, !data.isEmpty else { return nil }
        return data + "\\Microsoft\\Windows\\SendTo"
    }

    @discardableResult
    public func installOnce() -> Bool {
        let program = self.program.replacingOccurrences(of: "/", with: "\\")
        guard let folder, FileManager.default.fileExists(atPath: folder), let end = program.lastIndex(of: "\\"), program.utf16.count < WindowsShellLink.pathLimit else { return false }
        return PlatformShareEntry.write(to: folder + "/" + Self.shortcut, for: program, marker: marker, encoding: .utf16LittleEndian) {
            WindowsShellLink.data(target: program, arguments: PlatformShareEntry.option, workingDirectory: String(program[..<end]), description: "Send the files to Telegram", icon: program)
        }
    }
}
