import Cocoa
import TGUIKit
import SwiftSignalKit
import InAppSettings
import AlertsUI
import InputDataUI

extension ChatController {
    func startAppearanceSubscriptions() {
        let context = self.context
        let peerId = self.chatLocation.peerId

        if !(context.window.firstResponder is NSTextView) {
            self.genericView.inputView.makeFirstResponder()
        }

        if let window = window {
            selectTextController.initializeHandlers(for: window, chatInteraction:chatInteraction)
        }
       // if !context.isInGlobalSearch {
            _ = context.window.makeFirstResponder(genericView.inputView.textView.inputView)
       // }

        var beginPendingTime:CFAbsoluteTime?

        let watchesDeliveries: Bool

        if case .customChatContents = self.mode {
            watchesDeliveries = false
        } else {
            watchesDeliveries = true
        }

       if watchesDeliveries {
       self.sentMessageEventsDisposable.set((context.account.pendingMessageManager.deliveredMessageEvents(peerId: self.chatLocation.peerId) |> deliverOn(Queue.concurrentDefaultQueue())).start(next: { pending in
           
           for result in pending {
               if FastSettings.inAppSounds, !result.isSilent, !result.isPendingProcessing {
                   if let beginPendingTime = beginPendingTime {
                       if CFAbsoluteTimeGetCurrent() - beginPendingTime < 0.5 {
                           return
                       }
                   }
                   beginPendingTime = CFAbsoluteTimeGetCurrent()
                   playSoundEffect(.sent)
               }
               
           }
          
       }))

        let proccessingEvents = context.account.pendingMessageManager.deliveredMessageEvents(peerId: self.chatLocation.peerId)

        |> deliverOnMainQueue

        |> map { $0.filter(\.isPendingProcessing) }

        let chatLocation = self.chatLocation

        proccessingMessageEventsDisposable.set(proccessingEvents.start(next: { [weak self] proccessing in
            if let first = proccessing.first {
                self?.navigationController?.push(ChatScheduleController(context: context, chatLocation: chatLocation, focusTarget: .init(messageId: first.id)))
            }
        }))
       }

        let suggestions = context.engine.notices.getPeerSpecificServerProvidedSuggestions(peerId: self.chatLocation.peerId) |> deliverOnMainQueue

        suggestionsDisposable.set(suggestions.start(next: { suggestions in
            for suggestion in suggestions {
                switch suggestion {
                case .convertToGigagroup:
                    verifyAlert_button(for: context.window, header: L.broadcastGroups.limitAlertTitle, information: L.broadcastGroups.limitAlertText(Formatter.withSeparator.string(from: NSNumber(value: context.limitConfiguration.maxSupergroupMemberCount))!), ok: L.broadcastGroups.limitAlertLearnMore, successHandler: { _ in
                        LoomScreens.open("gigagroup.landing", context: context, state: ["peerId": .int(Int(peerId.toInt64()))], presentation: .modal)
                    }, cancelHandler: {
                        showModalText(for: context.window, text: L.broadcastGroups.limitAlertSettingsTip)
                    })
                    _ = context.engine.notices.dismissPeerSpecificServerProvidedSuggestion(peerId: peerId, suggestion: suggestion).startStandalone()
                }
            }
        }))
    }
}
