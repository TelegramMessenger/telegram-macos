import Cocoa
import HostedRows
import TGUIKit
import TelegramCore
import MessageUtils

extension ChatController {
    private func pageHistory(up: Bool) -> KeyHandlerResult {
        guard let window = self.window, !hasModals(window), !self.isTextFocusOutsideInput else { return .rejected }
        guard self.chatInteraction.presentation.effectiveInput.inputText.isEmpty else { return .invokeNext }
        self.genericView.history.scrollPage(up: up)
        return .invoked
    }

    func installWindowHandlers() {
        self.context.window.set(handler: { [weak self] event -> KeyHandlerResult in
            if let strongSelf = self, let window = strongSelf.window, !hasModals(window), !strongSelf.isTextFocusOutsideInput, !event.modifierFlags.contains(.command) {
                let result:KeyHandlerResult = strongSelf.chatInteraction.presentation.effectiveInput.inputText.isEmpty && strongSelf.chatInteraction.presentation.state == .normal ? .invoked : .rejected

                if result == .invoked {
                    let setup = strongSelf.findAndSetEditableMessage()
                    if !setup {
                        strongSelf.genericView.history.scrollUp()
                        return .invoked
                    }
                } else {
                    if strongSelf.chatInteraction.presentation.effectiveInput.inputText.isEmpty {
                        strongSelf.genericView.history.scrollUp()
                        return .invoked
                    }
                }

                return result
            }
            return .rejected
        }, with: self, for: .UpArrow, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let strongSelf = self, let window = strongSelf.window, !hasModals(window), !strongSelf.isTextFocusOutsideInput {
                let result:KeyHandlerResult = strongSelf.chatInteraction.presentation.effectiveInput.inputText.isEmpty ? .invoked : .invokeNext
                
                
                if result == .invoked {
                    strongSelf.genericView.history.scrollDown()
                }
                
                return result
            }
            return .rejected
        }, with: self, for: .DownArrow, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.pageHistory(up: true) ?? .rejected
        }, with: self, for: .PageUp, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.pageHistory(up: false) ?? .rejected
        }, with: self, for: .PageDown, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let `self` = self, let window = self.window, !hasModals(window), !self.isTextFocusOutsideInput, self.chatInteraction.presentation.interfaceState.editState == nil, self.chatInteraction.presentation.interfaceState.inputState.inputText.isEmpty {
                var currentReplyId = self.chatInteraction.presentation.interfaceState.replyMessage
                self.genericView.history.enumerateItems(with: { item in
                    if let item = item as? ChatHistoryMessageRow, let message = item.message {
                        if canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatLocation, mode: self.chatInteraction.mode), currentReplyId == nil || (message.id < currentReplyId!.id) {
                            currentReplyId = message
                            self.genericView.loomHistoryList?.list.promote(item, reason: .focus)
                            self.genericView.history.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), inset: NSEdgeInsetsZero, timingFunction: .linear)
                            return false
                        }
                    }
                    return true
                })
                
                let result:KeyHandlerResult = currentReplyId != nil ? .invoked : .rejected
                let subject: EngineMessageReplySubject?
                if let currentReplyId = currentReplyId {
                    subject = .init(messageId: currentReplyId.id, quote: nil, innerSubject: nil)
                } else {
                    subject = nil
                }
                self.chatInteraction.setupReplyMessage(currentReplyId, subject)
                
                return result
            }
            return .rejected
        }, with: self, for: .UpArrow, priority: .low, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            if let `self` = self, let window = self.window, !hasModals(window), !self.isTextFocusOutsideInput, self.chatInteraction.presentation.interfaceState.editState == nil, self.chatInteraction.presentation.interfaceState.inputState.inputText.isEmpty {
                var currentReplyId = self.chatInteraction.presentation.interfaceState.replyMessage
                self.genericView.history.enumerateItems(reversed: true, with: { item in
                    if let item = item as? ChatHistoryMessageRow, let message = item.message {
                        if canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatLocation, mode: self.chatInteraction.mode), currentReplyId != nil && (message.id > currentReplyId!.id) {
                            currentReplyId = message
                            self.genericView.loomHistoryList?.list.promote(item, reason: .focus)
                            self.genericView.history.scroll(to: .center(id: item.stableId, innerId: nil, animated: true, focus: .init(focus: true), inset: 0), inset: NSEdgeInsetsZero, timingFunction: .linear)
                            return false
                        }
                    }
                    return true
                })
                
                let result:KeyHandlerResult = currentReplyId != nil ? .invoked : .rejected
                let subject: EngineMessageReplySubject?
                if let currentReplyId = currentReplyId {
                    subject = .init(messageId: currentReplyId.id, quote: nil, innerSubject: nil)
                } else {
                    subject = nil
                }
                self.chatInteraction.setupReplyMessage(currentReplyId, subject)
                
                return result
            }
            return .rejected
        }, with: self, for: .DownArrow, priority: .low, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self, let window = self.window, !hasModals(window), !self.isTextFocusOutsideInput else {return .rejected}
            
            if let selectionState = self.chatInteraction.presentation.selectionState, !selectionState.selectedIds.isEmpty {
                self.chatInteraction.deleteSelectedMessages()
                return .invoked
            }
            
            return .rejected
        }, with: self, for: .Delete, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self, !self.isTextFocusOutsideInput else {return .rejected}
            
            if let selectionState = self.chatInteraction.presentation.selectionState, !selectionState.selectedIds.isEmpty {
                self.chatInteraction.deleteSelectedMessages()
                return .invoked
            }
            
            return .rejected
        }, with: self, for: .ForwardDelete, priority: .low)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let strongSelf = self else {
                return .rejected
            }
            if hasModals() {
                return .rejected
            }
            let inputView = strongSelf.genericView.inputView.textView.inputView
            if strongSelf.context.window.firstResponder != inputView {
                _ = strongSelf.context.window.makeFirstResponder(inputView)
                return .invoked
            }
            return .rejected
        }, with: self, for: .Tab, priority: .high)

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            guard let `self` = self, self.mode != .scheduled, self.searchAvailable else {return .rejected}
            if !self.chatInteraction.presentation.searchMode.inSearch {
                self.chatInteraction.update({$0.updatedSearchMode(.init(inSearch: true))})
            } else {
                self.genericView.applySearchResponder()
            }
            return .invoked
        }, with: self, for: .F, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.chatInteraction.attachFile(true)
            return .invoked
        }, with: self, for: .O, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeBold()
            return .invoked
        }, with: self, for: .B, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeUnderline()
            return .invoked
        }, with: self, for: .U, priority: .high, modifierFlags: [.shift, .command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeQuote()
            return .invoked
        }, with: self, for: .I, priority: .high, modifierFlags: [.shift, .command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeSpoiler()
            return .invoked
        }, with: self, for: .P, priority: .medium, modifierFlags: [.shift, .command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeStrikethrough()
            return .invoked
        }, with: self, for: .X, priority: .medium, modifierFlags: [.shift, .command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.removeAllAttributes()
            return .invoked
        }, with: self, for: .Backslash, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeUrl()
            return .invoked
        }, with: self, for: .U, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeItalic()
            return .invoked
        }, with: self, for: .I, priority: .medium, modifierFlags: [.command])

        self.context.window.set(handler: { [weak self] event -> KeyHandlerResult in
            guard !event.isARepeat else { return .invoked }
            return self?.startRecordingShortcut() ?? .rejected
        }, with: self, for: .R, priority: .medium, modifierFlags: [.command])

        if let window = self.window, window !== self.context.window {
            window.set(handler: { [weak self] event -> KeyHandlerResult in
                guard !event.isARepeat else { return .invoked }
                return self?.startRecordingShortcut() ?? .rejected
            }, with: self, for: .R, priority: .medium, modifierFlags: [.command])
        }

        self.context.window.set(handler: { [weak self] _ -> KeyHandlerResult in
            self?.genericView.inputView.makeMonospace()
            return .invoked
        }, with: self, for: .K, priority: .medium, modifierFlags: [.command, .shift])

        self.context.window.set(mouseHandler: { [weak self] _ in
            self?.readMetricsManager?.recordUserActivity()
            return .rejected
        }, with: self, for: .mouseMoved, priority: .low)

        self.context.window.add(swipe: { [weak self] direction, _ -> SwipeHandlerResult in
            guard let `self` = self, let window = self.window, self.chatInteraction.presentation.canReplyInRestrictedMode else {return .failed}
            let swipeState: SwipeState?
            switch direction {
            case .left:
               return .failed
            case let .right(_state):
                swipeState = _state
            case .none:
                swipeState = nil
            }
            
            guard let state = swipeState else {return .failed}
            

            
            switch state {
            case .start:
                let mouseInWindow = window.mouseLocationOutsideOfEventStream
                if let hit = window.contentView?.hitTest(window.contentView!.convert(mouseInWindow, from: nil)),
                   hit.enclosingHorizontalScrollConsumer(atWindowPoint: mouseInWindow) != nil {
                    return .failed
                }
                let hitItem: HostedRowItem?
                if let loomList = self.genericView.loomHistoryList?.list {
                    hitItem = loomList.item(atWindowPoint: mouseInWindow)
                } else {
                    let row = self.genericView.history.row(atWindowPoint: mouseInWindow)
                    hitItem = row != -1 ? self.genericView.history.item(at: row) : nil
                }
                if hitItem != nil {
                    guard let item = hitItem as? ChatHistoryMessageRow,
                          !(item is ChatHistoryServiceRow) else {
                        return .failed
                    }
                    if !item.isSharable {
                        if let message = item.message, !canReplyMessage(message, peerId: self.chatInteraction.peerId, chatLocation: self.chatInteraction.chatLocation, mode: self.chatInteraction.mode) {
                            return .failed
                        }
                    }
                    self.genericView.loomHistoryList?.list.promote(item, reason: .swipe)
                    (self.genericView.loomHistoryList?.list.revealView(for: item) ?? item.view as? ChatSwipeReveal)?.initRevealState()
                    return .success(ChatRevealItemController(item: item))
                } else {
                    return .failed
                }
                
            case let .swiping(_delta, controller):
                let controller = controller as! ChatRevealItemController
                
                guard let view = self.genericView.loomHistoryList?.list.revealView(for: controller.item) ?? controller.item.view as? ChatSwipeReveal else {return .nothing}
                
                var delta:CGFloat
                switch direction {
                case .left:
                    delta = _delta//max(0, _delta)
                case .right:
                    delta = -_delta//min(-_delta, 0)
                default:
                    delta = _delta
                }
                
                let newDelta = min(min(300, view.width) * log2(abs(delta) + 1) * log2(min(300, view.width)) / 100.0, abs(delta))
                
                if delta < 0 {
                    delta = -newDelta
                } else {
                    delta = newDelta
                }

                
                self.moveSwipeReveal(view, delta: delta)
//                self.reactionManager?.clearAndTempLock()
//                self.reactionManager?.update()
            case let .success(_, controller), let .failed(_, controller):
                let controller = controller as! ChatRevealItemController
                guard let view = self.genericView.loomHistoryList?.list.revealView(for: controller.item) ?? controller.item.view as? ChatSwipeReveal else { return .nothing }
                
                self.endSwipeReveal(view, item: controller.item, direction: direction)

             //   self.reactionManager?.update(transition: .animated(duration: 0.2, curve: .easeOut))

            }
            
            
            //  return .success()
            
            return .nothing
        }, with: self.genericView.history.view, identifier: "chat-reply-swipe")
    }
}
