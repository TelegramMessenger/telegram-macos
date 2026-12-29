import Foundation
import InstantPageRendering
import PlatformServices
import SwiftSignalKit
import ChatHistoryModel
import TelegramCore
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
            guard let view = context.window.host(at: context.window.pointerLocation), let event = Platform.current.input.currentEvent else { return }
            let (avatars, options) = Self.menuAvatars(context) { [weak self] in self?.cancel(.phoneNumber) }
            let show: (EnginePeer?, Bool) -> Void = { [weak self, weak view] found, loading in
                guard let view else { return }
                let data: [String: Value] = ["peer": Self.menuPeer(found, avatars), "loading": .bool(loading)]
                LoomMenuHost.show("chat.phone.menu", bundle: .module, data: data, event: event, for: view, account: context, options: options) { [weak self] id in
                    if id == "copy" {
                        Platform.current.pasteboard.copy(phoneNumber)
                        LoomAppUI.toast(L.share.linkCopied, for: context.window)
                    } else if id == "peer", let found {
                        self?.chatInteraction.openInfo(found.id, true, nil, nil)
                    }
                }
            }
            show(nil, true)
            self?.run(.phoneNumber, (context.engine.peers.resolvePeerByPhone(phone: phoneNumber) |> deliverOnMainQueue).start(next: { show($0, false) }))
        }

        chatInteraction.openTonAddressContextMenu = { [weak self] address in
            guard #available(macOS 10.15, *), let event = Platform.current.input.currentEvent, let window = event.hostWindow, let view = window.host(at: window.pointerLocation) else { return }
            self?.run(.walletAddress, (ChatHistoryUIHooks.walletHooks.resolveTonAddress(context, address)
            |> take(1)
            |> deliverOnMainQueue).start(next: { [weak self, weak view] resolved in
                guard let view, let resolved else { return }
                let owner = resolved.owner
                let (avatars, options) = Self.menuAvatars(context)
                let data: [String: Value] = [
                    "walletAvailable": .bool(resolved.send != nil && context.appConfiguration.isWalletAvailable),
                    "owner": Self.menuPeer(owner, avatars),
                ]
                LoomMenuHost.show("chat.ton.menu", bundle: .module, data: data, event: event, for: view, account: context, options: options) { [weak self] id in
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

    private static func menuAvatars(_ context: any AccountContextProtocol, onClose: (() -> Void)? = nil) -> (any LoomPeerAvatarSource, LoomMenuHost.Options) {
        let avatars = LoomPeerAvatars.make(account: context.account, fallback: (context as? LoomUIContextProviding)?.loomImages)
        var options = LoomMenuHost.Options()
        options.images = avatars
        options.onClose = onClose
        return (avatars, options)
    }

    private static func menuPeer(_ peer: EnginePeer?, _ avatars: any LoomPeerAvatarSource) -> Value {
        guard let peer = peer?._asPeer() else { return .null }
        avatars.update([peer])
        return .record(["title": .string(peer.displayTitle), "image": .string(LoomPeerAvatars.name(peer.id))])
    }
}
