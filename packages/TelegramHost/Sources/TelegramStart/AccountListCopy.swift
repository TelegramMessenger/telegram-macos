import Foundation
import PlatformServices

struct AccountListCopy {
    static let maximumLength = 1 << 20
    private let list: URL, copy: URL

    init(in folder: URL) {
        (list, copy) = (folder.appendingPathComponent("atomic-state"), folder.appendingPathComponent("atomic-state.saved"))
    }

    func restore() -> Bool {
        let isDamaged = bytes(list).map { state($0) == nil } ?? (PlatformFiles.kind(list) == .missing)
        guard isDamaged, let saved = bytes(copy).flatMap(state) else { return false }
        return PlatformFiles.save(saved, to: list)
    }

    func store() {
        guard let current = bytes(list).flatMap(state), current != bytes(copy) else { return }
        _ = PlatformFiles.save(current, to: copy)
    }

    private func bytes(_ file: URL) -> [UInt8]? { PlatformFiles.contents(file, maximumLength: Self.maximumLength) }

    private func state(_ bytes: [UInt8]) -> [UInt8]? {
        guard let state = (try? JSONSerialization.jsonObject(with: Data(bytes))) as? [String: Any],
              let clean = try? JSONSerialization.data(withJSONObject: withoutLoginKeys(state), options: .sortedKeys) else { return nil }
        return [UInt8](clean)
    }

    private func withoutLoginKeys(_ value: Any) -> Any {
        if let object = value as? [String: Any] { return object.mapValues(withoutLoginKeys) }
        guard let array = value as? [Any] else { return value }
        return array.filter { item in
            guard let attribute = item as? [String: Any] else { return true }
            return attribute["backupData"] == nil && attribute["_"] == nil
        }.map(withoutLoginKeys)
    }
}
