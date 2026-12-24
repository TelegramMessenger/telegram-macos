import PlatformServices
import Foundation
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramUtils
import Postbox
import InputDataUI; import FeatureNavigation

final class BrowserEmojiPermissionAction {
    private enum Phase {
        case permissions, prompt, saving, granting, finished
    }

    private final class Request: BrowserPageRequest<Phase> {
        private let context: any AccountContextProtocol
        private let bot: Peer
        private let completion: (String) -> Void
        private let finished: (Request) -> Void

        init(context: any AccountContextProtocol, bot: Peer, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (String) -> Void, finished: @escaping (Request) -> Void) {
            self.context = context; self.bot = bot; self.completion = completion; self.finished = finished
            super.init(window: window, canPresent: canPresent, phase: .permissions, terminalPhase: .finished)
        }

        override func requestDidFinish() { finished(self) }

        private func finish(_ status: String, newlyAllowed: Bool = false, openPremium: Bool = false) {
            finish { window in
                if newlyAllowed {
                    LoomAppUI.toast(L.webapp.emojiStatusAllowed(bot.displayTitle), for: window)
                } else if openPremium {
                    AppActions.perform(.featureShowPremiumBoarding, context, (window, nil, false, nil, nil))
                }
                guard !cancelled, canPresent() else { return }
                completion(status)
            }
        }

        func start() {
            let botId = bot.id, accountId = context.account.peerId, accountPeer = context.myPeer
            startStep(.permissions, signal: {
                self.context.account.postbox.transaction { transaction -> (Bool, Peer?) in
                    let allowed = (transaction.getPeerCachedData(peerId: botId) as? CachedUserData)?.flags.contains(.botCanManageEmojiStatus) == true
                    return (allowed, transaction.getPeer(accountId) ?? accountPeer)
                } |> take(1) |> deliverOnMainQueue
            }, next: { [weak self] allowed, accountPeer in
                guard let self else { return }
                if allowed {
                    self.finish("allowed")
                } else if let accountPeer {
                    self.askPermission(accountPeer: accountPeer)
                } else {
                    self.finish("cancelled")
                }
            }, empty: { [weak self] in self?.finish("cancelled") })
        }

        private func askPermission(accountPeer: Peer) {
            guard isCurrent(.permissions), let window else { return }
            phase = .prompt
            guard let environment = (context as? LoomUIContextProviding)?.loomUI,
                  let controller = LoomScreens.modal("webapp.emojistatus_permission", environment: environment, account: context, state: ["data": .record([
                      "ready": true, "bot": .string(bot.displayTitle), "name": .string(accountPeer.displayTitle), "avatar": .string(LoomPeerAvatars.name(accountPeer.id))
                  ])], native: ["avatarPeers": [accountPeer]], onResult: { [weak self] value in
                      if value == .string("allow") { self?.choose(true) }
                      else if value == .string("decline") { self?.choose(false) }
                  }, onClose: { [weak self] in
                      Queue.mainQueue().justDispatch { [weak self] in
                          guard let self, self.isCurrent(.prompt) else { return }
                          self.finish("cancelled")
                      }
                  }) else {
                finish("cancelled")
                return
            }
            LoomScreens.present(controller, for: window, style: .alert)
            if phase == .prompt && !cancelled {
                dismissPrompt = { [weak controller] in controller?.close() }
            } else {
                controller.close()
            }
        }

        private func choose(_ allowed: Bool) {
            guard isCurrent(.prompt) else { return }
            if allowed && !context.isPremium {
                finish("cancelled", openPremium: true)
                return
            }
            startStep(.saving, signal: {
                updateWebAppPermissionsStateInteractively(context: self.context, peerId: self.bot.id) { current in
                    WebAppPermissionsState(location: current?.location, emojiStatus: .init(isRequested: true))
                } |> deliverOnMainQueue
            }, completed: { [weak self] in
                guard let self else { return }
                if allowed { self.grant() } else { self.finish("cancelled") }
            })
        }

        private func grant() {
            startStep(.granting, signal: {
                self.context.engine.peers.toggleBotEmojiStatusAccess(peerId: self.bot.id, enabled: true) |> deliverOnMainQueue
            }, error: { [weak self] _ in self?.finish("cancelled") }, completed: { [weak self] in self?.finish("allowed", newlyAllowed: true) })
        }
    }

    private var request: Request?

    func open(context: any AccountContextProtocol, bot: Peer, window: PlatformWindow, canPresent: @escaping () -> Bool, completion: @escaping (String) -> Void) {
        BrowserPageRequestSlot.begin(self, at: \.request, canPresent: canPresent) { finished in
            Request(context: context, bot: bot, window: window, canPresent: canPresent, completion: completion, finished: finished)
        }?.start()
    }

    func reset() { BrowserPageRequestSlot.remove(&request)?.cancel() }
    deinit { request?.cancel() }
}
