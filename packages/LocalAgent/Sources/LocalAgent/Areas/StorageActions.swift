import Localization
import Foundation
import Postbox
import SwiftSignalKit
import TelegramCore

public struct LocalAgentStorageUsage {
    public let categories: [String: Int64]
    public let chats: [(chat: LocalAgentChat, size: Int64)]
    public let freeSpace: Int64

    public init(categories: [String: Int64], chats: [(chat: LocalAgentChat, size: Int64)], freeSpace: Int64) {
        self.categories = categories
        self.chats = chats
        self.freeSpace = freeSpace
    }

    public var total: Int64 {
        return categories.values.reduce(0, +)
    }
}

public struct LocalAgentCacheSettings: Equatable {
    public var keepMedia: [String: Int32]
    public var limitGigabytes: Int32

    public init(keepMedia: [String: Int32], limitGigabytes: Int32) {
        self.keepMedia = keepMedia
        self.limitGigabytes = limitGigabytes
    }
}

public struct LocalAgentAutoDownloadRule: Equatable {
    public let media: String
    public var privateChats: Bool?
    public var groups: Bool?
    public var channels: Bool?
    public var maxMegabytes: Int?

    public init(media: String, privateChats: Bool? = nil, groups: Bool? = nil, channels: Bool? = nil, maxMegabytes: Int? = nil) {
        self.media = media
        self.privateChats = privateChats
        self.groups = groups
        self.channels = channels
        self.maxMegabytes = maxMegabytes
    }
}

public protocol LocalAgentStorageEnvironment: AnyObject {
    func storageUsage(chat: LocalAgentChat?) -> LocalAgentStorageUsage?
    func clearCache(categories: [String], chat: LocalAgentChat?) -> String?
    func cacheSettings() -> LocalAgentCacheSettings?
    func setCacheSettings(_ settings: LocalAgentCacheSettings) -> String?
    func autoDownload() -> [String: Any]?
    func setAutoDownload(enabled: Bool?, rules: [LocalAgentAutoDownloadRule]) -> String?
}

public extension LocalAgentStorageEnvironment {
    func storageUsage(chat: LocalAgentChat?) -> LocalAgentStorageUsage? {
        return nil
    }

    func clearCache(categories: [String], chat: LocalAgentChat?) -> String? {
        return "clearing the cache is not supported here"
    }

    func cacheSettings() -> LocalAgentCacheSettings? {
        return nil
    }

    func setCacheSettings(_ settings: LocalAgentCacheSettings) -> String? {
        return "cache settings are not supported here"
    }

    func autoDownload() -> [String: Any]? {
        return nil
    }

    func setAutoDownload(enabled: Bool?, rules: [LocalAgentAutoDownloadRule]) -> String? {
        return "auto-download settings are not supported here"
    }
}

enum LocalAgentStorage {
    static let categories = ["photos", "videos", "files", "music", "stickers", "avatars", "stories", "misc"]
    static let keepCategories = ["private", "groups", "channels", "stories"]
    static let keepPeriods: [(name: String, seconds: Int32)] = [("day", 24 * 60 * 60), ("week", 7 * 24 * 60 * 60), ("month", 31 * 24 * 60 * 60), ("forever", Int32.max)]
    static let limits: [Int32] = [5, 16, 32, Int32.max]
    static let downloadMedia = ["photos", "videos", "files"]

    static func period(_ seconds: Int32) -> String {
        return keepPeriods.first { seconds <= $0.seconds }?.name ?? "forever"
    }

