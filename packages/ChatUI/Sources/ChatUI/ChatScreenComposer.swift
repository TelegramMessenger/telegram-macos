import ChatModeTypes
import LoomUI; import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramUtils
import InputTextView
import InputDataUI
import Foundation; import PlatformServices; import LoomCore

extension ChatControllerView {
    func updateComposer(peerView: PeerView? = nil, dragging: Bool? = nil) {
        let channel = chatInteraction.peer as? TelegramChannel
        let community = channel?.linkedCommunityId.flatMap { peerView?.peers[$0] as? TelegramCommunity }
        screenHost.update("composer",
            .bool(chatInteraction.presentation.isNotAccessible), .bool(channel?.isSupergroup == true),
            .bool(channel?.participationStatus == .left), .bool(community?.participationStatus == .member), dragging.map(Value.bool) ?? .null)
    }

    func syncHistoryInset(_ height: CGFloat) {
        guard let plan = screenLayout?.request("inputInset", [
            .double(height), .double(Double(chatInteraction.bottomInset.with { $0 }))
        ]), let bottom = plan["bottom"]?.asFiniteDouble else { return }
        _ = chatInteraction.bottomInset.swap(bottom)
        guard plan["changed"]?.isTruthy == true else { return }
        loomHistoryList.pins.move(animated: window != nil) { screenHost.flush() }
        guard let item = history.item(stableId: ChatHistoryEntryId.bottom),
              let index = history.index(of: item) else { return }
        if item.view != nil || history.historyRowIsRealized(index) {
            history.noteHeightOfRowWithVerticalAnimation(index)
        } else {
            Platform.current.compositor.begin(animated: nil)
            history.noteHeightOfRow(index, false)
            Platform.current.compositor.commit()
        }
    }

    public func inputChanged(height: CGFloat, animated: Bool) {
        updateInputLayout(height: height, transition: panelTransition(animated: animated))
    }

    func updateInputLayout(height: CGFloat, transition: ContainedViewLayoutTransition) {
        if view.superview != nil {
            updateLayout(transition: transition)
        }
        syncHistoryInset(height)
    }

    func updateTextInputSuggestions(_ files: [TelegramMediaFile], range: NSRange, animated: Bool) {
        if !files.isEmpty {
            let current: InputSwapSuggestionsPanel
            let isNew: Bool
            if let view = self.textInputSuggestionsView {
                current = view
                isNew = false
            } else {
                current = InputSwapSuggestionsPanel(inputView: self.inputView.textView, anchorView: self.inputView.textFieldContainer, relativeView: view, context: chatInteraction.interactionContext, highlightRect: { [weak self] range, whole in
                    return self?.inputView.textView.highlight(for: range, whole: whole) ?? .zero
                })
                self.textInputSuggestionsView = current
                isNew = true
            }
            current.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let view = self.textInputSuggestionsView {
            view.close(animated: animated)
            self.textInputSuggestionsView = nil
        }
    }

    func mountComposer(_ screen: LoomRecord, transition: ContainedViewLayoutTransition) {
        guard let inputRect = screen.rect("input") else { return }
        inputView.updateFrame(inputRect, transition: transition)

        inputContextHelper.updateLayout(transition)

        history.scrollerInsets = NSEdgeInsets(top: 0, left: 0, bottom: screen.number("scrollInset"), right: 0)
        loomHistoryList.pins.empty.update()
        transcriptionLoom?.updateLayout()
    }
}

extension ChatControllerView: ChatVoiceTranscriptionPanelHost {
    public func animateTranscriptionButton(from origin: ChatDictationButtonOrigin) {
        inputView.sendButton.animateDictationTransition(from: origin)
    }

    public func updateTranscriptionLevel(_ level: CGFloat) {
        inputView.sendButton.updateDictationLevel(level)
    }

    public var transcriptionEditor: InputEditingSession? {
        return inputView.textView
    }

    public func hideTranscriptionView(animated: Bool) {
        let animated = animated && window != nil
        inputView.setTranscribing(false, animated: animated)
        let loom = transcriptionLoom
        transcriptionLoom = nil
        loom?.hide(animated: animated)
    }
}
