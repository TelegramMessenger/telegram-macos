import ChatCore
import ChatHeaderPanels
import ChatInputPanel
import InlineStickerLayer
import LoomUI
import Postbox

private final class ChatSearchInputContextHelperAdapter: ChatSearchInputContextHelper {
    private let helper: InputContextHelper

    init(chatInteraction: ChatInteraction) {
        let helper = InputContextHelper(chatInteraction: chatInteraction, highlightInsteadOfSelect: true)
        helper.fullWidthInset = 12
        self.helper = helper
    }

    var onSearchMessageSelected: ((Message) -> Void)? {
        get { helper.onSearchMessageSelected }
        set { helper.onSearchMessageSelected = newValue }
    }

    func present(result: ChatPresentationInputQueryResult?, in document: ChatHeaderDocumentView, anchor: String, selectIndex: Int?, animated: Bool) {
        guard let relative = document.anchor(for: anchor, slot: "search"), let container = document.screen.view.superview else { return }
        let placement = document.popupPlacement
        helper.context(with: result, for: container, relativeView: relative, position: .below, selectIndex: selectIndex, animated: animated,
                       viewport: placement?.viewport, mount: placement.map { target in { target.mount(LoomSplitSlot($0)) } })
    }

    func updateLayout(animated: Bool) {
        helper.updateLayout(animated: animated)
    }

    func dismiss() {
        helper.dismiss()
    }
}

private let installChatHeaderPanelsHooksOnce: Void = {
    ChatHeaderPanelsHooks.shared = ChatHeaderPanelsHooks(
        chatMenuItems: { message, chatInteraction in
            chatMenuItems(for: message, entry: nil, textLayout: nil, chatInteraction: chatInteraction)
        },
        emojiImage: { file, account, size, scale, color in
            ChatLoomDrawnWebpageMedia.emojiImage(file, account: account, size: size, scale: scale, textColor: color)
        },
        fieldMotionDuration: ChatInputSendModel.fieldMotionDuration,
        scrambleSymbols: ChatDictationTextEffect.allSymbols,
        makeSearchInputContextHelper: { interaction in
            ChatSearchInputContextHelperAdapter(chatInteraction: interaction)
        },
        makeAccessoryEmoji: { emoji, size, color, context in
            LoomAnimatedEmoji.make(InlineStickerItem(source: .attribute(emoji)), size: size, tint: color.cgColor, context: context)
        }
    )
}()

func installChatHeaderPanelsHooksIfNeeded() {
    _ = installChatHeaderPanelsHooksOnce
}
