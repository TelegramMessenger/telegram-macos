import Foundation
import PlatformServices
import ChatCore
import ChatHeaderPanels
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomUI
import Postbox
import SwiftSignalKit
import TelegramUtils

final class ChatTopicImages: LoomImageSource {
    private static let prefix = "topic:"
    private let account: Account
    private let fallback: LoomImageSource?

    init(account: Account, fallback: LoomImageSource? = nil) {
        self.account = account
        self.fallback = fallback
    }

    static func name(_ info: EngineMessageHistoryThread.Info, general: Bool) -> String {
        "\(prefix)\(info.icon ?? 0):\(info.iconColor):\(general):\(info.title)"
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) || fallback?.handles(name) == true }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (LoomPixelImage?, Bool) -> Void) -> LoomImageRequest? {
        guard name.hasPrefix(Self.prefix) else { return fallback?.loadImage(name, size: size, scale: scale, update: update) }
        let parts = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, let icon = Int64(parts[0]), let color = Int32(parts[1]) else { return nil }
        let info = EngineMessageHistoryThread.Info(title: String(parts[3]), icon: icon == 0 ? nil : icon, iconColor: color)
        let image = peerAvatarImage(account: account, photo: .topic(info, parts[2] == "true"), displayDimensions: size, scale: scale)
        let disposable = (image |> deliverOnMainQueue).start(next: { image, _ in update(image, false) })
        return LoomImageRequest(cancel: disposable.dispose)
    }
}

extension ChatControllerView {
    func showTopics(_ topics: ChatHeaderState.MonoforumData, animated: Bool) {
        topicTabs = topics
        screenHost.avatars.update(topics.items.compactMap { $0.renderedPeer.chatMainPeer?._asPeer() })
        let records = topics.records(chatInteraction) { item, id in
            item.threadData.map { ChatTopicImages.name($0.info, general: id == 1) } ?? item.renderedPeer.chatMainPeer.map { LoomPeerAvatars.name($0.id) }
        }
        _ = view.runtime.handle("tabs", [.record(records), .bool(animated)])
    }

    func performTopics(_ name: String, _ args: [Value]) {
        guard var topics = topicTabs else { return }
        let index = args.first?.asInt ?? 0, item = topics.items.indices.contains(index - 1) ? topics.items[index - 1] : nil
        switch name {
        case "monoforumToggle":
            chatInteraction.toggleMonoforumState()
        case "monoforumSelect":
            let id = item.map(ChatHeaderState.MonoforumData.threadId) ?? 0
            chatInteraction.updateChatLocationThread(id == 0 ? nil : id)
        case "monoforumMenu":
            let menu = chatInteraction.monoforumMenuItems(item)
            if !menu.isEmpty, let event = view.menuEvent { LoomMenuHost.present(menu, event: event, for: view) }
        case "monoforumMove":
            guard item != nil, let to = args.last?.asInt, topics.items.indices.contains(to - 1) else { return }
            topics.items.move(at: index - 1, to: to - 1)
            showTopics(topics, animated: false)
            view.updateNow()
        default:
            break
        }
    }
}
