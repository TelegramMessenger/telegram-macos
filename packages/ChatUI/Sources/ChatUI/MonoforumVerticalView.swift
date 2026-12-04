import TGUIKit
import TelegramCore
import Postbox
import Cocoa
import Localization
import TelegramTheme
import LocalAnimations

public struct MonoforumItem : Equatable {

    public enum MediaItem {
        case topic(Int64)
        case avatar(EnginePeer)
        case image(CGImage)
    }

    public enum Mode : Equatable {
        case normal(EngineChatList.Item)
        case allChats
        case newChat

        public var stableId: AnyHashable {
            switch self {
            case let .normal(item):
                return item.id
            case .allChats:
                return -1
            case .newChat:
                return Message.newTopicThreadId
            }
        }
    }

    public let mode: Mode

    public var item: EngineChatList.Item? {
        switch mode {
        case let .normal(item):
            return item
        default:
            return nil
        }
    }

    public init(mode: Mode) {
        self.mode = mode
    }

    public var title: String {
        switch self.mode {
        case .normal(let item):
            if let threadData = item.threadData {
                return threadData.info.title
            } else {
                return item.renderedPeer.chatMainPeer?._asPeer().displayTitle ?? ""
            }
        case .allChats:
            return L.chat.monoforumUIAllTab
        case .newChat:
            return L.chatMonoforum.newChat
        }
    }

    public func mediaItem(selected: Bool) -> MediaItem? {
        switch self.mode {
        case let .normal(item):
            if let threadData = item.threadData {
                if let icon = threadData.info.icon {
                    return .topic(icon)
                } else {
                    return .topic(0)
                }
            }
            if let peer = item.renderedPeer.chatMainPeer {
                return .avatar(peer)
            }
        case .allChats:
            return .image(TelegramThemeHooks.shared.image(.iconSidebarAllChats).precomposed(selected ? theme.colors.accent : theme.colors.text))
        case .newChat:
            return .image(TelegramThemeHooks.shared.image(.iconNewThreadSmall).precomposed(selected ? theme.colors.accent : theme.colors.text))
        }

        return nil
    }

    public var id: EngineChatList.Item.Id? {
        return item?.id
    }

    public var uniqueId: Int64 {
        switch self.mode {
        case .normal(let item):
            switch item.id {
            case let .chatList(peerId):
                return peerId.toInt64()
            case let .forum(threadId):
                return threadId
            }
        case .allChats:
            return 0
        case .newChat:
            return 0
        }
    }

    public var pinnedIndex: UInt16? {
        return self.item?.chatListIndex.pinningIndex
    }

    public var file: TelegramMediaFile {
        return LocalAnimatedSticker.duck_empty.file
    }
}

public class MonoforumVerticalView: View {
    private var loomView: ChatScreenMonoforumView?

    public required init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        layer?.masksToBounds = false
        backgroundColor = .clear
    }

    public override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        backgroundColor = .clear
        loomView?.updateLocalizationAndTheme(theme: theme)
    }

    public required convenience init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    public func set(items: [MonoforumItem], selected: Int64?, chatInteraction: ChatInteraction, animated: Bool) {
        if loomView == nil, let view = ChatScreenMonoforumView(frame: bounds, chatInteraction: chatInteraction) {
            loomView = view
            addSubview(view)
        }
        loomView?.set(items: items, selected: selected, chatInteraction: chatInteraction, animated: animated)
    }

    public override func layout() {
        super.layout()
        updateLayout(size: frame.size, transition: .immediate)
    }

    public func updateLayout(size: NSSize, transition: ContainedViewLayoutTransition) {
        guard let loomView else { return }
        transition.updateFrame(view: loomView, frame: size.bounds)
        loomView.updateLayout(size: size, transition: transition)
    }
}
