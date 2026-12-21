import Cocoa
import ChatHeaderPanels
import LoomAppKit
import TelegramCore
import Postbox
import SwiftSignalKit
import TelegramTheme
import TelegramUtils
import LoomCore
import LoomUI

enum ChatScreenMonoforum {
    static let iconSize: CGFloat = 30

    static func column(items: [EngineChatList.Item], selected: Int64?, chatInteraction: ChatInteraction, size: NSSize, images: ChatScreenMonoforumImages) -> [String: Value] {
        images.beginTopics()
        let data = ChatHeaderState.MonoforumData(items: items, selected: selected)
        let record = data.records(chatInteraction) { item, id in
            if let info = item.threadData?.info { return images.topic(info, fileId: info.icon ?? 0, isGeneral: id == 1, key: id) }
            return item.renderedPeer.chatMainPeer.map(images.avatar)
        }
        return record.merging(["w": .double(size.width), "h": .double(size.height), "layoutWidth": .double(size.width)]).dictionary
    }
}

final class ChatScreenMonoforumImages: LoomImageSource {
    static let avatarPrefix = "mfv.avatar."
    static let topicPrefix = "mfv.topic."

    private let account: Account
    private var peers: [Int64: EnginePeer] = [:]
    private var topics: [String: (info: EngineMessageHistoryThread.Info, isGeneral: Bool)] = [:]
    private var usedTopics: [String: (info: EngineMessageHistoryThread.Info, isGeneral: Bool)] = [:]

    init(account: Account) {
        self.account = account
    }

    func avatar(_ peer: EnginePeer) -> String {
        let key = peer.id.toInt64()
        peers[key] = peer
        return ChatScreenMonoforumImages.avatarPrefix + String(key)
    }

    func beginTopics() {
        topics = usedTopics
        usedTopics = [:]
    }

    func topic(_ info: EngineMessageHistoryThread.Info, fileId: Int64, isGeneral: Bool, key: Int64) -> String {
        let name = ChatScreenMonoforumImages.topicPrefix + "\(key).\(fileId).\(info.iconColor).\(info.title.hashValue)"
        topics[name] = (info, isGeneral)
        usedTopics[name] = (info, isGeneral)
        return name
    }

    func handles(_ name: String) -> Bool {
        name.hasPrefix(ChatScreenMonoforumImages.avatarPrefix) || name.hasPrefix(ChatScreenMonoforumImages.topicPrefix)
    }

    func loadImage(_ name: String, size _: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let photo: PeerPhoto
        let font: NSFont
        if let topic = topics[name] {
            photo = .topic(topic.info, topic.isGeneral)
            font = .medium(17)
        } else if name.hasPrefix(Self.avatarPrefix), let raw = Int64(name.dropFirst(Self.avatarPrefix.count)), let peer = peers[raw]?._asPeer() {
            photo = .peer(peer, peer.smallProfileImage, peer.namePeerColor, peerDisplayLetters(peer), nil, nil)
            font = .avatar(13)
        } else {
            update(nil, false)
            return nil
        }
        let side = ChatScreenMonoforum.iconSize
        let image = peerAvatarImage(account: account, photo: photo, displayDimensions: NSMakeSize(side, side), scale: scale, font: font)
        let disposable = (image |> deliverOnMainQueue).start(next: { image, _ in update(image, false) })
        return LoomImageRequest(cancel: disposable.dispose)
    }
}
