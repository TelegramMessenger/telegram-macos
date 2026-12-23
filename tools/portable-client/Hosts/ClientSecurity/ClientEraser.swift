import Foundation

public enum ClientEraser {
    static let marker = "erase.pending"

    public static func begin(_ root: String) throws {
        try ClientFile.replace(root + "/" + marker, with: Data("1".utf8))
        try ClientFile.shred(root + "/" + ClientVault.keyName)
    }

    public static func finish(_ root: String, attempts: Int = 50, remove: (String) throws -> Void = FileManager.default.removeItem, pause: () -> Void = { Thread.sleep(forTimeInterval: 0.1) }) throws {
        guard ClientFile.exists(root + "/" + marker) else { return }
        for attempt in 1 ... max(1, attempts) {
            for name in kept(root) { try? remove(root + "/" + name) }
            if kept(root).isEmpty { return try ClientFile.shred(root + "/" + marker) }
            if attempt < attempts { pause() }
        }
        throw ClientVaultError("the data in \(root) could not be erased")
    }

    private static func kept(_ root: String) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root)) ?? []
        return names.filter { ["accounts-metadata", "logs"].contains($0) || $0.hasPrefix("account-") || $0.hasPrefix(ClientVault.keyName) || $0.hasPrefix(ClientVault.attemptsName) }
    }
}
