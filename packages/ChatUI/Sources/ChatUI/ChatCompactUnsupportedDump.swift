#if DEBUG || LOOM_BENCH
import Foundation
import Postbox
import TelegramCore
import ChatHistoryModel
import InAppSettings

public enum ChatCompactUnsupportedDump {
    static let directory = ProcessInfo.processInfo.environment["SCREENLAB_UNSUPPORTED_DUMP"].map { URL(fileURLWithPath: $0) }
    private static let lock = NSLock()
    nonisolated(unsafe) private static var written = Set<MessageId>()

    private static func blob(_ value: PostboxCoding) -> String {
        let encoder = PostboxEncoder()
        encoder.encodeRootObject(value)
        return encoder.makeData().base64EncodedString()
    }

    private static func object(_ string: String) -> PostboxCoding? {
        guard let data = Data(base64Encoded: string) else { return nil }
        return PostboxDecoder(buffer: MemoryBuffer(data: data)).decodeRootObject()
    }

    private static func idString(_ id: PeerId) -> String {
        "\(id.namespace._internalGetInt32Value()):\(id.id._internalGetInt64Value())"
    }

    private static func peerId(_ string: String?) -> PeerId? {
        guard let parts = string?.split(separator: ":"), parts.count == 2, let namespace = Int32(parts[0]), let id = Int64(parts[1]) else { return nil }
        return PeerId(namespace: PeerId.Namespace._internalFromInt32Value(namespace), id: PeerId.Id._internalFromInt64Value(id))
    }

