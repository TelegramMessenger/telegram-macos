import Foundation
import PlatformServices

struct AccountListCopy {
    private let list: URL, copy: URL

    init(in folder: URL) {
        (list, copy) = (folder.appendingPathComponent("atomic-state"), folder.appendingPathComponent("atomic-state.saved"))
    }

    func restore() -> Bool {
        guard read(list) == nil, let saved = read(copy) else { return false }
        return PlatformFiles.save(saved, to: list)
    }

    func store() {
        guard let current = read(list), current != read(copy) else { return }
        _ = PlatformFiles.save(current, to: copy)
    }

    private func read(_ file: URL) -> [UInt8]? {
        guard let data = try? Data(contentsOf: file), let state = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let bytes = try? JSONSerialization.data(withJSONObject: withoutLoginKeys(state), options: .sortedKeys) else { return nil }
        return [UInt8](bytes)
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
