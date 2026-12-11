import TGUIKit
import SwiftSignalKit
import ChatHistoryModel
import LocalAnimations

extension ChatController {
    func installMessageBlocksActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.toggleQuote = { [weak self] index in
            self?.updateState { current in
                var current = current
                if current.quoteRevealed.contains(index) {
                    current.quoteRevealed.remove(index)
                } else {
                    current.quoteRevealed.insert(index)
                }
                return current
            }
        }

        chatInteraction.toggleDetails = { [weak self] index in
            self?.updateState { current in
                var current = current
                if current.detailsExpanded.contains(index) {
                    current.detailsExpanded.remove(index)
                } else {
                    current.detailsExpanded.insert(index)
                }
                return current
            }
        }

        chatInteraction.interactionEnqueueCodeSyntax = { [weak self] messageId, range, code, language, theme in
            assertOnMainThread()
            guard let self else {
                return
            }
            let key = ChatUIHooks.shared.makeCodeSyntaxKey(messageId, range, language, code, theme)
            var cached = false
            _ = self.uiState.modify { current in
                var current = current
                cached = current.codeSyntaxes.touch(key)
                return current
            }
            guard !cached, self.codeSyntaxHighlightDisposables[key] == nil else {
                return
            }
            let obsolete = self.codeSyntaxHighlightDisposables.keys.filter { $0.messageId == messageId && $0.range == range }
            for previous in obsolete {
                self.codeSyntaxHighlightDisposables.removeValue(forKey: previous)?.dispose()
            }
            let signal: Signal<CodeSyntaxResult, NoError> = Signal { subscriber in
                ChatUIHooks.shared.highlightCodeSyntax(code, language, theme) { highlighted in
                    subscriber.putNext(.init(resut: highlighted))
                    subscriber.putCompletion()
                }
                return EmptyDisposable
            }
            |> runOn(.concurrentBackgroundQueue())
            |> deliverOnMainQueue

            self.codeSyntaxHighlightDisposables[key] = signal.startStrict(next: { [weak self] result in
                guard let self, let disposable = self.codeSyntaxHighlightDisposables.removeValue(forKey: key) else {
                    return
                }
                disposable.dispose()
                guard result.resut != nil else {
                    return
                }
                self.updateState { current in
                    var current = current
                    current.codeSyntaxes.insert(result, for: key)
                    return current
                }
            })
        }

        chatInteraction.openPhoneNumberContextMenu = { [weak self] phoneNumber in
            let point = context.window.mouseLocationOutsideOfEventStream
            let view = context.window.contentView?.hitTest(point)
            
            if let view, let event = Control.currentInteractionEvent {
                
                let signal = context.engine.peers.resolvePeerByPhone(phone: phoneNumber) |> deliverOnMainQueue
                
                _ = signal.startStandalone(next: { [weak view] peer in
                    
                    if let view = view {
                        let menu = ContextMenu()
                        
                        menu.addItem(ContextMenuItem(L.context.copyToClipboard, handler: {
                            copyToClipboard(phoneNumber)
                            showModalText(for: context.window, text: L.share.linkCopied)
                        }, itemImage: MenuAnimation.menu_copy.value))
                        
                        menu.addItem(ContextSeparatorItem())

                        let item: ContextMenuItem
                        if let peer {
                            item = ReactionPeerMenu(title: peer._asPeer().displayTitle, handler: { [weak self] in
                                self?.chatInteraction.openInfo(peer.id, true, nil, nil)
                            }, peer: peer._asPeer(), context: context, reaction: nil, message: nil)
                        } else {
                            item = ContextMenuItem(L.chat.contextPhoneNotTelegram)
                            item.isEnabled = false
                        }
                        menu.addItem(item)
                        
                        AppMenu.show(menu: menu, event: event, for: view)
                    }
                })
                
                
            }
        }

        chatInteraction.openTonAddressContextMenu = { [weak self] address in
            guard #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(context) else {
                return
            }
            guard let event = Control.currentInteractionEvent, let window = event.window, let view = window.contentView?.hitTest(window.mouseLocationOutsideOfEventStream) else {
                return
            }
            self?.tonAddressMenuDisposable.set((ChatHistoryUIHooks.shared.walletHooks.resolveTonAddress(context, walletContext, address)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak view] resolved in
                guard let view, let resolved else {
                    return
                }
                let menu = ContextMenu()
                if context.appConfiguration.getBoolValue("wallet_available", orElse: false) {
                    menu.addItem(ContextMenuItem(L.chat.controllerSendMoney, handler: resolved.send, itemImage: MenuAnimation.menu_gram.value))
                }
                menu.addItem(ContextMenuItem(L.chat.controllerCopyAddress, handler: {
                    copyToClipboard(address)
                    showModalText(for: context.window, text: L.chat.controllerAddressCopied)
                }, itemImage: MenuAnimation.menu_copy.value))
                menu.addItem(ContextMenuItem(L.chat.controllerViewInExplorer, handler: resolved.openExplorer, itemImage: MenuAnimation.menu_search.value))
                if let owner = resolved.owner {
                    menu.addItem(ContextSeparatorItem())
                    menu.addItem(ReactionPeerMenu(title: owner._asPeer().displayTitle, handler: { [weak self] in
                        self?.chatInteraction.openInfo(owner.id, false, nil, nil)
                    }, peer: owner._asPeer(), context: context, reaction: nil, message: nil))
                }
                AppMenu.show(menu: menu, event: event, for: view)
            }))
        }
    }
}
