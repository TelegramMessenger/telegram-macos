import QuartzCore
import ChatCore
import ChatHeaderPanels
import TelegramCore
import TelegramContext
import InputDataUI
import LoomCore
import LoomAppKit
import LoomUI

final class ChatScreenMonoforumHost {
    let screen: LoomEmbeddedScreen
    var view: LoomView { screen.view }

    private let images: ChatScreenMonoforumImages
    private weak var chatInteraction: ChatInteraction?
    private var items: [EngineChatList.Item] = []
    private var selectedId: Int64?
    private var record: [String: Value] = [:]

    init?(frame: NSRect, chatInteraction: ChatInteraction) {
        let context = chatInteraction.interactionContext
        guard let environment = (context as? LoomUIContextProviding)?.loomUI else { return nil }
        let images = ChatScreenMonoforumImages(account: context.account)
        guard let screen = LoomEmbeddedScreen(.bundled(id: "chat.screen.monoforum", bundle: .module), environment: environment, account: context as AnyObject, frame: frame, images: images, rendersInitially: false) else { return nil }
        self.screen = screen
        self.images = images
        self.chatInteraction = chatInteraction
        screen.onEvent = { [weak self] name, args in self?.perform(name, args) }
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
        record = ChatScreenMonoforum.column(items: items, selected: selected, chatInteraction: chatInteraction, size: view.frame.size, images: images)
        push(animated: animated)
    }

    func updateLayout(frame: NSRect, transition: ContainedViewLayoutTransition) {
        transition.updateFrame(view: view, frame: frame)
        guard !record.isEmpty else { return }
        record["w"] = .double(Double(frame.width))
        record["h"] = .double(Double(frame.height))
        push(animated: transition.isAnimated)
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

    private var pushed: Value?

    private func push(animated: Bool) {
        let value = Value.record(LoomRecord(record))
        guard value != pushed else { return }
        pushed = value
        CATransaction.begin()
        CATransaction.setDisableActions(!animated)
        if !screen.handle("update", [value]) { screen.view.updateNow() }
        CATransaction.commit()
    }
}