    static func size(_ bytes: Int64) -> String {
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    static func json(_ settings: LocalAgentCacheSettings) -> [String: Any] {
        var keep: [String: Any] = [:]
        for category in keepCategories {
            keep[category] = period(settings.keepMedia[category] ?? Int32.max)
        }
        return ["keep_media": keep, "max_cache_gb": settings.limitGigabytes == Int32.max ? "no limit" : Int(settings.limitGigabytes) as Any]
    }
}

extension LocalAgentActionDispatcher {
    func performStorage(action: String, params: [String: Any], rule: LocalAgentRule, permissions: LocalAgentPermissions) -> Result<Any, LocalAgentActionError>? {
        switch action {
        case "storage_usage":
            let chat: LocalAgentChat?
            if params["chat"] != nil {
                switch self.chat(params, permissions: permissions) {
                case let .success(found):
                    chat = found
                case let .failure(error):
                    return .failure(error)
                }
            } else {
                chat = nil
            }
            let top = LocalAgentActionDispatcher.int(params["top"], default: 10, range: 0...50)
            return confirmIfNeeded(rule, request(L10n.storageActionsSeeStorageUsage)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let usage = self.environment.storageUsage(chat: chat) else {
                    return .failure(.failed(L10n.storageActionsUsageLoadFailed))
                }
                var categories: [String: Any] = [:]
                for (key, bytes) in usage.categories where bytes > 0 {
                    categories[key] = ["bytes": bytes, "size": LocalAgentStorage.size(bytes)]
                }
                var result: [String: Any] = ["total": LocalAgentStorage.size(usage.total), "total_bytes": usage.total, "categories": categories]
                if let chat {
                    result["chat"] = chat.json
                } else {
                    result["free_disk_space"] = LocalAgentStorage.size(usage.freeSpace)
                    let visible = usage.chats.filter { !$0.chat.isNeverAvailable && !permissions.isBlocked($0.chat) }.sorted { $0.size > $1.size }
                    result["chats"] = visible.prefix(top).map { item -> [String: Any] in
                        var object = item.chat.json
                        object["cache"] = LocalAgentStorage.size(item.size)
                        object["cache_bytes"] = item.size
                        return object
                    }
                    if let settings = self.environment.cacheSettings() {
                        result.merge(LocalAgentStorage.json(settings)) { $1 }
                    }
                }
                result["note"] = L10n.storageActionsCacheGuide
                return .success(result)
            }
        case "clear_cache":
            var categories = LocalAgentStorage.categories
            if let wanted = params["categories"] as? [Any], !wanted.isEmpty {
                let names = wanted.map { "\($0)".lowercased() }
                let unknown = names.filter { !LocalAgentStorage.categories.contains($0) }
                guard unknown.isEmpty else {
                    return .failure(.invalid("categories are " + LocalAgentStorage.categories.joined(separator: ", ")))
                }
                categories = LocalAgentStorage.categories.filter { names.contains($0) }
            }
            let chat: LocalAgentChat?
            if params["chat"] != nil {
                switch self.chat(params, permissions: permissions) {
                case let .success(found):
                    chat = found
                case let .failure(error):
                    return .failure(error)
                }
            } else {
                chat = nil
            }
            let usage = environment.storageUsage(chat: chat)
            let bytes = categories.reduce(Int64(0)) { $0 + (usage?.categories[$1] ?? 0) }
            let what = categories.count == LocalAgentStorage.categories.count ? "all cached media" : categories.joined(separator: ", ")
            let place = chat.map { " of “\($0.title)”" } ?? ""
            let amount = usage == nil ? "" : " (\(LocalAgentStorage.size(bytes)))"
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.storageActionsClearCacheTitle, text: L10n.storageActionsClearCache(what, place, amount), actionTitle: L10n.storageActionsClear)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.clearCache(categories: categories, chat: chat) {
                    return .failure(.failed(error))
                }
                var result: [String: Any] = ["cleared": categories, "freed": LocalAgentStorage.size(bytes)]
                if let chat {
                    result["chat"] = chat.json
                }
                return .success(result)
            }
        case "set_keep_media":
            guard var settings = environment.cacheSettings() else {
                return .failure(.failed(L10n.storageActionsSettingsLoadFailed))
            }
            let before = settings
            var changes: [String] = []
            for category in LocalAgentStorage.keepCategories {
                guard let value = params[category] else {
                    continue
                }
                guard let period = LocalAgentStorage.keepPeriods.first(where: { $0.name == "\(value)".lowercased() }) else {
                    return .failure(.invalid("\(category) is day, week, month or forever"))
                }
                settings.keepMedia[category] = period.seconds
                changes.append("\(category) media for \(period.name == "forever" ? "ever" : "a " + period.name)")
            }
            if let value = params["max_cache_gb"] {
                let gigabytes = LocalAgentActionDispatcher.optionalInt(value) ?? -1
                let limit: Int32 = gigabytes == 0 ? Int32.max : Int32(clamping: gigabytes)
                guard LocalAgentStorage.limits.contains(limit) else {
                    return .failure(.invalid("max_cache_gb is 5, 16, 32 or 0 for no limit"))
                }
                settings.limitGigabytes = limit
                changes.append(limit == Int32.max ? "no cache size limit" : "a cache limit of \(limit) GB")
            }
            guard !changes.isEmpty else {
                return .failure(.invalid("pass private, groups, channels or stories (day, week, month, forever) or max_cache_gb"))
            }
            guard settings != before else {
                return .success(LocalAgentStorage.json(settings).merging(["changed": false]) { $1 })
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.storageActionsChangeCacheSettingsTitle, text: L10n.storageActionsChangeCacheSettings(changes.joined(separator: ", ")), actionTitle: L10n.storageActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setCacheSettings(settings) {
                    return .failure(.failed(error))
                }
                return .success(LocalAgentStorage.json(self.environment.cacheSettings() ?? settings).merging(["changed": true]) { $1 })
            }
        case "auto_download":
            return confirmIfNeeded(rule, request(L10n.storageActionsSeeAutoDownloadSettings)).flatMap { () -> Result<Any, LocalAgentActionError> in
                guard let settings = self.environment.autoDownload() else {
                    return .failure(.failed(L10n.storageActionsAutoDownloadUnavailable))
                }
                return .success(settings)
            }
        case "set_auto_download":
            let enabled = params["enabled"] as? Bool
            var rules: [LocalAgentAutoDownloadRule] = []
            for media in LocalAgentStorage.downloadMedia {
                guard let value = params[media] else {
                    continue
                }
                guard let fields = value as? [String: Any] else {
                    return .failure(.invalid("\(media) is an object with private, groups, channels (true or false) and max_mb"))
                }
                var rule = LocalAgentAutoDownloadRule(media: media, privateChats: fields["private"] as? Bool, groups: fields["groups"] as? Bool, channels: fields["channels"] as? Bool)
                if let raw = fields["max_mb"] {
                    guard media != "photos", let megabytes = LocalAgentActionDispatcher.optionalInt(raw), (1...2000).contains(megabytes) else {
                        return .failure(.invalid(media == "photos" ? "photos have no size limit" : "max_mb is 1 to 2000"))
                    }
                    rule.maxMegabytes = megabytes
                }
                guard rule != LocalAgentAutoDownloadRule(media: media) else {
                    return .failure(.invalid("\(media) needs private, groups, channels or max_mb"))
                }
                rules.append(rule)
            }
            guard enabled != nil || !rules.isEmpty else {
                return .failure(.invalid("pass enabled, photos, videos or files"))
            }
            var changes: [String] = []
            if let enabled {
                changes.append(enabled ? "turn auto-download on" : "turn auto-download off")
            }
            for rule in rules {
                var parts: [String] = []
                for (name, value) in [("private chats", rule.privateChats), ("groups", rule.groups), ("channels", rule.channels)] {
                    if let value {
                        parts.append("\(value ? "on" : "off") in \(name)")
                    }
                }
                if let megabytes = rule.maxMegabytes {
                    parts.append("up to \(megabytes) MB")
                }
                changes.append("download \(rule.media) " + parts.joined(separator: ", "))
            }
            return confirmIfNeeded(rule, LocalAgentConfirmation(title: L10n.storageActionsChangeAutoDownloadTitle, text: L10n.storageActionsChangeAutoDownload(changes.joined(separator: "; ")), actionTitle: L10n.storageActionsChange)).flatMap { () -> Result<Any, LocalAgentActionError> in
                if let error = self.environment.setAutoDownload(enabled: enabled, rules: rules) {
                    return .failure(.failed(error))
                }
                return .success(self.environment.autoDownload() ?? ["changed": true])
            }
        default:
            return nil
        }
    }
}

