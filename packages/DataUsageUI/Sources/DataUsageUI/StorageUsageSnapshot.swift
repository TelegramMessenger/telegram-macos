import Foundation
import InAppSettings
import TelegramCore

struct StorageUsageSnapshot {
    var cacheSettings: CacheStorageSettings = .defaultSettings
    var exceptions: [EngineRawPeer] = []
    var allStats: AllStorageUsageStats?
    var stats: StorageUsageStats?
    var msgSizes: [EngineMessage.Id: Int64] = [:]
    var appearanceHash: Int = 0
    var totalDeviceBytes: UInt64 = 0
    var peerId: EnginePeer.Id?
    var cleared = false
    var ignorePeerIds: Set<EnginePeer.Id> = []
    var ignoreMsgIds: Set<EngineMessage.Id> = []
    var isVisible: (EnginePeer.Id) -> Bool = { _ in true }
    var rawMessages: [EngineMessage.Id: EngineMessage] = [:]
    var selectedMessages: Set<EngineMessage.Id> = []
    var selectedPeers: Set<EnginePeer.Id> = []
    var editing = false

    mutating func toggle(_ id: EnginePeer.Id) {
        guard !ignorePeerIds.contains(id), let stats = allStats?.peers[id]?.stats else { return }
        if selectedPeers.remove(id) != nil { selectedMessages.subtract(Self.msgIds(stats)) } else {
            selectedPeers.insert(id)
            selectedMessages.formUnion(Self.msgIds(stats))
        }
        editing = true
    }

    func lists(_ id: EngineMessage.Id) -> Bool { !cleared && isShown(id) && rawMessages[id] != nil && msgSizes[id] != nil }

    mutating func clearPeer(_ id: EnginePeer.Id) {
        ignorePeerIds.insert(id)
        selectedPeers.remove(id)
        selectedMessages = selectedMessages.filter { $0.peerId != id }
        ignoreMsgIds.formUnion(allStats?.peers[id].map { Self.msgIds($0.stats) } ?? [])
    }

    mutating func clearMessage(_ id: EngineMessage.Id) {
        ignoreMsgIds.insert(id)
        selectedMessages.remove(id)
    }

    mutating func clearSelection(removed: [EngineMessage.Id], kept: [EngineMessage.Id]) {
        ignoreMsgIds.formUnion(removed)
        ignorePeerIds.formUnion(selectedPeers.subtracting(kept.map(\.peerId)))
        (editing, selectedPeers, selectedMessages) = (false, [], [])
    }

    var selectionToClear: (messages: [EngineMessage], excluded: [EngineMessage]) {
        let messages = selectedMessages.compactMap(message)
        let excluded = selectedPeers.flatMap { id in (allStats?.peers[id].map { Self.msgIds($0.stats) } ?? []).compactMap { selectedMessages.contains($0) ? nil : message($0) } }
        return (messages, excluded)
    }

    private func isShown(_ id: EngineMessage.Id) -> Bool { !ignoreMsgIds.contains(id) && isVisible(id.peerId) }
    private func message(_ id: EngineMessage.Id) -> EngineMessage? { rawMessages[id].flatMap { isShown(id) ? $0 : nil } }
    var messages: [EngineMessage.Id: EngineMessage] { rawMessages.filter { isShown($0.key) } }
    var peer: EngineRawPeer? { peerId.flatMap { allStats?.peers[$0]?.peer._asPeer() } }
    var peers: [EnginePeer.Id: AllStorageUsageStats.PeerStats] {
        (allStats?.peers ?? [:]).filter { !ignorePeerIds.contains($0.key) && isVisible($0.key) }
    }
    static func collection(of media: EngineRawMedia?) -> String? {
        if media is TelegramMediaImage { return "media" }
        guard let file = media as? TelegramMediaFile else { return nil }
        switch MediaResourceUserContentType(file: file) {
        case .file: return "files"
        case .video: return "media"
        case .audio: return "music"
        case .audioVideoMessage: return "voice"
        default: return nil
        }
    }
    var segments: [String] {
        guard !cleared else { return [] }
        let present = Set(messages.values.map { Self.collection(of: $0.media.first) })
        return (peerId == nil && !peers.isEmpty ? ["peers"] : []) + ["media", "files", "music", "voice"].filter(present.contains)
    }
    var selectedSize: Int64? {
        guard let allStats else { return nil }
        var size: Int64 = 0, ignore: Set<EngineMessage.Id> = []
        for stats in selectedPeers.compactMap({ allStats.peers[$0]?.stats }) {
            let sizes = Self.msgSizes(stats)
            size += Self.totalCount(stats) - sizes.reduce(0) { selectedMessages.contains($1.key) ? $0 : $0 + $1.value }
            ignore.formUnion(sizes.keys)
        }
        for id in selectedMessages where !ignore.contains(id) { size += msgSizes[id] ?? 0 }
        return size
    }
    static func totalCount(_ stats: StorageUsageStats) -> Int64 { stats.categories.values.reduce(0) { $0 + $1.size } }
    static func msgIds(_ stats: StorageUsageStats) -> Set<EngineMessage.Id> { Set(msgSizes(stats).keys) }
    static func msgSizes(_ stats: StorageUsageStats) -> [EngineMessage.Id: Int64] {
        stats.categories.values.reduce(into: [:]) { $0.merge($1.messages) { $1 } }
    }
}
