import Foundation
import InstantPageRendering
import PlatformServices
import SwiftSignalKit
import ChatHistoryModel
import Postbox
import TelegramContext
import TelegramUtils
import InputDataUI
import LoomCore
import FeatureNavigation

extension ChatController {
    func installMessageBlocksActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.toggleQuote = { [weak self] index in
            self?.mutateState { $0.quoteRevealed.formSymmetricDifference([index]) }
        }

        chatInteraction.spoilerRevealed = { [weak self] messageId in
            self?.mutateState { $0.spoilersRevealed.insert(messageId) }
        }

        chatInteraction.toggleDetails = { [weak self] index in
            self?.mutateState { $0.detailsExpanded.formSymmetricDifference([index]) }
        }

        chatInteraction.interactionEnqueueCodeSyntax = { [weak self] key, theme in
            assert(Thread.isMainThread)
            guard let self else {
                return
            }
            var cached = false
            self.mutateState { cached = $0.codeSyntaxes.touch(key) }
            guard !cached, self.codeSyntaxHighlightDisposables[key] == nil else {
                return
            }
            let obsolete = self.codeSyntaxHighlightDisposables.keys.filter { $0.messageId == key.messageId && $0.range == key.range }
            for previous in obsolete {
                self.codeSyntaxHighlightDisposables.removeValue(forKey: previous)?.dispose()
            }
            let signal: Signal<CodeSyntaxResult, NoError> = Signal { subscriber in
                CodeSyntax.syntax(code: key.code, language: key.language, theme: theme) { highlighted in
                    subscriber.putNext(.init(highlight: highlighted))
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
            let point = context.window.pointerLocation
            guard let view = context.window.host(at: point), let event = Platform.current.input.currentEvent else {
                return
            }
            let signal = context.engine.peers.resolvePeerByPhone(phone: phoneNumber) |> deliverOnMainQueue
            _ = signal.startStandalone(next: { [weak self, weak view] peer in
                guard let view else {
                    return
                }
                let found = peer?._asPeer()
                let menu = Self.menuPeer(found, context: context)
                LoomMenuHost.show("chat.phone.menu", bundle: .module, data: ["peer": menu.value], event: event, for: view, account: context, options: menu.options) { [weak self] id in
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
            guard #available(macOS 10.15, *), let event = Platform.current.input.currentEvent, let window = event.hostWindow, let view = window.host(at: window.pointerLocation) else { return }
            self?.run(.walletAddress, (ChatHistoryUIHooks.walletHooks.resolveTonAddress(context, address)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak view] resolved in
                guard let view, let resolved else { return }
                let owner = resolved.owner?._asPeer()
                let menu = Self.menuPeer(owner, context: context)
                let data: [String: Value] = [
                    "walletAvailable": .bool(resolved.send != nil && context.appConfiguration.isWalletAvailable),
                    "owner": menu.value,
                ]
                LoomMenuHost.show("chat.ton.menu", bundle: .module, data: data, event: event, for: view, account: context, options: menu.options) { [weak self] id in
                    switch id {
                    case "send":
                        resolved.send?()
                    case "copy":
                        Platform.current.pasteboard.copy(address)
                        LoomAppUI.toast(L.chat.controllerAddressCopied, for: context.window)
                    case "explorer":
                        let base = context.appConfiguration.getStringValue("ton_blockchain_explorer_url", orElse: "https://tonscan.org")
                        guard let page = address.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) else { return }
                        LinkHooks.openExternalLink(base + (base.hasSuffix("/") ? "" : "/") + page, false)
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

    private static func menuPeer(_ peer: Peer?, context: any AccountContextProtocol) -> (value: Value, options: LoomMenuHost.Options) {
        var options = LoomMenuHost.Options()
        guard let peer else { return (.null, options) }
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        avatars.update([peer])
        options.images = avatars
        let value = Value.record(["title": .string(peer.displayTitle), "image": .string(LoomPeerAvatars.name(peer.id))])
        return (value, options)
    }
}
