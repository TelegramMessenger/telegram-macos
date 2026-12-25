import Foundation; import ChatModeTypes; import TelegramUtils
import SwiftSignalKit
import InAppSettings
import InputDataUI
import PlatformServices

extension ChatController {
    func startAppearanceSubscriptions() {
        let context = self.context
        let peerId = self.chatLocation.peerId

        if !context.window.hasEditableTextResponder {
            self.genericView.inputView.makeFirstResponder()
        }

        if let window = window {
            selectTextController.initializeHandlers(for: window, chatInteraction:chatInteraction)
        }
        _ = context.window.makeFirstResponder(genericView.inputView.textView.responder)

        let subscriptions = DisposableSet()
        run(.appearance, subscriptions)
        if mode.customChatContents == nil {
            let location = chatLocation
            let events = context.account.pendingMessageManager.deliveredMessageEvents(peerId: peerId)
            var lastSound: TimeInterval?
            subscriptions.add((events |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { pending in
                guard FastSettings.inAppSounds, pending.contains(where: { !$0.isSilent && !$0.isPendingProcessing }) else { return }
                let now = PlatformClock.now
                if let lastSound, now - lastSound < 0.5 { return }
                lastSound = now
                playSoundEffect(.sent)
            }))
            subscriptions.add((events |> deliverOnMainQueue).start(next: { [weak self] pending in
                guard let first = pending.first(where: \.isPendingProcessing) else { return }
                if let navigation = self?.navigationController { LoomScreens.open("chat.screen", context: context, native: ["location": location, "mode": ChatMode.scheduled, "focus": ChatFocusTarget(messageId: first.id) as Any], presentation: .push, navigation: navigation) }
            }))
        }

        let suggestions = context.engine.notices.getPeerSpecificServerProvidedSuggestions(peerId: peerId) |> deliverOnMainQueue
        subscriptions.add(suggestions.start(next: { suggestions in
            for suggestion in suggestions {
                switch suggestion {
                case .convertToGigagroup:
                    LoomAppUI.ask(L.broadcastGroups.limitAlertText(Formatter.withSeparator.string(from: NSNumber(value: context.limitConfiguration.maxSupergroupMemberCount))!), title: L.broadcastGroups.limitAlertTitle, ok: L.broadcastGroups.limitAlertLearnMore, for: context.window) { answer in
                        if answer.ok {
                            LoomScreens.open("gigagroup.landing", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .modal)
                        } else {
                            LoomAppUI.toast(L.broadcastGroups.limitAlertSettingsTip, for: context.window)
                        }
                    }

                    _ = context.engine.notices.dismissPeerSpecificServerProvidedSuggestion(peerId: peerId, suggestion: suggestion).startStandalone()
                }
            }
        }))
    }
}