extension TelegramAgentEnvironment {
    private static let categoryKeys: [String: StorageUsageStats.CategoryKey] = ["photos": .photos, "videos": .videos, "files": .files, "music": .music, "stickers": .stickers, "avatars": .avatars, "stories": .stories, "misc": .misc]
    private static let peerCategories: [String: CacheStorageSettings.PeerStorageCategory] = ["private": .privateChats, "groups": .groups, "channels": .channels, "stories": .stories]

    private func categorySizes(_ stats: StorageUsageStats) -> [String: Int64] {
        var sizes: [String: Int64] = [:]
        for (name, key) in TelegramAgentEnvironment.categoryKeys {
            sizes[name] = stats.categories[key]?.size ?? 0
        }
        return sizes
    }

    func storageUsage(chat: LocalAgentChat?) -> LocalAgentStorageUsage? {
        guard let stats = wait(context.engine.resources.collectStorageUsageStats(), timeout: 60) else {
            return nil
        }
        if let chat {
            guard let peerId = peerId(chat) else {
                return nil
            }
            return LocalAgentStorageUsage(categories: stats.peers[peerId].map { categorySizes($0.stats) } ?? [:], chats: [], freeSpace: stats.deviceFreeSpace)
        }
        let chats = stats.peers.values.map { item -> (chat: LocalAgentChat, size: Int64) in
            (self.chat(from: item.peer._asPeer(), unread: nil), item.stats.categories.values.reduce(0) { $0 + $1.size })
        }
        return LocalAgentStorageUsage(categories: categorySizes(stats.totalStats), chats: chats, freeSpace: stats.deviceFreeSpace)
    }