    static func write(_ entry: ChatHistoryEntry, message: Message, interaction: ChatInteraction) {
        guard let directory else { return }
        lock.lock()
        let fresh = written.insert(message.id).inserted
        lock.unlock()
        guard fresh else { return }
        var peers = Array(message.peers.map { $0.1 })
        if let author = message.author, !peers.contains(where: { $0.id == author.id }) { peers.append(author) }
        if let peer = interaction.peer, !peers.contains(where: { $0.id == peer.id }) { peers.append(peer) }
        for peer in [message.forwardInfo?.author, message.forwardInfo?.source].compactMap({ $0 }) where !peers.contains(where: { $0.id == peer.id }) {
            peers.append(peer)
        }
        var forward: [String: Any]?
        if let info = message.forwardInfo {
            var value: [String: Any] = ["date": info.date, "flags": info.flags.rawValue]
            value["author"] = info.author.map { idString($0.id) }
            value["source"] = info.source.map { idString($0.id) }
            value["signature"] = info.authorSignature
            value["psa"] = info.psaType
            if let source = info.sourceMessageId {
                value["sourceMessage"] = [idString(source.peerId), source.namespace, source.id] as [Any]
            }
            forward = value
        }
        var json: [String: Any] = [
            "accountPeerId": idString(interaction.interactionContext.peerId),
            "peerId": idString(message.id.peerId), "namespace": message.id.namespace, "id": message.id.id,
            "timestamp": message.timestamp, "flags": message.flags.rawValue, "tags": message.tags.rawValue,
            "text": message.text, "author": message.author.map { idString($0.id) } as Any,
            "attributes": message.attributes.filter { !($0 is AdMessageAttribute) }.map(blob), "media": message.media.map(blob), "peers": peers.map(blob),
            "renderType": entry.renderType == .bubble ? "bubble" : "list",
            "itemType": String(describing: entry.itemType), "mode": String(describing: interaction.mode),
            "chatLocation": String(describing: interaction.chatLocation),
            "additional": String(describing: entry.additionalData)
        ]
        json["forward"] = forward
        if let ad = message.adAttribute {
            json["ad"] = ["url": ad.url, "button": ad.buttonText, "recommended": ad.messageType == .recommended, "canReport": ad.canReport, "media": ad.hasContentMedia] as [String: Any]
        }
        json["stories"] = message.associatedStories.map { [idString($0.key.peerId), $0.key.id, $0.value.data.base64EncodedString()] as [Any] }
        json["groupingKey"] = message.groupingKey
        json["threadId"] = message.threadId
        guard let data = try? JSONSerialization.data(withJSONObject: json, options: [.prettyPrinted, .sortedKeys]) else { return }
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: directory.appendingPathComponent("\(idString(message.id.peerId).replacingOccurrences(of: ":", with: "_"))-\(message.id.namespace)-\(message.id.id).json"))
    }

    private static func sampleStory(_ id: StoryId) -> CodableEntry? {
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: Int64(id.id)), partialReference: nil,
                                     resource: LocalFileMediaResource(fileId: Int64(id.id)), previewRepresentations: [], videoThumbnails: [],
                                     immediateThumbnailData: nil, mimeType: "video/mp4", size: 17_900_000,
                                     attributes: [.Video(duration: 58, size: PixelDimensions(width: 720, height: 1280), flags: [.supportsStreaming], preloadSize: nil, coverTime: nil, videoCodec: nil)],
                                     alternativeRepresentations: [])
        let item = Stories.Item(id: id.id, timestamp: 0, expirationTimestamp: 0, media: file, alternativeMediaList: [], mediaAreas: [],
                                text: "Story caption", entities: [], views: nil, privacy: nil, isPinned: false, isExpired: false, isPublic: true,
                                isCloseFriends: false, isContacts: false, isSelectedContacts: false, isForwardingDisabled: false, isEdited: false,
                                isMy: false, myReaction: nil, forwardInfo: nil, music: nil, authorId: id.peerId, folderIds: nil)
        return CodableEntry(Stories.StoredItem.item(item))
    }

    public struct Replay {
        public let chat: Peer
        public let accountPeerId: PeerId
        public let messages: [Message]
        public let monoforumState: MonoforumUIState?
    }

    public static func load(_ path: String, me: Peer) -> Replay? {
        let url = URL(fileURLWithPath: path)
        let files = ((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
        var messages: [Message] = []
        var chat: Peer?
        var account: PeerId?
        var monoforumState: MonoforumUIState?
        for file in files {
            guard let data = try? Data(contentsOf: file), let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let chatId = peerId(json["peerId"] as? String), let accountId = peerId(json["accountPeerId"] as? String) else { continue }
            account = accountId
            if let additional = json["additional"] as? String {
                for state in [MonoforumUIState.vertical, .horizontal, .sidebar] where additional.contains("monoforumState: Optional(InAppSettings.MonoforumUIState.\(state))") {
                    monoforumState = state
                }
            }
            func remap(_ id: PeerId) -> PeerId { id == accountId ? me.id : id }
            var peers = SimpleDictionary<PeerId, Peer>()
            for case let peer as Peer in (json["peers"] as? [String] ?? []).compactMap(object) {
                peers[peer.id] = peer.id == accountId ? me : peer
            }
            peers[me.id] = me
            let messageChat = remap(chatId)
            if chat == nil { chat = peers[messageChat] }
            var attributes = (json["attributes"] as? [String] ?? []).compactMap(object).compactMap { $0 as? MessageAttribute }
            let ad = json["ad"] as? [String: Any]
            if ad != nil || json["namespace"] as? Int32 == Namespaces.Message.Local {
                attributes.append(AdMessageAttribute(opaqueId: Data([1]), messageType: ad?["recommended"] as? Bool == true ? .recommended : .sponsored,
                                                     url: ad?["url"] as? String ?? "https://t.me/telegram", buttonText: ad?["button"] as? String ?? "OPEN WEBSITE",
                                                     sponsorInfo: nil, additionalInfo: nil, canReport: ad?["canReport"] as? Bool ?? false,
                                                     hasContentMedia: ad?["media"] as? Bool ?? true, minDisplayDuration: nil, maxDisplayDuration: nil))
            }
            let media = (json["media"] as? [String] ?? []).compactMap(object).compactMap { $0 as? Media }
            var forwardInfo: MessageForwardInfo?
            if let forward = json["forward"] as? [String: Any] {
                var sourceMessage: MessageId?
                if let parts = forward["sourceMessage"] as? [Any], parts.count == 3, let peer = peerId(parts[0] as? String),
                   let namespace = parts[1] as? Int32, let id = parts[2] as? Int32 {
                    sourceMessage = MessageId(peerId: remap(peer), namespace: namespace, id: id)
                }
                forwardInfo = MessageForwardInfo(author: peerId(forward["author"] as? String).flatMap { peers[remap($0)] },
                                                 source: peerId(forward["source"] as? String).flatMap { peers[remap($0)] },
                                                 sourceMessageId: sourceMessage, date: forward["date"] as? Int32 ?? 0,
                                                 authorSignature: forward["signature"] as? String, psaType: forward["psa"] as? String,
                                                 flags: MessageForwardInfo.Flags(rawValue: forward["flags"] as? Int32 ?? 0))
            }
            let id = MessageId(peerId: messageChat, namespace: json["namespace"] as? Int32 ?? Namespaces.Message.Cloud, id: json["id"] as? Int32 ?? 0)
            let groupingKey = json["groupingKey"] as? Int64
            var stories: [StoryId: CodableEntry] = [:]
            for case let story as [Any] in json["stories"] as? [Any] ?? [] {
                guard story.count == 3, let peer = peerId(story[0] as? String), let storyId = story[1] as? Int32,
                      let data = (story[2] as? String).flatMap({ Data(base64Encoded: $0) }) else { continue }
                stories[StoryId(peerId: remap(peer), id: storyId)] = CodableEntry(data: data)
            }
            for case let story as TelegramMediaStory in media where stories[story.storyId] == nil && !json.keys.contains("stories") {
                stories[story.storyId] = sampleStory(story.storyId)
            }
            messages.append(Message(stableId: UInt32(truncatingIfNeeded: id.id), stableVersion: 0, id: id, globallyUniqueId: nil, groupingKey: groupingKey,
                                    groupInfo: groupingKey.map { MessageGroupInfo(stableId: UInt32(truncatingIfNeeded: $0)) }, threadId: json["threadId"] as? Int64,
                                    timestamp: json["timestamp"] as? Int32 ?? 0, flags: MessageFlags(rawValue: json["flags"] as? UInt32 ?? 0),
                                    tags: MessageTags(rawValue: json["tags"] as? UInt32 ?? 0), globalTags: [], localTags: [], customTags: [],
                                    forwardInfo: forwardInfo, author: peerId(json["author"] as? String).flatMap { peers[remap($0)] },
                                    text: json["text"] as? String ?? "", attributes: attributes, media: media, peers: peers,
                                    associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                                    associatedThreadInfo: nil, associatedStories: stories))
            if groupingKey != nil, let first = messages.last {
                for offset in 1 ... 2 {
                    let sibling = MessageId(peerId: id.peerId, namespace: id.namespace, id: id.id + Int32(offset))
                    messages.append(first.withUpdatedText("").withUpdatedId(id: sibling).withUpdatedStableId(stableId: UInt32(truncatingIfNeeded: sibling.id)))
                }
            }
        }
        guard let chat, let account else { return nil }
        return Replay(chat: chat, accountPeerId: account, messages: messages.sorted { $0.index < $1.index }, monoforumState: monoforumState)
    }
}
#endif
