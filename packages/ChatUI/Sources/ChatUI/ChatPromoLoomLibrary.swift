import AlertsUI
import ChatHistoryModel
import Cocoa
import InAppSettings
import InputDataUI
import Localization
import LoomCore
import LoomTelegram
import LoomUI
import TelegramContext
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit

final class ChatPromoContentHost: View {
    private let container = ChatAccessoryView()
    private var node: ChatSponsoredModel?

    override init() {
        super.init(frame: .zero)
        isEventLess = true
        container.userInteractionEnabled = false
        container.backgroundColor = .clear
        addSubview(container)
    }

    required init?(coder: NSCoder) { nil }

    required init(frame frameRect: NSRect) {
        fatalError("init(frame:) has not been implemented")
    }

    var accessibilityText: String {
        container.accessibilityLabel() ?? ""
    }

    func update(_ kind: EngineChatList.AdditionalItem.PromoInfo.Content, context: any AccountContextProtocol) {
        if let node {
            node.update(title: kind.title, text: kind.text)
        } else {
            let node = ChatSponsoredModel(context: context, title: kind.title, text: kind.text)
            node.view = container
            self.node = node
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        if let node {
            node.measureSize(frame.width)
            container.setFrameSize(NSSize(width: frame.width, height: node.size.height))
        }
        container.frame = container.centerFrameY(x: 0)
        node?.setNeedDisplay()
    }
}

final class ChatPromoLoomView: ChatHeaderLoomPanelView {
    override class var screenId: String { "chat.header.promo" }
    override class var childControlIds: Set<String> { ["dismiss"] }

    private lazy var content = ChatPromoContentHost()
    private let drawnContent = ChatPromoContent()
    private var hosted = false
    private var kind: EngineChatList.AdditionalItem.PromoInfo.Content?

    override class func makeImages(_ chatInteraction: ChatInteraction) -> LoomImageSource? {
        ChatPinnedImages(fallback: (chatInteraction.interactionContext as? LoomUIContextProviding)?.loomImages, context: chatInteraction.interactionContext)
    }

    override func prepare(_ state: ChatHeaderState) {
        guard case let .promo(kind) = state.main else { return }
        self.kind = kind
        if hosted {
            content.update(kind, context: chatInteraction.interactionContext)
        }
    }

    override func initialRecord(_ state: ChatHeaderState) -> Value {
        guard frame.width > 0, let value = sizeRecord(frame.size) else { return ChatPromoLoomView.record(state, chatInteraction: chatInteraction) }
        return value
    }

    override func update(with state: ChatHeaderState, animated: Bool) {
        super.update(with: state, animated: animated)
        if let value = sizeRecord(frame.size) {
            push(value)
        }
    }

    override class func record(_ state: ChatHeaderState, chatInteraction: ChatInteraction) -> Value {
        let size = ChatHeaderLoomPanels.dismissSize
        return .record(["dismissWidth": .double(Double(size.width)), "dismissY": .double(Double(ChatHeaderLoomPanels.centerY(size.height))), "label": .string(""), "drawn": .bool(false)])
    }

    override func sizeRecord(_ size: NSSize) -> Value? {
        let dismiss = ChatHeaderLoomPanels.dismissSize
        var fields: [String: Value] = ["dismissWidth": .double(Double(dismiss.width)), "dismissY": .double(Double(ChatHeaderLoomPanels.centerY(dismiss.height))), "drawn": .bool(false)]
        if let kind {
            if case let .record(record) = drawnContent.record(title: kind.title, text: kind.text, width: max(0, size.width - 70), images: (images as? ChatPinnedImages)?.named) {
                fields.merge(record.dictionary, uniquingKeysWith: { _, new in new })
            }
            fields["label"] = .string([kind.title, kind.text].filter { !$0.isEmpty }.joined(separator: ". "))
        } else {
            fields["label"] = .string(!hosted ? "" : content.accessibilityText)
        }
        return .record(LoomRecord(fields))
    }

    override func media(_ element: Element) -> LoomNativeControl? {
        guard element.style.image == "promo:content" else { return nil }
        if !hosted {
            hosted = true
            if let kind {
                content.update(kind, context: chatInteraction.interactionContext)
            }
        }
        return ChatPinnedNativeView(content)
    }

    override func updateLocalizationAndTheme(theme: PresentationTheme) {
        super.updateLocalizationAndTheme(theme: theme)
        if let kind {
            if hosted {
                content.update(kind, context: chatInteraction.interactionContext)
            }
            if let value = sizeRecord(frame.size) {
                push(value)
            }
        }
    }

    override func perform(_ action: LoomChatHeaderAction, arguments: [Value]) {
        let chatInteraction = self.chatInteraction
        switch ChatPromoTap.route(action, kind: kind) {
        case .dismiss:
            FastSettings.removePromoTitle(for: chatInteraction.peerId)
            chatInteraction.update({ $0.withoutInitialAction() })
        case .proxyAlert:
            verifyAlert_button(for: chatInteraction.interactionContext.window, header: L.chat.proxySponsoredAlertHeader, information: L.chat.proxySponsoredAlertText, cancel: "", option: L.chat.proxySponsoredAlertSettings, successHandler: { [weak chatInteraction] result in
                if case .thrid = result {
                    chatInteraction?.openProxySettings()
                }
            })
        case let .psaAlert(learnMore):
            guard let kind else { return }
            verifyAlert_button(for: chatInteraction.interactionContext.window, header: kind.title, information: kind.text, cancel: "", option: learnMore, successHandler: { result in
                if case .thrid = result {
                    LinkHooks.shared.openExternalLink(learnMore, false)
                }
            })
        case nil:
            break
        }
    }
}

enum ChatPromoTap: Equatable {
    case dismiss
    case proxyAlert
    case psaAlert(learnMore: String)

    static func route(_ action: LoomChatHeaderAction, kind: EngineChatList.AdditionalItem.PromoInfo.Content?) -> ChatPromoTap? {
        switch action {
        case .dismissPromo:
            return .dismiss
        case .openPromo:
            guard let kind else { return nil }
            switch kind {
            case .proxy:
                return .proxyAlert
            case .psa:
                return kind.learnMore.map { .psaAlert(learnMore: $0) }
            }
        default:
            return nil
        }
    }
}
