import Foundation

public enum PlatformShareEntry {
    public static let option = "--share"

    public static func write(to path: String, for program: String, marker: String, encoding: String.Encoding,
                             identity: (String) -> String? = { $0 }, _ contents: () throws -> Data) -> Bool {
        let files = FileManager.default, former = try? String(contentsOfFile: marker, encoding: .utf8)
        let isOurs = files.contents(atPath: path).map { found in
            guard let option = option.data(using: encoding), found.range(of: option) != nil else { return false }
            if former == "" && encoding == .utf16LittleEndian { return true }
            let names = [program, former].compactMap { $0 }.compactMap(identity)
            return names.compactMap { $0.data(using: encoding) }.contains { !$0.isEmpty && found.range(of: $0) != nil }
        } ?? false
        let isNew = former == nil && !files.fileExists(atPath: path), isLost = isOurs && former.map(files.fileExists(atPath:)) != true
        do {
            if isNew || isLost { try contents().write(to: URL(fileURLWithPath: path), options: .atomic) }
            if former == nil || isLost { try Data(program.utf8).write(to: URL(fileURLWithPath: marker)) }
        } catch { return false }
        return isNew || isLost
    }
}
