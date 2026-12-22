import ChatModeTypes
import LoomAppKit; import FoundationUtils
import TelegramCore
import Postbox
import TelegramTheme
import TelegramUtils
import InputTextView
import InputDataUI
import LoomCore

extension ChatControllerView {
    func updateComposer(peerView: PeerView? = nil, dragging: Bool? = nil) {
        let channel = chatInteraction.peer as? TelegramChannel
        let community = channel?.linkedCommunityId.flatMap { peerView?.peers[$0] as? TelegramCommunity }
        guard let plan = screenLayout?.request("composer", [
            .bool(!showsInput), .bool(chatInteraction.presentation.isNotAccessible), .bool(channel?.isSupergroup == true),
            .bool(channel?.participationStatus == .left), .bool(community?.participationStatus == .member), dragging.map(Value.bool) ?? .null
        ]) else { return }
        inputView.isHidden = plan["hidden"]?.isTruthy == true
    }

    func syncHistoryInset(_ height: CGFloat) {
        guard let plan = screenLayout?.request("inputInset", [
            .bool(!showsInput), .double(height), .double(actionChipsHeight), LoomSkinHost.chatMetrics(for: "chat.screen"),
            .double(Double(chatInteraction.bottomInset.with { $0 }))
        ]), let bottom = plan["bottom"]?.asFiniteDouble else { return }
        _ = chatInteraction.bottomInset.swap(bottom)
        loomHistoryList.floatingAvatars.setBottomInset(bottom, animated: window != nil)
        guard plan["changed"]?.isTruthy == true, let item = history.item(stableId: ChatHistoryEntryId.bottom),
              let index = history.index(of: item) else { return }
        if item.view != nil || history.historyRowIsRealized(index) {
            history.noteHeightOfRowWithVerticalAnimation(index)
        } else {
            CATransaction.begin()
            history.noteHeightOfRow(index, false)
            CATransaction.commit()
        }
    }

    var actionChipsHeight: CGFloat {
        actionChipsLoom != nil ? chipsOverhang : 0
    }

    func setActionChips(_ chips: [ChatCustomActionChip]) {
        setActionChipsLoom(chips, context: chatInteraction.interactionContext)
    }

    public func inputChanged(height: CGFloat, animated: Bool) {
        let transition: ContainedViewLayoutTransition = animated && window != nil ? .animated(duration: panelDuration, curve: .easeOut) : .immediate
        updateInputLayout(height: height, transition: transition)
    }

    func updateInputLayout(height: CGFloat, transition: ContainedViewLayoutTransition) {
        if view.superview != nil {
            updateFrame(frame, transition: transition)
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
                current = InputSwapSuggestionsPanel(inputView: self.inputView.textView, anchorView: self.inputView.textFieldContainer, textContent: self.inputView.textView.scrollView.contentView, relativeView: view, window: chatInteraction.interactionContext.window, context: chatInteraction.interactionContext, highlightRect: { [weak self] range, whole in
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

    private func updateEmptyObstruction(transition: ContainedViewLayoutTransition) {
        guard let row = history.emptyItem, let item = row as? ChatHistoryEmptyPeerRow else { return }
        let top = actionChipsLoom?.top(in: view)
        let plan = screenLayout?.request("obstruction", [.double(Double(history.frame.maxY)), top.map { .double(Double($0)) } ?? .null])
        let obstruction = CGFloat(plan?["height"]?.asFiniteDouble ?? 0)
        guard item.bottomObstruction != obstruction else {
            return
        }
        item.bottomObstruction = obstruction
        if let key = loomHistoryList.list.drawnKey(for: row) { loomHistoryList.list.republishDrawn(keys: [key]) }
        history.updateEmptyLayout(transition: transition)
    }

    func mountComposer(_ screen: ChatScreenLoomLayout.Frames, transition: ContainedViewLayoutTransition) {
        let inputRect = screen.input
        inputView.updateFrame(screenHost.slots.frameInRoot(inputRect), transition: transition)

        if let view = inputContextHelper.accessoryView {
            let textContainer = inputView.textFieldContainer.convert(inputView.textFieldContainer.bounds, to: self.view)
            if let rect = screenLayout?.accessory(field: textContainer, height: view.frame.height, chips: false) {
                transition.updateFrame(view: view, frame: rect)
            }
        }

        history.scrollerInsets = NSEdgeInsets(bottom: screen.scrollInset)
        layoutActionChipsLoom(transition: transition)
        updateEmptyObstruction(transition: transition)

        layoutTranscriptionLoom(transition: transition)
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
