import Foundation
import InputDataUI
import TelegramCore

extension ChatController {
    func showChatThemeSelector() {
        guard themeSelector == nil else {
            return
        }
        let context = self.context
        if let peer = chatInteraction.peer as? TelegramChannel {
            if peer.hasPermission(.changeInfo), let navigation = page?.navigationController {
                LoomScreens.open("settings.selectcolor", context: context, native: ["peer": peer], presentation: .push, navigation: navigation)
            }
            return
        }
        guard let peer = chatInteraction.peer else { return }
        let previewID = UUID()
        let assets = ChatThemeAssets(context, peer, uiState.emoticon, chatThemeValue.get()) { [weak self] preview in
            guard let self, self.themeSelectorPreviewID == previewID else { return }
            self.chatThemeTempValue.set(.single(preview))
        }
        guard let selector = LoomScreens.controller("chat.themeSelector", context: context, native: ["assets": assets], onResult: { [weak self] result in
            guard let self, self.themeSelectorPreviewID == previewID else { return }
            if result.isTruthy {
                self.themeSelectorPreviewID = nil
                self.chatThemeTempValue.set(.single(nil))
            }
            self.genericView.hideChatThemeSelector(animated: true)
            self.themeSelector = nil
            self.chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedThemeEditing(false) } }
        }) as? LoomScreenController else { return }
        if themeSelectorPreviewID != nil { chatThemeTempValue.set(.single(nil)) }
        themeSelector = selector
        themeSelectorPreviewID = previewID
        chatInteraction.update { $0.updatedInterfaceState { $0.withUpdatedThemeEditing(true) } }
        let showIfReady = { [weak self, weak selector] in
            guard let self, let selector, self.themeSelector === selector,
                  selector.currentState["ready"]?.isTruthy == true, selector.view.superview == nil else { return }
            self.genericView.showChatThemeSelector(.init(selector.view), animated: true)
        }
        selector.observe("ready") { _ in showIfReady() }
        selector.loadViewIfNeeded(genericView.selectorPlacement(in: page?.frame ?? genericView.frame, size: nil, animated: true).frame)
        showIfReady()
    }
}
