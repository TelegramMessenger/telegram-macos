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

    init(account: Account) { self.account = account }

    static func name(_ info: EngineMessageHistoryThread.Info, general: Bool) -> String {
        "\(prefix)\(info.icon ?? 0):\(info.iconColor):\(general):\(info.title)"
    }

    func handles(_ name: String) -> Bool { name.hasPrefix(Self.prefix) }

    func loadImage(_ name: String, size: CGSize, scale: CGFloat, update: @escaping (CGImage?, Bool) -> Void) -> LoomImageRequest? {
        let parts = name.dropFirst(Self.prefix.count).split(separator: ":", maxSplits: 3, omittingEmptySubsequences: false)
        guard parts.count == 4, let icon = Int64(parts[0]), let color = Int32(parts[1]) else { return nil }
        let info = EngineMessageHistoryThread.Info(title: String(parts[3]), icon: icon == 0 ? nil : icon, iconColor: color)
        let image = peerAvatarImage(account: account, photo: .topic(info, parts[2] == "true"), displayDimensions: size, scale: scale)
        let disposable = (image |> deliverOnMainQueue).start(next: { image, _ in update(image, false) })
        return LoomImageRequest(cancel: disposable.dispose)
    }
}

final class ChatScreenMonoforumHost {
    let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }

    private let images: any LoomPeerAvatarSource
    private weak var chatInteraction: ChatInteraction?
    private var items: [EngineChatList.Item] = []
    private var selectedId: Int64?

    init?(frame: NSRect, chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = LoomPeerAvatars.make(account: context.account, fallback: ChatTopicImages(account: context.account), placeholderFont: { _ in .avatar(13) })
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.monoforum", bundle: .module), environment: environment, account: context as AnyObject, frame: frame, images: images, rendersInitially: false) else { return nil }
        self.screen = screen
        self.images = images
        self.chatInteraction = chatInteraction
        screen.onEvent = { [weak self] name, args in self?.perform(name, args) }
        layout(frame.size, animated: false)
    }

    private func perform(_ name: String, _ args: [Value]) {
        guard let chatInteraction else { return }
        switch name {
        case "monoforumToggle":
            chatInteraction.toggleMonoforumState()
        case "monoforumSelect", "monoforumMenu":
            guard let index = args.first?.asInt, index >= 0, index <= items.count else { return }
            let item = index == 0 ? nil : items[index - 1]
            if name == "monoforumSelect" {
                let id = item.map(ChatHeaderState.MonoforumData.threadId) ?? 0
                chatInteraction.updateChatLocationThread(id == 0 ? nil : id)
            } else if let event = view.menuEvent {
                let menu = chatInteraction.monoforumMenuItems(item)
                if !menu.isEmpty { LoomMenuHost.present(menu, event: event, for: view) }
            }
        case "monoforumMove":
            guard args.count == 2, let from = args[0].asInt, let to = args[1].asInt, items.indices.contains(from - 1), items.indices.contains(to - 1) else { return }
            var reordered = items
            reordered.move(at: from - 1, to: to - 1)
            set(items: reordered, selected: selectedId, chatInteraction: chatInteraction, animated: false)
        default:
            break
        }
    }

    func refreshTheme() {
        if let chatInteraction {
            set(items: items, selected: selectedId, chatInteraction: chatInteraction, animated: false)
        }
    }

    func set(items: [EngineChatList.Item], selected: Int64?, chatInteraction: ChatInteraction, animated: Bool) {
        self.chatInteraction = chatInteraction
        self.items = items
        self.selectedId = selected
        images.update(items.compactMap { $0.renderedPeer.chatMainPeer?._asPeer() })
        let topics = ChatHeaderState.MonoforumData(items: items, selected: selected).records(chatInteraction) { item, id in
            item.threadData.map { ChatTopicImages.name($0.info, general: id == 1) } ?? item.renderedPeer.chatMainPeer.map { LoomPeerAvatars.name($0.id) }
        }
        send("update", [.record(topics)], animated: animated)
    }

    func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: view, frame: frame)
        layout(frame.size, animated: transition.isAnimated)
    }

    private func layout(_ size: NSSize, animated: Bool) {
        send("layout", [.double(size.width), .double(size.height)], animated: animated)
    }

    func animateEntry(from start: NSPoint, to end: NSPoint, alpha: CGFloat, duration: Double) {
        guard let offsets = motionOffsets(from: start, to: end) else { return }
        _ = screen.handle("enter", offsets + [.double(Double(alpha)), .double(duration)])
        view.mirrorKeyframes(of: "mfv.motion", onto: view)
    }

    private func motionOffsets(from start: NSPoint, to end: NSPoint) -> [Value]? {
        guard let origin = view.layer?.position else { return nil }
        let down: CGFloat = view.superview?.isFlipped == false ? -1 : 1
        func offset(_ point: NSPoint) -> Value {
            .list([.double(Double(point.x - origin.x)), .double(Double((point.y - origin.y) * down))])
        }
        return [offset(start), offset(end)]
    }

    func remove(to position: NSPoint?, animated: Bool) {
        guard animated, let position, let offsets = motionOffsets(from: view.frame.origin, to: position) else {
            view.removeFromSuperview()
            return
        }
        _ = screen.handle("leave", offsets)
        view.mirrorKeyframes(of: "mfv.motion", onto: view, holdsLastFrame: true) { [view] in
            view.removeFromSuperview()
        }
    }

    private func send(_ name: String, _ arguments: [Value], animated: Bool) {
        Platform.current.compositor.batch(animated: animated) { _ = screen.handle(name, arguments) }
    }
}
