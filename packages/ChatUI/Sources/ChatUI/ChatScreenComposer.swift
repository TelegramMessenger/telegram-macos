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

    func syncHistoryInset(_ height: CGFloat, animated: Bool = false) {
        guard let plan = screenLayout?.request("inputInset", [
            .double(height), .double(Double(chatInteraction.bottomInset.with { $0 }))
        ]), plan["changed"]?.isTruthy == true, let bottom = plan["bottom"]?.asFiniteDouble else { return }
        _ = chatInteraction.bottomInset.swap(bottom)
        let slides = animated && window != nil
        loomHistoryList.pins.move(animated: slides) {
            screenHost.flush()
            guard let index = history.item(stableId: ChatHistoryEntryId.bottom).flatMap(history.index(of:)) else { return }
            if slides && (history.positionBridge.isPinned || history.visibleRows().contains(index)) {
                history.noteHeightOfRowWithVerticalAnimation(index)
            } else {
                history.noteHeightOfRow(index, false)
            }
        }
    }

    public func inputChanged(height: CGFloat, animated: Bool) {
        Platform.current.compositor.batch {
            if view.superview != nil { moveComposer(animated: animated) }
            syncHistoryInset(height, animated: animated)
        }
    }

    func updateTextInputSuggestions(_ files: [TelegramMediaFile], range: NSRange, animated: Bool) {
        if !files.isEmpty {
            let isNew = textInputSuggestionsView == nil
            let panel = textInputSuggestionsView ?? InputSwapSuggestionsPanel(inputView: inputView.textView, anchorView: inputView.textFieldContainer, relativeView: view, context: chatInteraction.interactionContext, highlightRect: { [weak self] in
                self?.inputView.textView.highlight(for: $0) ?? .zero
            })
            textInputSuggestionsView = panel
            panel.apply(files, range: range, animated: animated, isNew: isNew)
        } else if let view = self.textInputSuggestionsView {
            view.close(animated: animated)
            self.textInputSuggestionsView = nil
        }
    }

    func mountComposer(_ screen: LoomRecord) {
        guard let inputRect = screen.rect("input") else { return }
        let motion = screen["motion"] ?? .null
        inputView.updateFrame(inputRect, motion: motion)
        inputContextHelper.updateLayout(motion: motion)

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
