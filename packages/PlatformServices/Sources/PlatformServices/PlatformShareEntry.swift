import Foundation

public enum PlatformShareEntry {
    public static let option = "--share"

    public static func write(to path: String, for program: String, marker: String, encoding: String.Encoding, identityVariants: ((String) -> [String])? = nil, isOwned: ((Data, [Data]) -> Bool)? = nil, _ contents: () throws -> Data) -> Bool {
        let files = FileManager.default, former = try? String(contentsOfFile: marker, encoding: .utf8)
        let identities = [program, former].compactMap { $0 }.flatMap { identityVariants?($0) ?? [$0] }.compactMap { $0.data(using: encoding) }
        let isOurs = files.contents(atPath: path).flatMap { found in
            if let isOwned { return isOwned(found, identities) }
            option.data(using: encoding).flatMap { option in
                found.range(of: option).flatMap { _ in identities.first { found.range(of: $0) != nil } }
            }
        } != nil
        let isNew = former == nil && !files.fileExists(atPath: path), isLost = isOurs && former.map(files.fileExists(atPath:)) != true
        do {
            if isNew || isLost { try contents().write(to: URL(fileURLWithPath: path), options: .atomic) }
            if former == nil || isLost { try Data(program.utf8).write(to: URL(fileURLWithPath: marker)) }
        } catch { return false }
        return isNew || isLost
    }
}
