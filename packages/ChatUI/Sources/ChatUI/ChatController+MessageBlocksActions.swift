import Foundation
import InstantPageRendering
import LoomAppKit
import SwiftSignalKit
import ChatHistoryModel
import Postbox
import TelegramContext
import InputDataUI
import LoomCore
import FeatureNavigation

extension ChatController {
    func installMessageBlocksActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.toggleQuote = { [weak self] index in
            self?.mutateState { current in
                current.quoteRevealed.formSymmetricDifference([index])
            }
        }

        chatInteraction.toggleDetails = { [weak self] index in
            self?.mutateState { current in
                current.detailsExpanded.formSymmetricDifference([index])
            }
        }

        chatInteraction.interactionEnqueueCodeSyntax = { [weak self] key, theme in
            assert(Thread.isMainThread)
            guard let self else {
                return
            }
            var cached = false
            _ = self.uiState.modify { current in
                var current = current
                cached = current.codeSyntaxes.touch(key)
                return current
            }
            guard !cached, self.codeSyntaxHighlightDisposables[key] == nil else {
                return
            }
            let obsolete = self.codeSyntaxHighlightDisposables.keys.filter { $0.messageId == key.messageId && $0.range == key.range }
            for previous in obsolete {
                self.codeSyntaxHighlightDisposables.removeValue(forKey: previous)?.dispose()
            }
            let signal: Signal<CodeSyntaxResult, NoError> = Signal { subscriber in
                CodeSyntax.syntax(code: key.code, language: key.language, theme: theme) { highlighted in
                    subscriber.putNext(.init(highlight: highlighted.map { ($0.string, $0.spans.map { ($0.range, $0.color.argb) }) }))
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
                guard result.highlight != nil else {
                    return
                }
                self.mutateState { current in
                    current.codeSyntaxes.insert(result, for: key)
                }
            })
        }

        chatInteraction.openPhoneNumberContextMenu = { [weak self] phoneNumber in
            let point = context.window.mouseLocationOutsideOfEventStream
            guard let view = context.window.contentView?.hitTest(point), let event = Platform.current.input.nativeEvent else {
                return
            }
            let signal = context.engine.peers.resolvePeerByPhone(phone: phoneNumber) |> deliverOnMainQueue
            _ = signal.startStandalone(next: { [weak self, weak view] peer in
                guard let view else {
                    return
                }
                let found = peer?._asPeer()
                LoomMenuHost.show("chat.phone.menu", bundle: .module, data: ["peer": ChatController.menuPeer(found)], event: event, for: view, account: context, options: ChatController.menuPeerOptions(found, context: context)) { [weak self] id in
                    switch id {
                    case "copy":
                        Platform.current.pasteboard.copy(phoneNumber)
                        LoomAppUI.toast(L.share.linkCopied, for: context.window)
                    case "peer":
                        if let found {
                            self?.chatInteraction.openInfo(found.id, true, nil, nil)
                        }
                    default:
                        break
                    }
                }
            })
        }

        chatInteraction.openTonAddressContextMenu = { [weak self] address in
            guard #available(macOS 10.15, *), let walletContext = ChatHistoryUIHooks.shared.walletHooks.walletContext(context) else {
                return
            }
            guard let event = Platform.current.input.nativeEvent, let window = event.window, let view = window.contentView?.hitTest(window.mouseLocationOutsideOfEventStream) else {
                return
            }
            self?.tonAddressMenuDisposable.set((ChatHistoryUIHooks.shared.walletHooks.resolveTonAddress(context, walletContext, address)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak view] resolved in
                guard let view, let resolved else {
                    return
                }
                let owner = resolved.owner?._asPeer()
                let data: [String: Value] = [
                    "walletAvailable": .bool(context.appConfiguration.getBoolValue("wallet_available", orElse: false)),
                    "owner": ChatController.menuPeer(owner),
                ]
                LoomMenuHost.show("chat.ton.menu", bundle: .module, data: data, event: event, for: view, account: context, options: ChatController.menuPeerOptions(owner, context: context)) { [weak self] id in
                    switch id {
                    case "send":
                        resolved.send()
                    case "copy":
                        Platform.current.pasteboard.copy(address)
                        LoomAppUI.toast(L.chat.controllerAddressCopied, for: context.window)
                    case "explorer":
                        resolved.openExplorer()
                    case "owner":
                        if let owner {
                            self?.chatInteraction.openInfo(owner.id, false, nil, nil)
                        }
                    default:
                        break
                    }
                }
            }))
        }
    }

    static func menuPeer(_ peer: Peer?) -> Value {
        guard let peer else {
            return .null
        }
        return .record(["title": .string(peer.displayTitle), "image": .string(FeaturePeerAvatars.name(peer.id))])
    }

    static func menuPeerOptions(_ peer: Peer?, context: any AccountContextProtocol) -> LoomMenuHost.Options {
        var options = LoomMenuHost.Options()
        guard let peer else {
            return options
        }
        let avatars = FeaturePeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update([peer])
        options.images = avatars
        return options
    }
}
