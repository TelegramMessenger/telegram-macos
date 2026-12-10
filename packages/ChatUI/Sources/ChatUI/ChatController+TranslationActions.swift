import FeatureNavigation
import TGUIKit
import InAppSettings
import TelegramContext
import AppAnalytics

extension ChatController {
    func installTranslationActions() {
        let context = self.context
        let chatInteraction = self.chatInteraction
        chatInteraction.translateTo = { [weak self] toLang in
            self?.liveTranslate?.translate(toLang: toLang)
        }

        chatInteraction.setTranslateTone = { [weak self] tone in
            self?.liveTranslate?.setTone(tone)
        }

        chatInteraction.enableTranslatePaywall = { [weak self] in
            self?.liveTranslate?.enablePaywall()
        }

        chatInteraction.summarize = { [weak self] message in
            self?.liveTranslate?.summarize(message)
        }

        chatInteraction.clearSummarize = { [weak self] messageId in
            self?.liveTranslate?.clearSummarize(messageId)
        }

        chatInteraction.toggleTranslate = { [weak self] in
            let enabled = self?.uiState.with { $0.translate?.translate } == true
            if !context.isPremium && !enabled {
                AppActions.perform(.featureShowPremiumBoarding, context, (context.window, .translations, true, nil, nil))
            } else {
                if !enabled {
                    Analytics.shared.send(AnalyticsEvents.chatMessageTranslate())
                }
                self?.liveTranslate?.toggleTranslate()
            }
            self?.genericView.history.notifyScrollHandlers()
        }

        chatInteraction.hideTranslation = { [weak self] in
            guard let self else { return }
            _ = context.engine.messages.togglePeerMessagesTranslationHidden(peerId: self.chatInteraction.peerId, hidden: true).startStandalone()

            let peer = self.chatInteraction.peer
            let text: String
            if peer?.isChannel == true {
                text = L.chat.translateMenuHideChannelTooltip
            } else if peer?.isGroup == true || peer?.isSupergroup == true {
                text = L.chat.translateMenuHideGroupTooltip
            } else if peer?.isBot == true {
                text = L.chat.translateMenuHideBotTooltip
            } else {
                text = L.chat.translateMenuHideUserTooltip
            }
            showModalText(for: context.window, text: text)
        }

        chatInteraction.doNotTranslate = { code in
            _ = updateBaseAppSettingsInteractively(accountManager: context.sharedContext.accountManager, { settings in
                var current = settings.doNotTranslate
                if !current.contains(code) {
                    current.insert(code)
                }
                return settings.withUpdatedDoNotTranslate(current)
            }).start()
        }
    }
}
