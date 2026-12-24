import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

extension HiddenChatsStorage {
    static func confirmedAbsent(accountManager: AccountManager<TelegramAccountManagerTypes>, postbox: Postbox, userId: PeerId) -> Signal<Bool, NoError> {
        let legacyAbsent = postbox.preferencesView(keys: [key])
        |> map { $0.values[key] == nil }
        let sharedAbsent = accountManager.sharedData(keys: [key, occupancyKey])
        |> map { view -> Bool in
            if let entry = view.entries[key] {
                guard let shared = entry.get(HiddenChatsSharedData.self),
                      !shared.entries.contains(where: { $0.userId == userId.toInt64() }) else {
                    return false
                }
            }
            if let entry = view.entries[occupancyKey] {
                return entry.get(HiddenSpaceOccupancy.self)?.slots.isEmpty == true
            }
            let metadata = URL(fileURLWithPath: accountManager.basePath, isDirectory: true)
            guard metadata.lastPathComponent == "accounts-metadata" else { return false }
            let path = metadata.deletingLastPathComponent().appendingPathComponent("hidden-space", isDirectory: true).path
            do {
                _ = try FileManager.default.attributesOfItem(atPath: path)
                return false
            } catch {
                let error = error as NSError
                return error.domain == NSCocoaErrorDomain && (error.code == NSFileNoSuchFileError || error.code == NSFileReadNoSuchFileError)
            }
        }
        return combineLatest(legacyAbsent, sharedAbsent)
        |> map { $0 && $1 }
        |> distinctUntilChanged
    }
}