    func clearCache(categories: [String], chat: LocalAgentChat?) -> String? {
        let keys = categories.compactMap { TelegramAgentEnvironment.categoryKeys[$0] }
        var peerId: PeerId?
        if let chat {
            guard let found = self.peerId(chat) else {
                return strings().storageActionsChatUnavailable
            }
            peerId = found
        }
        let signal = context.engine.resources.clearStorage(peerId: peerId, categories: keys, includeMessages: [], excludeMessages: []) |> filter { _ in false } |> map { _ in () } |> then(.single(()))
        return wait(signal, timeout: 120) == nil ? strings().storageActionsClearTimeout : nil
    }

    func cacheSettings() -> LocalAgentCacheSettings? {
        guard let stored = wait(context.sharedContext.accountManager.transaction { $0.getSharedData(SharedDataKeys.cacheStorageSettings)?.get(CacheStorageSettings.self) }, timeout: 10) else {
            return nil
        }
        let settings = stored ?? CacheStorageSettings.defaultSettings
        var keep: [String: Int32] = [:]
        for (name, category) in TelegramAgentEnvironment.peerCategories {
            keep[name] = settings.categoryStorageTimeout[category] ?? Int32.max
        }
        return LocalAgentCacheSettings(keepMedia: keep, limitGigabytes: settings.defaultCacheStorageLimitGigabytes)
    }

    func setCacheSettings(_ settings: LocalAgentCacheSettings) -> String? {
        let update = updateCacheStorageSettingsInteractively(accountManager: context.sharedContext.accountManager) { current in
            var current = current
            for (name, category) in TelegramAgentEnvironment.peerCategories {
                if let timeout = settings.keepMedia[name] {
                    current.categoryStorageTimeout[category] = timeout
                }
            }
            current.defaultCacheStorageLimitGigabytes = settings.limitGigabytes
            return current
        }
        return wait(update |> then(.single(())), timeout: 10) == nil ? strings().storageActionsSaveFailed : nil
    }

    func autoDownload() -> [String: Any]? {
        guard let hook = LocalAgentHooks.shared?.autoDownload else {
            return nil
        }
        return wait(hook(context), timeout: 10)
    }

    func setAutoDownload(enabled: Bool?, rules: [LocalAgentAutoDownloadRule]) -> String? {
        guard let hook = LocalAgentHooks.shared?.setAutoDownload else {
            return strings().storageActionsAutoDownloadSettingsUnavailable
        }
        return wait(hook(context, enabled, rules), timeout: 10) == nil ? strings().storageActionsApplyFailed : nil
    }
}
