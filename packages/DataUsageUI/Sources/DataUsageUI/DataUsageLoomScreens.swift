import Foundation
import InAppSettings
import InputDataUI
import Postbox
import SwiftSignalKit
import TelegramContext
import TelegramCore

private func makeStorageUsageConfig<Context: AccountContextProtocol>(_ context: Context, peerId: PeerId?, updateMainState: StorageUsageUpdateState?) -> LoomScreenConfiguration {
    let loom = StorageUsageLoom(context: context, peerId: peerId, updateMainState: updateMainState)
    return LoomScreenConfiguration(libraries: loom.libraries, media: loom.media, images: loom.avatars, meta: loom.meta)
}

public enum DataUsageLoomScreens {
    public static func register() {
        LoomScreenRegistry.register("settings.data_storage", bundle: .module) { context, _ in
            DataAndStorageLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.registerScreen("storage.usage", bundle: .module, requiresAccount: true) { _, arguments in
            guard let context = arguments.context else { return nil }
            let peerId = arguments.native("peerId", as: PeerId.self)
            let updateMainState = arguments.native("updateMainState", as: StorageUsageUpdateState.self)
            return makeStorageUsageConfig(context, peerId: peerId, updateMainState: updateMainState)
        }
        LoomScreenRegistry.register("settings.network_usage", bundle: .module) { context, _ in
            NetworkUsageStatsLoomLibrary.make(context: context)
        }
        LoomScreenRegistry.register("storage.chats", bundle: .module) { context, arguments in
            guard let state = arguments.native("state", as: Signal<StorageUsageUIState, NoError>.self),
                  let updateState = arguments.native("updateState", as: StorageUsageUpdateState.self) else {
                return nil
            }
            let refreshStorageStats = arguments.native("refreshStorageStats", as: (() -> Void).self) ?? {}
            return StorageUsageChatsLoomLibrary.make(context: context, state: state, updateState: updateState, refreshStorageStats: refreshStorageStats)
        }
        LoomScreenRegistry.register("storage.exceptions", bundle: .module) { context, arguments in
            let category: CacheStorageSettings.PeerStorageCategory
            if let native = arguments.native("category", as: CacheStorageSettings.PeerStorageCategory.self) {
                category = native
            } else {
                switch arguments.state["category"]?.asString {
                case "privateChats": category = .privateChats
                case "groups": category = .groups
                case "channels": category = .channels
                case "stories": category = .stories
                default: return nil
                }
            }
            return StorageExceptionsLoomLibrary.make(context: context, category: category)
        }
        LoomScreenRegistry.register("settings.auto_download", bundle: .module) { context, arguments in
            guard let category = arguments.native("category", as: AutomaticMediaDownloadCategoryPeers.self),
                  let updateCategory = arguments.native("updateCategory", as: ((AutomaticMediaDownloadCategoryPeers) -> Void).self) else {
                return nil
            }
            let isVideo = arguments.native("isVideo", as: Bool.self) ?? false
            return DownloadSettingsLoomLibrary.make(context: context, category: category, isVideo: isVideo, updateCategory: updateCategory)
        }
    }
}
