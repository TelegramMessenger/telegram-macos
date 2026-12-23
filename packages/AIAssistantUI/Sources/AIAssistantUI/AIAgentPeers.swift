import Foundation
import ImageIO
import Postbox
import TelegramCore
import SwiftSignalKit
import LocalAgent

enum AIAgentPeers {
    static let avatarSize: Int32 = 160
    private static let artworkVersion = 2
    private static let stored = Atomic<Set<String>>(value: Set())

    static func agentPeerId(_ agent: Int) -> PeerId {
        let known = agent > 0 && agent <= AIAssistantRecord.Sender.maximumAgentId ? agent : 0
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_992_000_000 + Int64(known)))
    }

    static func agentId(_ peerId: PeerId) -> Int? {
        guard peerId.namespace == Namespaces.Peer.CloudUser else {
            return nil
        }
        let value = peerId.id._internalGetInt64Value() - 9_992_000_000
        return value > 0 && value < 1_000_000 ? Int(value) : nil
    }

    static func groupPeerId(_ conversation: Int32) -> PeerId {
        return PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(9_993_000_000 + Int64(conversation)))
    }

    static func agentPeer(_ agent: LocalAgentCustomAgent, postbox: Postbox) -> Peer {
        return peer(agentPeerId(agent.id), name: agent.name, kind: "agent", id: agent.id, created: agent.created, avatar: agent.avatar, postbox: postbox)
    }

    static func groupPeer(id: Int32, title: String, avatar: LocalAgentAvatar, created: Date? = nil, postbox: Postbox) -> Peer {
        return peer(groupPeerId(id), name: title, kind: "group", id: Int(id), created: created, avatar: avatar, postbox: postbox)
    }

    static func avatarResource(kind: String, id: Int, created: Date?, avatar: LocalAgentAvatar) -> LocalFileMediaResource {
        let seconds = created.map { Int64($0.timeIntervalSince1970) } ?? 0
        var hash: UInt64 = 1469598103934665603
        for byte in "agent-avatar|\(artworkVersion)|\(kind)|\(id)|\(seconds)|\(avatar.emoji)|\(avatar.palette)|\(avatar.shape)".utf8 {
            hash = (hash ^ UInt64(byte)) &* 1099511628211
        }
        return LocalFileMediaResource(fileId: Int64(bitPattern: hash))
    }

    private static func peer(_ peerId: PeerId, name: String, kind: String, id: Int, created: Date?, avatar: LocalAgentAvatar, postbox: Postbox) -> Peer {
        let resource = avatarResource(kind: kind, id: id, created: created, avatar: avatar)
        store(resource, avatar: avatar, mediaBox: postbox.mediaBox)
        return TelegramUser(id: peerId, accessHash: nil, firstName: name, lastName: nil, username: nil, phone: nil, photo: [TelegramMediaImageRepresentation(dimensions: PixelDimensions(width: avatarSize, height: avatarSize), resource: resource, progressiveSizes: [], immediateThumbnailData: nil, hasVideo: false, isPersonal: false)], botInfo: BotUserInfo(flags: [], inlinePlaceholder: nil), restrictionInfo: nil, flags: [], emojiStatus: nil, usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil, profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
    }

    private static func store(_ resource: LocalFileMediaResource, avatar: LocalAgentAvatar, mediaBox: MediaBox) {
        let key = mediaBox.basePath + "/" + resource.id.stringRepresentation
        _ = stored.modify { current in
            guard !current.contains(key) else {
                return current
            }
            if let data = png(avatar) {
                mediaBox.storeResourceData(resource.id, data: data)
            }
            var current = current
            current.insert(key)
            return current
        }
    }

    static func png(_ avatar: LocalAgentAvatar) -> Data? {
        guard let image = AIAgentAvatarArtwork.image(emoji: avatar.emoji, palette: avatar.palette, shape: avatar.shape, size: CGFloat(avatarSize)) else {
            return nil
        }
        return encoded(image)
    }

    static func encoded(_ image: CGImage, as type: String = "public.png", quality: Double = 1) -> Data? {
        guard let data = CFDataCreateMutable(nil, 0), let destination = CGImageDestinationCreateWithData(data, type as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}

extension TelegramEngine {
    func agentPeers(_ agents: [LocalAgentCustomAgent]) -> [Int: Peer] {
        Dictionary(agents.map { ($0.id, AIAgentPeers.agentPeer($0, postbox: account.postbox)) }, uniquingKeysWith: { _, last in last })
    }
}
