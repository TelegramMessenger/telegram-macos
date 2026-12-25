import ChatCore
import ChatHeaderPanels
import ChatInputPanel
import LoomCore
import LoomUI

private final class ChatSearchInputContextHelperAdapter: ChatSearchInputContextHelper {
    private let helper: InputContextHelper

    init(chatInteraction: ChatInteraction) {
        let helper = InputContextHelper(chatInteraction: chatInteraction, highlightInsteadOfSelect: true)
        helper.fullWidthInset = 12
        self.helper = helper
    }

    func present(result: ChatPresentationInputQueryResult?, in document: ChatHeaderDocumentView, anchor: String, selectIndex: Int?, animated: Bool) {
        let scene = document.scene, view = scene.view
        guard view.element(id: anchor) != nil else { return }
        helper.context(with: result, for: view, relativeView: view, position: .below, selectIndex: selectIndex, animated: animated, viewport: scene.viewport,
                       anchor: { [weak view] in view.flatMap { view in view.element(id: anchor).map(view.rect(of:)) } ?? .zero }, mount: { scene.popup(LoomSplitSlot($0)) })
    }

    func updateLayout(in document: ChatHeaderDocumentView) {
        if case let .record(placing)? = document.scene.view.runtime.value(of: "placing"), let d = placing["d"], let c = placing["c"] { helper.updateLayout(motion: d.isTruthy ? ["duration": d, "curve": c] : .null) }
    }

    func dismiss() {
        helper.dismiss()
    }
}

extension LoomCurve {
    var motion: Value {
        let name = if case let .timing(name) = kind { name == "easeInEaseOut" ? "easeInOut" : name } else { "spring" }
        return ["duration": .double(duration), "curve": .string(name)]
    }
}

private let installChatHeaderPanelsHooksOnce: Void = {
    ChatHeaderPanelsHooks.chatMenuItems = { chatMenuItems(for: $0, entry: nil, textLayout: nil, chatInteraction: $1) }
    ChatHeaderPanelsHooks.makeSearchInputContextHelper = { ChatSearchInputContextHelperAdapter(chatInteraction: $0) }
}()

func installChatHeaderPanelsHooksIfNeeded() {
    _ = installChatHeaderPanelsHooksOnce
}
