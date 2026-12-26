import Foundation

public enum PlatformShareEntry {
    public static let option = "--share"

    public static func write(to path: String, for program: String, marker: String, encoding: String.Encoding, _ contents: () throws -> Data) -> Bool {
        let files = FileManager.default, former = try? String(contentsOfFile: marker, encoding: .utf8)
        let isOurs = files.contents(atPath: path).flatMap { found in option.data(using: encoding).flatMap { found.range(of: $0) } } != nil
        let isNew = former == nil && !files.fileExists(atPath: path), isLost = isOurs && former.map(files.fileExists(atPath:)) != true
        do {
            if isNew || isLost { try contents().write(to: URL(fileURLWithPath: path), options: .atomic) }
            if former == nil || isLost { try Data(program.utf8).write(to: URL(fileURLWithPath: marker)) }
        } catch { return false }
        return isNew || isLost
    }
}
