import Cocoa
import TGUIKit
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import ShortPeerRow
import HiddenChatHooks
import InputDataUI
public struct StorageCacheException : Equatable {
    public let value: Int32
    public let peer: PeerEquatable
}

 

 func filterStorageCacheExceptions(_ peerIds:[StorageCacheException], for category: CacheStorageSettings.PeerStorageCategory) -> [StorageCacheException] {
    return peerIds.filter { value in
        switch category {
        case .channels:
            return value.peer.peer.isChannel
        case .groups:
            return value.peer.peer.isGroup || value.peer.peer.isSupergroup || value.peer.peer.isGigagroup
        case .privateChats:
            return value.peer.peer.isUser || value.peer.peer.isBot
        case .stories:
            return value.peer.peer.isUser
        }
    }
}

extension CacheUsageStatsResult : @retroactive Equatable {
    public static func == (lhs: CacheUsageStatsResult, rhs: CacheUsageStatsResult) -> Bool {
        switch lhs {
        case let .progress(value):
            if case .progress(value) = rhs {
                return true
            } else {
                return false
            }
        case let .result(value):
            if case .result(value) = rhs {
                return true
            } else {
                return false
            }
        }
    }
    
    
}
extension CacheUsageStats : @retroactive Equatable {
    public static func == (lhs: CacheUsageStats, rhs: CacheUsageStats) -> Bool {
        if lhs.media != rhs.media  {
            return false
        }
        if lhs.mediaResourceIds != rhs.mediaResourceIds {
            return false
        }
        if lhs.otherSize != rhs.otherSize {
            return false
        }
        if lhs.otherPaths != rhs.otherPaths {
            return false
        }
        if lhs.cacheSize != rhs.cacheSize {
            return false
        }
        if lhs.tempPaths != rhs.tempPaths {
            return false
        }
        if lhs.tempSize != rhs.tempSize {
            return false
        }
        if lhs.immutableSize != rhs.immutableSize {
            return false
        }
        if lhs.peers.count != rhs.peers.count {
            return false
        } else {
            for (key, lhsPeer) in lhs.peers {
                if let rhsPeer = rhs.peers[key] {
                    if lhsPeer != rhsPeer {
                        return false
                    }
                } else {
                    return false
                }
            }
        }
        
        return true
    }
    
    
}

public struct StorageUsageUIState : Equatable {
    var cacheSettings: CacheStorageSettings
    var accountSpecificCacheSettings: [StorageCacheException]
    var allStats: AllStorageUsageStats?
    var stats: StorageUsageStats?
    var msgSizes: [EngineMessage.Id : Int64] = [:]
    var appearance: Appearance
    var totalDeviceStorageBytes: UInt64?
    var peerId: PeerId?
    var cleared: Bool = false
    
    var ignorePeerIds:Set<PeerId> = Set()
    var ignoreMsgIds:Set<EngineMessage.Id> = Set()
    var visibility: FeatureHiddenChatsVisibility = .unfiltered

    var collection: StorageUsageCollection = .peers
    
    var effectiveCollection: StorageUsageCollection? {
        let segments = self.segments
        if segments.contains(collection) {
            return collection
        } else {
            return segments.first
        }
    }
    var _messages: [EngineMessage.Id: EngineMessage] = [:]

    var messages: [EngineMessage.Id: EngineMessage] {
        get {
            _messages.filter {
                !ignoreMsgIds.contains($0.key) && visibility.isVisible($0.key.peerId)
            }
        }
        set {
            _messages = newValue
        }
    }
    
    var selectedMessages:Set<EngineMessage.Id> = Set()
    var selectedPeers: SelectPeerPresentation = SelectPeerPresentation()
    
    var editing: Bool = false
    
    var debug: Bool = true
    
    var peer: Peer? {
        if let peerId = peerId {
            return allStats?.peers[peerId]?.peer._asPeer()
        } else {
            return nil
        }
    }
    
    var peers: [PeerId: AllStorageUsageStats.PeerStats] {
        if let allStats = allStats {
            return allStats.peers.filter {
                !ignorePeerIds.contains($0.key) && visibility.isVisible($0.key)
            }
        }
        return [:]
    }
    
    func messageList(for tag: StorageUsageCollection) -> [Message] {
        var list:[Message] = []
        
        if cleared {
            return []
        }
        
        for (_, engineMessage) in messages {
            let message = engineMessage._asMessage()
            if message.anyMedia is TelegramMediaImage {
                switch tag {
                case .media:
                    list.append(message)
                default:
                    break
                }
            }
            if let file = message.anyMedia as? TelegramMediaFile {
                let type: MediaResourceUserContentType = .init(file: file)
                switch type {
                case .file:
                    switch tag {
                    case .files:
                        list.append(message)
                    default:
                        break
                    }
                case .video:
                    switch tag {
                    case .media:
                        list.append(message)
                    default:
                        break
                    }
                case .audio:
                    switch tag {
                    case .music:
                        list.append(message)
                    default:
                        break
                    }
                case .audioVideoMessage:
                    switch tag {
                    case .voice:
                        list.append(message)
                    default:
                        break
                    }
                default:
                    break
                }
            }
        }
        return list
    }
    
    var segments: [StorageUsageCollection] {
        var segments:[StorageUsageCollection] = []
        
        if cleared {
            return []
        }
        
        if peerId == nil {
            if !self.peers.isEmpty {
                segments.append(.peers)
            }
        }
        
        var hasMedia: Bool = false
        var hasFiles: Bool = false
        var hasMusic: Bool = false
        var hasVoice: Bool = false
        for (_, message) in messages {
            if message.media.first is TelegramMediaImage {
                hasMedia = true
            }
            if let file = message.media.first as? TelegramMediaFile {
                let type: MediaResourceUserContentType = .init(file: file)
                switch type {
                case .file:
                    hasFiles = true
                case .video:
                    hasMedia = true
                case .audio:
                    hasMusic = true
                case .audioVideoMessage:
                    hasVoice = true
                default:
                    break
                }
            }
        }
        if hasMedia {
            segments.append(.media)
        }
        if hasFiles {
            segments.append(.files)
        }
        if hasMusic {
            segments.append(.music)
        }
        if hasVoice {
            segments.append(.voice)
        }
        return segments
    }
    var selectedSize: Int64? {
        guard let stats = allStats else { return nil }
        var size: Int64 = 0
        var ignoreMsgs: Set<MessageId> = Set()
        for id in selectedPeers.selected {
            if let peer = stats.peers[id] {
                size += peer.stats.totalCount
                let intersection = peer.stats.msgIds.subtracting(selectedMessages)
                for msgId in intersection {
                    if let sz = peer.stats.msgSizes[msgId] {
                        size -= sz
                    }
                }
                ignoreMsgs = ignoreMsgs.union(peer.stats.msgIds)
            }
        }
        for selected in selectedMessages {
            if let sz = msgSizes[selected], !ignoreMsgs.contains(selected) {
                size += sz
            }
        }
        return size
    }
}
